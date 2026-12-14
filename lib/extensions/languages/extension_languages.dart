// The languages installed extensions declare (`contributes.languages` and
// `contributes.grammars`): their file associations and TextMate grammars,
// read from the extensions' folders into the editor's highlighting
// ([TextMateSyntax.extensionContributions]). No extension code runs. A
// grammar file that is missing, an entry that is malformed or a path out of
// its extension is skipped and reported ([problems]); the rest still applies.

import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import 'package:bao_editor/textmate/textmate_extension_contributions.dart';
import 'package:bao_editor/textmate/textmate_syntax.dart';

/// An installed extension, as its language contributions are read: its id
/// (`publisher.name`), the folder VS Code installed it in, and the manifest's
/// `contributes` object.
typedef ExtensionLanguageSource = ({
  String id,
  String folder,
  Map<String, Object?> contributes,
});

/// One thing that kept a contribution from applying.
class ExtensionLanguageProblem {
  const ExtensionLanguageProblem(this.where, this.message);

  /// The extension and entry: `publisher.name: contributes.grammars[0]`.
  final String where;
  final String message;

  @override
  String toString() => '$where: $message';
}

/// Reads the installed extensions' language contributions and gives them to
/// every editor's TextMate highlighting.
class ExtensionLanguages {
  List<ExtensionLanguageProblem> _problems = const [];

  /// What the last [apply] skipped: files that could not be read, entries
  /// without what they need.
  List<ExtensionLanguageProblem> get problems => _problems;

  /// Replaces the editors' contributions with [extensions]', in order: the
  /// installed and enabled ones. An empty list clears them.
  Future<void> apply(Iterable<ExtensionLanguageSource> extensions) async {
    final problems = <ExtensionLanguageProblem>[];
    final languages = <TextMateLanguageContribution>[];
    final grammars = <TextMateGrammarFile>[];
    for (final extension in extensions) {
      _languages(extension, languages, problems);
      await _grammars(extension, grammars, problems);
    }
    _problems = List.unmodifiable(problems);
    TextMateSyntax.extensionContributions.value =
        TextMateExtensionContributions(
          languages: List.unmodifiable(languages),
          grammars: List.unmodifiable(grammars),
        );
  }

  void _languages(
    ExtensionLanguageSource extension,
    List<TextMateLanguageContribution> out,
    List<ExtensionLanguageProblem> problems,
  ) {
    if (extension.contributes['languages'] case final List<Object?> entries) {
      for (final (index, entry) in entries.indexed) {
        final where = '${extension.id}: contributes.languages[$index]';
        if (entry is! Map) {
          problems.add(ExtensionLanguageProblem(where, 'expected an object'));
          continue;
        }
        final map = entry.cast<String, Object?>();
        final id = map['id'];
        if (id is! String || id.isEmpty) {
          problems.add(ExtensionLanguageProblem(where, 'needs an "id"'));
          continue;
        }
        out.add(
          TextMateLanguageContribution(extensionId: extension.id, entry: map),
        );
      }
    }
  }

  Future<void> _grammars(
    ExtensionLanguageSource extension,
    List<TextMateGrammarFile> out,
    List<ExtensionLanguageProblem> problems,
  ) async {
    if (extension.contributes['grammars'] case final List<Object?> entries) {
      for (final (index, entry) in entries.indexed) {
        final where = '${extension.id}: contributes.grammars[$index]';
        if (entry is! Map) {
          problems.add(ExtensionLanguageProblem(where, 'expected an object'));
          continue;
        }
        final map = entry.cast<String, Object?>();
        final scopeName = map['scopeName'];
        if (scopeName is! String || scopeName.isEmpty) {
          problems.add(ExtensionLanguageProblem(where, 'needs a "scopeName"'));
          continue;
        }
        final path = map['path'];
        if (path is! String || path.isEmpty) {
          problems.add(ExtensionLanguageProblem(where, 'needs a "path"'));
          continue;
        }
        final file = p.normalize(p.join(extension.folder, path));
        if (!p.isWithin(extension.folder, file) &&
            !p.equals(extension.folder, file)) {
          problems.add(
            ExtensionLanguageProblem(where, 'the path is outside it'),
          );
          continue;
        }
        final Uint8List content;
        try {
          content = await File(file).readAsBytes();
        } on FileSystemException {
          problems.add(
            ExtensionLanguageProblem(where, 'the file is missing: $path'),
          );
          continue;
        }
        out.add(
          TextMateGrammarFile(
            extensionId: extension.id,
            entry: map,
            // Within the extension's folder: not a file the assets have, but
            // what the grammar parser is told the file is, and the key the
            // worker's read is answered with.
            location: 'extension:${extension.id}/'
                '${p.split(p.relative(file, from: extension.folder)).join('/')}',
            content: content,
          ),
        );
      }
    }
  }
}
