import 'dart:async';
import 'dart:io';

import 'package:bao_agent/encoding.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../chat/chat_models.dart' show FileChange, FileChangeKind, OriginalText;
import '../chat/review/change_review.dart';
import '../remote/remote_location.dart';
import 'external_edit_review_setting.dart';
import 'external_edit_watcher.dart';
import 'ide_workspace.dart';

ExternalEditWatcher createExternalEditWatcher({
  required String root,
  required IdeWorkspace workspace,
  bool Function(String path)? isOwnedByChat,
  Future<ChangeReview?> Function(String root)? openReview,
}) => _IoExternalEditWatcher(
  root: root,
  workspace: workspace,
  isOwnedByChat: isOwnedByChat,
  openReview: openReview,
);

class _IoExternalEditWatcher extends ChangeNotifier
    implements ExternalEditWatcher {
  _IoExternalEditWatcher({
    required String root,
    required this.workspace,
    this.isOwnedByChat,
    Future<ChangeReview?> Function(String root)? openReview,
  }) : _rawRoot = root,
       _openReview = openReview,
       _supported =
           root.isNotEmpty &&
           !RemoteLocation.isRemote(root) &&
           Directory(root).existsSync(),
       _root = root.isEmpty ? '' : p.normalize(p.absolute(root)) {
    workspace.addSavedListener(_onWorkspaceSaved);
    ExternalEditReviewSetting.changes?.addListener(_onSettingChanged);
    if (_supported && ExternalEditReviewSetting.current()) {
      unawaited(setEnabled(true));
    }
  }

  static const _debounceDuration = Duration(milliseconds: 200);
  static const _suppressDuration = Duration(milliseconds: 700);
  static const _stormWindow = Duration(milliseconds: 350);
  static const _stormThreshold = 40;
  static const _maxFileBytes = 1 << 20; // 1 MB

  static const _ignoredDirs = <String>{
    '.git',
    'node_modules',
    '.dart_tool',
    'build',
    'dist',
    '.next',
    '.nuxt',
    '.turbo',
    '.cache',
    '.idea',
    '.vscode',
    '.antigravity',
    'pods',
    'deriveddata',
    'target',
    '__pycache__',
    '.venv',
    'venv',
  };

  final String _rawRoot;
  final String _root;
  final bool _supported;
  final IdeWorkspace workspace;
  final bool Function(String path)? isOwnedByChat;
  final Future<ChangeReview?> Function(String root)? _openReview;

  bool _enabled = false;
  bool _disposed = false;
  ChangeReview? _review;
  StreamSubscription<FileSystemEvent>? _watchSub;
  bool? _isGitRepo;

  /// Baseline text for each normalized path before external edits.
  /// `null` means the file did not exist at baseline (newly created).
  final Map<String, String?> _baselines = {};
  final Map<String, Timer> _debounceTimers = {};
  final Map<String, DateTime> _suppressedUntil = {};
  Set<String> _knownPending = {};

  DateTime _stormWindowStart = DateTime.fromMillisecondsSinceEpoch(0);
  final Set<String> _stormBatch = {};

  @override
  bool get supported => _supported;

  @override
  bool get enabled => _enabled;

  @override
  int get pendingCount => _review?.changes.length ?? 0;

  @override
  ChangeReview? get review => _review;

  void _onSettingChanged() {
    if (_disposed || !_supported) return;
    final want = ExternalEditReviewSetting.current();
    if (want != _enabled) {
      unawaited(setEnabled(want));
    }
  }

  void _onWorkspaceSaved(String path) {
    final normalized = _normalize(path);
    final doc = _openDocFor(normalized);
    notifyInternalWrite(normalized, doc?.savedText);
  }

  @override
  void notifyInternalWrite(String path, [String? content]) {
    if (_disposed) return;
    final normalized = _normalize(path);
    _suppressedUntil[normalized] = DateTime.now().add(_suppressDuration);
    _debounceTimers.remove(normalized)?.cancel();
    if (content != null) {
      _baselines[normalized] = content;
    } else if (_enabled) {
      unawaited(_refreshBaselineFromDisk(normalized));
    }
  }

  @override
  Future<void> setEnabled(bool value) async {
    if (_disposed || !_supported || _enabled == value) return;
    _enabled = value;
    ExternalEditReviewSetting.write?.call(value);
    notifyListeners();

    if (value) {
      await _start();
    } else {
      await _stop();
    }
  }

  @override
  Future<void> toggle() => setEnabled(!_enabled);

  @override
  Future<void> clear() async {
    final review = _review;
    if (review == null) return;
    final paths = [for (final c in review.changes) _normalize(c.path)];
    for (final path in paths) {
      _suppressedUntil[path] = DateTime.now().add(_suppressDuration);
    }
    await review.keepAll();
    for (final path in paths) {
      unawaited(_refreshBaselineFromDisk(path));
    }
  }

  Future<void> _start() async {
    if (_disposed || !_enabled) return;
    _review ??= await (_openReview != null
        ? _openReview(_rawRoot)
        : ChangeReview.open(_rawRoot, autoKeep: () => false));
    if (_disposed || !_enabled) return;
    _review?.addListener(_onReviewChanged);
    _seedOpenDocumentBaselines();

    try {
      _watchSub = Directory(_root)
          .watch(recursive: true)
          .listen(
            _handleFsEvent,
            onError: (Object _) {
              // Ignore transient watch errors on Windows (e.g. deleted dirs).
            },
          );
    } on FileSystemException {
      // Directory unavailable.
    }
    notifyListeners();
  }

  Future<void> _stop() async {
    await _watchSub?.cancel();
    _watchSub = null;
    for (final timer in _debounceTimers.values) {
      timer.cancel();
    }
    _debounceTimers.clear();
    _stormBatch.clear();

    final review = _review;
    if (review != null && review.changes.isNotEmpty) {
      await review.keepAll();
    }
    _knownPending.clear();
    _baselines.clear();
    if (!_disposed) notifyListeners();
  }

  void _seedOpenDocumentBaselines() {
    for (final doc in workspace.documents) {
      if (!doc.isFile || doc.isLocal || doc.dirty) continue;
      final normalized = _normalize(doc.path);
      if (_isWithinRoot(normalized) && !_isIgnoredPath(normalized)) {
        _baselines.putIfAbsent(normalized, () => doc.savedText);
      }
    }
  }

  void _onReviewChanged() {
    if (_disposed) return;
    final review = _review;
    if (review == null) return;
    final currentPending = {for (final c in review.changes) _normalize(c.path)};
    for (final settled in _knownPending.difference(currentPending)) {
      _suppressedUntil[settled] = DateTime.now().add(_suppressDuration);
      _debounceTimers.remove(settled)?.cancel();
      if (_enabled) {
        unawaited(_refreshBaselineFromDisk(settled));
      }
    }
    _knownPending = currentPending;
    notifyListeners();
  }

  void _handleFsEvent(FileSystemEvent event) {
    if (_disposed || !_enabled) return;
    final normalized = _normalize(event.path);
    if (!_isWithinRoot(normalized) || _isIgnoredPath(normalized)) return;

    final now = DateTime.now();
    final suppressUntil = _suppressedUntil[normalized];
    if (suppressUntil != null) {
      if (now.isBefore(suppressUntil)) return;
      _suppressedUntil.remove(normalized);
    }

    if (now.difference(_stormWindowStart) > _stormWindow) {
      _stormWindowStart = now;
      _stormBatch.clear();
    }
    _stormBatch.add(normalized);
    if (_stormBatch.length > _stormThreshold) {
      // Cancel pending debounces from this storm (e.g. npm install / git checkout).
      for (final p in _stormBatch) {
        _debounceTimers.remove(p)?.cancel();
      }
      return;
    }

    _debounceTimers[normalized]?.cancel();
    _debounceTimers[normalized] = Timer(_debounceDuration, () {
      _debounceTimers.remove(normalized);
      unawaited(_processChangedFile(normalized));
    });
  }

  Future<void> _processChangedFile(String path) async {
    if (_disposed || !_enabled) return;
    final review = _review;
    if (review == null) return;

    if (isOwnedByChat?.call(path) == true) return;
    final openDoc = _openDocFor(path);
    if (openDoc != null && openDoc.dirty) return;

    final disk = await _readTextIfValid(path);
    if (disk.skip) return;

    final String? base;
    if (_baselines.containsKey(path)) {
      base = _baselines[path];
    } else {
      base = await _resolveInitialBaseline(path);
      _baselines[path] = base;
    }

    if (_disposed || !_enabled) return;
    if (base == disk.text) return;

    final kind = base == null
        ? FileChangeKind.added
        : disk.text == null
        ? FileChangeKind.deleted
        : FileChangeKind.modified;

    review.report(
      FileChange(path: path, added: 0, removed: 0, kind: kind),
      original: OriginalText(base),
    );
  }

  Future<String?> _resolveInitialBaseline(String path) async {
    if (!await _checkIsGitRepo()) return null;
    final rel = p.relative(path, from: _root).replaceAll('\\', '/');
    if (rel.startsWith('..')) return null;
    try {
      final result = await Process.run(
        'git',
        ['show', 'HEAD:$rel'],
        workingDirectory: _root,
        stdoutEncoding: null,
      );
      if (result.exitCode != 0) return null;
      final bytes = result.stdout as List<int>;
      if (bytes.length > _maxFileBytes || _looksBinary(bytes)) return null;
      return decodeTextBytes(Uint8List.fromList(bytes)).text;
    } on ProcessException {
      return null;
    }
  }

  Future<bool> _checkIsGitRepo() async {
    if (_isGitRepo case final cached?) return cached;
    try {
      final result = await Process.run(
        'git',
        ['rev-parse', '--is-inside-work-tree'],
        workingDirectory: _root,
      );
      return _isGitRepo =
          result.exitCode == 0 && result.stdout.toString().trim() == 'true';
    } on ProcessException {
      return _isGitRepo = false;
    }
  }

  Future<void> _refreshBaselineFromDisk(String path) async {
    final disk = await _readTextIfValid(path);
    if (_disposed || disk.skip) return;
    _baselines[path] = disk.text;
  }

  Future<({bool skip, String? text})> _readTextIfValid(String path) async {
    try {
      final type = await FileSystemEntity.type(path, followLinks: false);
      if (type == FileSystemEntityType.notFound) {
        return (skip: false, text: null);
      }
      if (type != FileSystemEntityType.file) {
        return (skip: true, text: null);
      }
      final file = File(path);
      final length = await file.length();
      if (length > _maxFileBytes) return (skip: true, text: null);
      final bytes = await file.readAsBytes();
      if (_looksBinary(bytes)) return (skip: true, text: null);
      return (skip: false, text: decodeTextBytes(bytes).text);
    } on FileSystemException {
      return (skip: true, text: null);
    }
  }

  IdeDocument? _openDocFor(String normalizedPath) {
    for (final doc in workspace.documents) {
      if (doc.isFile && _normalize(doc.path) == normalizedPath) return doc;
    }
    return null;
  }

  String _normalize(String path) => p.normalize(p.absolute(path));

  bool _isWithinRoot(String normalizedPath) =>
      p.equals(_root, normalizedPath) || p.isWithin(_root, normalizedPath);

  bool _isIgnoredPath(String normalizedPath) {
    final rel = p.relative(normalizedPath, from: _root);
    for (final part in p.split(rel)) {
      if (_ignoredDirs.contains(part.toLowerCase())) return true;
    }
    return false;
  }

  static bool _looksBinary(List<int> bytes) {
    final limit = bytes.length < 4096 ? bytes.length : 4096;
    for (var i = 0; i < limit; i++) {
      if (bytes[i] == 0) return true;
    }
    return false;
  }

  @override
  void dispose() {
    _disposed = true;
    workspace.removeSavedListener(_onWorkspaceSaved);
    ExternalEditReviewSetting.changes?.removeListener(_onSettingChanged);
    unawaited(_watchSub?.cancel());
    for (final timer in _debounceTimers.values) {
      timer.cancel();
    }
    _debounceTimers.clear();
    _review?.removeListener(_onReviewChanged);
    _review?.dispose();
    super.dispose();
  }
}
