// The language servers the IDE's catalog knows for the languages an
// extension adds, as the extension page shows them: the extension brings a
// language's highlighting, a server its analysis.

import '../vsix/extension_manifest.dart';

/// A catalog server serving one of an extension's languages.
class ExtensionServerSuggestion {
  const ExtensionServerSuggestion({
    required this.id,
    required this.languages,
    this.installed = false,
    this.installable = false,
    this.reason,
  });

  /// The catalog's (`yaml-language-server`).
  final String id;

  /// The extension's language ids it serves (`yaml`).
  final List<String> languages;

  /// On PATH, or installed here already.
  final bool installed;

  /// The IDE installs it here; [reason] says what is in the way when it
  /// cannot.
  final bool installable;
  final String? reason;
}

/// What the servers for these language ids are, their ids lowercase.
typedef ExtensionServerQuery =
    Future<List<ExtensionServerSuggestion>> Function(Set<String> languageIds);

/// The ids of the languages [manifest] adds (`yaml`), lowercase.
Set<String> extensionLanguageIds(ExtensionManifestInfo manifest) {
  final contributes = manifest.manifest['contributes'];
  if (contributes is! Map) return const {};
  final languages = contributes['languages'];
  if (languages is! List) return const {};
  final ids = <String>{};
  for (final language in languages) {
    if (language is! Map) continue;
    final id = language['id'];
    if (id is String && id.isNotEmpty) ids.add(id.toLowerCase());
  }
  return ids;
}
