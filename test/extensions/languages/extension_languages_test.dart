// The languages and grammars installed extensions declare: read from their
// folders into the editor's TextMate contributions, no extension code run.

import 'dart:convert';
import 'dart:io';

import 'package:bao_editor/textmate/textmate_extension_contributions.dart';
import 'package:bao_editor/textmate/textmate_syntax.dart';
import 'package:baocode/extensions/languages/extension_languages.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory dir;
  late ExtensionLanguages languages;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('extension-languages');
    languages = ExtensionLanguages();
    TextMateSyntax.extensionContributions.value =
        TextMateExtensionContributions.empty;
  });

  tearDown(() {
    TextMateSyntax.extensionContributions.value =
        TextMateExtensionContributions.empty;
    dir.deleteSync(recursive: true);
  });

  /// The extension's grammar file, at [relative].
  void grammar(String relative) {
    final file = File(p.join(dir.path, relative));
    file.parent.createSync(recursive: true);
    file.writeAsStringSync('{"scopeName": "source.lang", "patterns": []}');
  }

  test('an extension\'s languages and grammars join the contributions', () async {
    grammar('syntaxes/lang.json');
    await languages.apply([
      (
        id: 'acme.lang',
        folder: dir.path,
        contributes: {
          'languages': [
            {
              'id': 'lang',
              'aliases': ['Lang'],
              'extensions': ['.lang'],
              'filenames': ['Langfile'],
            },
          ],
          'grammars': [
            {
              'language': 'lang',
              'scopeName': 'source.lang',
              'path': './syntaxes/lang.json',
            },
          ],
        },
      ),
    ]);
    expect(languages.problems, isEmpty);
    final contributions = TextMateSyntax.extensionContributions.value;
    final language = contributions.languages.single;
    expect(language.extensionId, 'acme.lang');
    expect(language.entry['id'], 'lang');
    expect(language.entry['extensions'], ['.lang']);
    final file = contributions.grammars.single;
    expect(file.extensionId, 'acme.lang');
    expect(file.entry['scopeName'], 'source.lang');
    expect(utf8.decode(file.content), contains('source.lang'));
    expect(file.location, 'extension:acme.lang/syntaxes/lang.json');
    expect(contributions.fileAt(file.location), file.content);
  });

  test('a missing grammar file is skipped and reported, the rest applies',
      () async {
    grammar('syntaxes/other.json');
    await languages.apply([
      (
        id: 'acme.lang',
        folder: dir.path,
        contributes: {
          'languages': [
            {'id': 'lang'},
          ],
          'grammars': [
            {
              'language': 'lang',
              'scopeName': 'source.lang',
              'path': './syntaxes/missing.json',
            },
            {
              'language': 'lang',
              'scopeName': 'source.other',
              'path': './syntaxes/other.json',
            },
          ],
        },
      ),
    ]);
    expect(languages.problems, hasLength(1));
    expect(languages.problems.single.where, 'acme.lang: contributes.grammars[0]');
    final contributions = TextMateSyntax.extensionContributions.value;
    expect(contributions.grammars.single.entry['scopeName'], 'source.other');
    expect(contributions.languages, hasLength(1));
  });

  test('entries without what they need and paths out of the extension are '
      'reported', () async {
    await languages.apply([
      (
        id: 'acme.bad',
        folder: dir.path,
        contributes: {
          'languages': [
            {'aliases': ['No id']},
          ],
          'grammars': [
            {'scopeName': 'source.nolanguage', 'path': '../escape.json'},
            {'language': 'bad', 'path': './syntaxes/bad.json'},
          ],
        },
      ),
    ]);
    expect(
      languages.problems.map((problem) => problem.where),
      containsAll([
        'acme.bad: contributes.languages[0]',
        'acme.bad: contributes.grammars[0]',
        'acme.bad: contributes.grammars[1]',
      ]),
    );
    final contributions = TextMateSyntax.extensionContributions.value;
    expect(contributions.languages, isEmpty);
    expect(contributions.grammars, isEmpty);
  });

  test('applying none clears what was contributed', () async {
    grammar('lang.json');
    await languages.apply([
      (
        id: 'acme.lang',
        folder: dir.path,
        contributes: {
          'grammars': [
            {'language': 'lang', 'scopeName': 'source.lang', 'path': './lang.json'},
          ],
        },
      ),
    ]);
    expect(TextMateSyntax.extensionContributions.value.grammars, hasLength(1));
    await languages.apply(const []);
    expect(TextMateSyntax.extensionContributions.value.grammars, isEmpty);
    expect(TextMateSyntax.extensionContributions.value.languages, isEmpty);
  });
}
