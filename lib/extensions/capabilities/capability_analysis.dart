// What of an extension BaoCode uses: its color themes and file icon themes
// (and the colors and icons they refer to), and its declared languages (file
// associations) and TextMate grammars, which the editor highlights with. No
// extension code runs, so the rest of it does nothing here. Told from its
// manifest alone, before it is installed (a .vsix, a folder, a gallery entry)
// or after.
//
// - Supported: themes, languages and grammars, nothing else of note.
// - Partly supported: those, and code or contributions that will not run
//   (commands, settings of an icon theme that generates its own).
// - Not supported: no theme, no language and no grammar: it cannot be
//   installed.

import '../adapters/theme_extension_adapter.dart';
import '../vsix/extension_manifest.dart';
import '../vsix/vsix_reader.dart';

/// The verdict.
enum ExtensionCapabilityLevel { full, partial, unsupported }

/// What will not run.
enum CapabilityFindingKind {
  /// Its `main` or `browser` code.
  code,

  /// A `contributes` key ([CapabilityFinding.detail]) other than themes.
  contribution,
}

/// One reason for the verdict: its [kind] and what it is about ([detail]:
/// a contribution's key).
class CapabilityFinding {
  const CapabilityFinding(this.kind, [this.detail]);

  final CapabilityFindingKind kind;
  final String? detail;

  @override
  bool operator ==(Object other) =>
      other is CapabilityFinding &&
      other.kind == kind &&
      other.detail == detail;

  @override
  int get hashCode => Object.hash(kind, detail);

  @override
  String toString() =>
      'CapabilityFinding(${kind.name}${detail == null ? '' : ', $detail'})';
}

/// The verdict and its reasons.
class CapabilityReport {
  const CapabilityReport({required this.level, this.findings = const []});

  static const fullyUsable = CapabilityReport(
    level: ExtensionCapabilityLevel.full,
  );

  final ExtensionCapabilityLevel level;
  final List<CapabilityFinding> findings;

  /// Whether it may be installed: it declares a theme, a language or a
  /// grammar.
  bool get installable => level != ExtensionCapabilityLevel.unsupported;

  @override
  String toString() => 'CapabilityReport(${level.name}, $findings)';
}

/// The contributions BaoCode applies.
const themeContributions = {'themes', 'iconThemes'};

/// The language contributions BaoCode applies without running code:
/// `contributes.languages` (file associations, aliases) and
/// `contributes.grammars` (TextMate highlighting).
const languageContributions = {'languages', 'grammars'};

/// What goes with them: the colors and icons themes refer to, and what
/// only describes the extension.
const _usedContributions = {
  ...themeContributions,
  ...languageContributions,
  'colors',
  'icons',
};

/// Whether [manifest] contributes a color or file icon theme.
bool hasThemes(ExtensionManifestInfo manifest) =>
    _contributesAny(manifest, themeContributions);

/// Whether [manifest] contributes a language or a grammar: file associations
/// or TextMate highlighting, which need no extension code.
bool hasLanguageContributions(ExtensionManifestInfo manifest) =>
    _contributesAny(manifest, languageContributions);

/// Whether [manifest] declares anything BaoCode applies (a theme, a language
/// or a grammar): whether it is installable.
bool hasUsableContributions(ExtensionManifestInfo manifest) =>
    hasThemes(manifest) || hasLanguageContributions(manifest);

bool _contributesAny(ExtensionManifestInfo manifest, Set<String> keys) =>
    switch (manifest.manifest['contributes']) {
      final Map<Object?, Object?> contributes => keys.any(
        (key) => _present(contributes[key]),
      ),
      _ => false,
    };

/// Classifies the extension whose manifest is [manifest].
CapabilityReport analyzeExtensionCapabilities(
  ExtensionManifestInfo manifest, {
  ThemeExtensionAdapterRegistry? adapters,
}) {
  final adapter = (adapters ?? ThemeExtensionAdapterRegistry.instance)
      .adapterFor(manifest.id);
  final handledContributions = adapter?.handledContributions ?? const {};
  final handlesCode = adapter?.handlesCode ?? false;
  final findings = <CapabilityFinding>[
    if (manifest.hasCode && !handlesCode)
      const CapabilityFinding(CapabilityFindingKind.code),
    if (manifest.manifest['contributes'] case final Map<Object?, Object?> c)
      for (final MapEntry(:key, :value) in c.entries)
        if (key is String &&
            !_usedContributions.contains(key) &&
            !handledContributions.contains(key) &&
            _present(value))
          CapabilityFinding(CapabilityFindingKind.contribution, key),
  ];
  return CapabilityReport(
    level: !hasUsableContributions(manifest)
        ? ExtensionCapabilityLevel.unsupported
        : findings.isEmpty
        ? ExtensionCapabilityLevel.full
        : ExtensionCapabilityLevel.partial,
    findings: List.unmodifiable(findings),
  );
}

/// [analyzeExtensionCapabilities] of an open package.
CapabilityReport analyzeExtensionPackage(
  ExtensionPackage package, {
  ThemeExtensionAdapterRegistry? adapters,
}) => analyzeExtensionCapabilities(package.manifest, adapters: adapters);

bool _present(Object? value) => switch (value) {
  null => false,
  final List list => list.isNotEmpty,
  final Map map => map.isNotEmpty,
  _ => true,
};
