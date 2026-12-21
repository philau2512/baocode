// Languages and grammars installed extensions declare (`contributes.languages`
// and `contributes.grammars`), as the app reads them from the extensions'
// manifests and files: no extension code runs. [TextMateSyntax] gives them to
// every editor's TextMate highlighting, whose VS Code language detection and
// grammar registry they join (VS Code's `WorkbenchLanguageService` and
// `TextMateTokenizationService.registerGrammarDefinitions`).

import 'dart:typed_data';

/// A `contributes.languages` entry of an extension.
class TextMateLanguageContribution {
  const TextMateLanguageContribution({
    required this.extensionId,
    required this.entry,
  });

  /// `publisher.name`.
  final String extensionId;

  /// The entry as the manifest has it: `id`, `aliases`, `extensions`,
  /// `filenames`, `filenamePatterns`, `firstLine`, `mimetypes`.
  final Map<String, Object?> entry;
}

/// A `contributes.grammars` entry with the file it names read.
class TextMateGrammarFile {
  const TextMateGrammarFile({
    required this.extensionId,
    required this.entry,
    required this.location,
    required this.content,
  });

  /// `publisher.name`.
  final String extensionId;

  /// The entry as the manifest has it: `language`, `scopeName`, `path`,
  /// `embeddedLanguages`, `tokenTypes`, `injectTo`, `balancedBracketScopes`,
  /// `unbalancedBracketScopes`.
  final Map<String, Object?> entry;

  /// The grammar's path as the grammar parser is told it: not a file on
  /// disk, but the key [TextMateExtensionContributions.fileAt] answers with.
  final String location;

  /// The grammar file's bytes: a `.tmLanguage.json` file (or a
  /// `.tmLanguage` plist), as VS Code extensions ship them.
  final Uint8List content;
}

/// What installed extensions contribute, for the editors' highlighting.
class TextMateExtensionContributions {
  const TextMateExtensionContributions({
    this.languages = const [],
    this.grammars = const [],
  });

  /// None: the bundled grammars and languages alone.
  static const empty = TextMateExtensionContributions();

  final List<TextMateLanguageContribution> languages;
  final List<TextMateGrammarFile> grammars;

  /// The bytes of the grammar file at [location], when a contribution has
  /// one: the worker asks for grammar files by their location as it parses
  /// them.
  Uint8List? fileAt(String location) {
    for (final grammar in grammars) {
      if (grammar.location == location) return grammar.content;
    }
    return null;
  }
}
