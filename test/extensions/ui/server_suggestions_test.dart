import 'package:baocode/extensions/ui/server_suggestions.dart';
import 'package:baocode/extensions/vsix/extension_manifest.dart';
import 'package:flutter_test/flutter_test.dart';

ExtensionManifestInfo _manifest(Object? contributes) => ExtensionManifestInfo.fromSource(
  ExtensionManifestSource(
    manifest: {
      'name': 'yaml',
      'publisher': 'redhat',
      'version': '1.0.0',
      'engines': {'vscode': '^1.101.0'},
      if (contributes != null) 'contributes': contributes,
    },
  ),
);

void main() {
  test('reads the ids of the languages a manifest adds, lowercase', () {
    expect(
      extensionLanguageIds(
        _manifest({
          'languages': [
            {'id': 'YAML', 'extensions': ['.yaml']},
            {'id': 'yaml'},
            {'id': ''},
            {'extensions': ['.md']},
            'not a map',
          ],
        }),
      ),
      {'yaml'},
    );
  });

  test('is empty without contributes, languages, or their ids', () {
    for (final contributes in [
      null,
      'not a map',
      {'themes': []},
      {'languages': 'not a list'},
      {'languages': <Object>[]},
    ]) {
      expect(
        extensionLanguageIds(_manifest(contributes)),
        isEmpty,
        reason: '$contributes',
      );
    }
  });
}
