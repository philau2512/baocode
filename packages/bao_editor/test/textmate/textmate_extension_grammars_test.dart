// An installed extension's grammar end to end, without the editor UI: the
// contribution validates against the language registry, its file reaches the
// grammar factory by its location (as the worker's read answers it), and the
// grammar tokenizes.

import 'dart:convert';

import 'package:bao_editor/monaco/vs/editor/common/services/languages_registry.dart';
import 'package:bao_editor/monaco/vs/workbench/services/text_mate/browser/text_mate_tokenization_feature_impl.dart';
import 'package:bao_editor/monaco/vs/workbench/services/text_mate/common/tm_grammar_factory.dart';
import 'package:bao_editor/monaco/vs/workbench/services/text_mate/common/tm_grammars.dart';
import 'package:bao_editor/textmate/oniguruma/onig_lib.dart';
import 'package:bao_editor/textmate/textmate_extension_contributions.dart';
import 'package:bao_editor/textmate/vscode_textmate/main.dart';
import 'package:flutter_test/flutter_test.dart';

class _Host implements ITMGrammarFactoryHost {
  _Host(this.contributions);

  final TextMateExtensionContributions contributions;

  @override
  void logTrace(String msg) {}

  @override
  void logError(String msg, Object? err) => fail('$msg: $err');

  /// What the worker's `TextMateReadFile` answer is: the contribution's bytes
  /// by its location.
  @override
  Future<String> readFile(String resource) async {
    final bytes = contributions.fileAt(resource);
    if (bytes == null) throw StateError('No such grammar file: $resource');
    return utf8.decode(bytes);
  }
}

void main() {
  test('an extension grammar is detected, validated and tokenizes', () async {
    final registry = LanguagesRegistry()
      ..setDynamicLanguages([
        ILanguageExtensionPoint(
          id: 'tinylang',
          extensions: ['.tiny'],
          aliases: ['Tiny'],
        ),
      ]);
    expect(
      registry.guessLanguageIdByFilepathOrFirstLine(Uri.file('/p/a.tiny')),
      contains('tinylang'),
    );

    final contributions = TextMateExtensionContributions(
      grammars: [
        TextMateGrammarFile(
          extensionId: 'acme.tiny',
          entry: {
            'language': 'tinylang',
            'scopeName': 'source.tinylang',
            'path': './syntaxes/tiny.json',
          },
          location: 'extension:acme.tiny/syntaxes/tiny.json',
          content: utf8.encode(
            jsonEncode({
              'scopeName': 'source.tinylang',
              'patterns': [
                {'match': r'\b(def)\b', 'name': 'keyword.other.tinylang'},
              ],
            }),
          ),
        ),
      ],
    );
    final valid = validateGrammarDefinition(
      // As the editor does: the contribution's location stands in for the
      // manifest's path, keying the worker's read.
      ITMSyntaxExtensionPoint.fromJson({
        ...contributions.grammars.single.entry,
        'path': contributions.grammars.single.location,
      }),
      isRegisteredLanguageId: registry.isRegisteredLanguageId,
      encodeLanguageId: registry.languageIdCodec.encodeLanguageId,
      sourceExtensionId: 'acme.tiny',
    );
    expect(valid, isNotNull);

    final onigLib = loadNativeOnigLib();
    if (onigLib == null) return; // The web: no native Oniguruma.
    final factory = TMGrammarFactory(_Host(contributions), [
      valid!,
    ], Future.value(onigLib));
    expect(factory.has('tinylang'), isTrue);
    final created = await factory.createGrammar(
      'tinylang',
      registry.languageIdCodec.encodeLanguageId('tinylang'),
    );
    expect(created.sourceExtensionId, 'acme.tiny');
    final result = created.grammar!.tokenizeLine('def answer', INITIAL, 5000);
    final scopes = [
      for (final token in result.tokens) ...token.scopes,
    ];
    expect(scopes, contains('keyword.other.tinylang'));
  });
}
