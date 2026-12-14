import 'dart:io';

import 'package:baocode/chat/review/change_review.dart';
import 'package:baocode/chat/review/review_store_io.dart';
import 'package:baocode/ide/external_edit_watcher.dart';
import 'package:baocode/ide/ide_agent_edits.dart';
import 'package:baocode/ide/ide_workspace.dart';
import 'package:baocode/platform/data_dir.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory tempDir;
  late Directory dataTempDir;
  late Directory projectDir;
  late DataDirectory previousDataDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('ext_edit_watcher_test_');
    dataTempDir = Directory(p.join(tempDir.path, 'data'))..createSync();
    projectDir = Directory(p.join(tempDir.path, 'project'))..createSync();
    previousDataDir = DataDirectory.current;
    DataDirectory.current = DataDirectory(dataTempDir.path);
  });

  tearDown(() async {
    DataDirectory.current = previousDataDir;
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  test('detects external file edits, supports Keep/Undo, and toggles on/off', () async {
    final filePath = p.join(projectDir.path, 'hello.txt');
    File(filePath).writeAsStringSync('line 1\nline 2\n');

    final workspace = IdeWorkspace(projectDir.path);
    addTearDown(workspace.dispose);
    await workspace.open(filePath);

    final edits = IdeAgentEdits();
    addTearDown(edits.dispose);

    final watcher = ExternalEditWatcher(
      root: projectDir.path,
      workspace: workspace,
      isOwnedByChat: edits.hasSessionEdit,
      openReview: (root) async => ChangeReview(
        BlobReviewStore.open(dataTempDir.path),
        root: root,
        autoKeep: () => false,
      ),
    );
    addTearDown(watcher.dispose);
    edits.externalWatcher = watcher;

    expect(watcher.supported, isTrue);
    expect(watcher.enabled, isFalse);
    expect(edits.of(filePath), isNull);

    // Enable watching.
    await watcher.setEnabled(true);
    expect(watcher.enabled, isTrue);

    // Simulate external app (e.g. Antigravity.exe) modifying the file on disk.
    File(filePath).writeAsStringSync('line 1\nline 2 modified externally\n');

    // Wait for Directory.watch + 200ms debounce + ChangeReview async adopt.
    final deadline = DateTime.now().add(const Duration(seconds: 5));
    while (edits.of(filePath) == null && DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }

    final edit = edits.of(filePath);
    expect(edit, isNotNull);
    expect(await edit!.readBase(), 'line 1\nline 2\n');
    expect(watcher.pendingCount, 1);

    // Undo should restore original content on disk and clear the pending edit.
    edit.undoFile();
    final undoDeadline = DateTime.now().add(const Duration(seconds: 3));
    while (edits.of(filePath) != null &&
        DateTime.now().isBefore(undoDeadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    expect(edits.of(filePath), isNull);
    expect(File(filePath).readAsStringSync(), 'line 1\nline 2\n');

    // Internal write notification should not trigger an external edit.
    File(filePath).writeAsStringSync('line 1\ninternal save\n');
    watcher.notifyInternalWrite(filePath, 'line 1\ninternal save\n');
    await Future<void>.delayed(const Duration(milliseconds: 350));
    expect(edits.of(filePath), isNull);

    // Toggle off stops watching and clears pending state.
    await watcher.setEnabled(false);
    expect(watcher.enabled, isFalse);
  });
}
