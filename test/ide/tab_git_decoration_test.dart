import 'package:baocode/ide/git/git_model.dart';
import 'package:baocode/ide/ide_tab_bar.dart';
import 'package:baocode/ide/ide_workspace.dart';
import 'package:baocode/l10n/app_localizations.dart';
import 'package:baocode/theme/workbench_theme.dart' show themeColors;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('a tab shows its file\'s change as the explorer\'s row does: '
      'the name in its color, its letter after it', (tester) async {
    final modified = IdeDocument('/w/lib/main.dart', 'void main() {}');
    final plain = IdeDocument('/w/README.md', '# readme');
    // One of the colors a theme paints before its file is read (there is
    // no theme loaded here), so the test reads a color either way.
    const colorId = 'editorGutter.modifiedBackground';

    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: IdeTabBar(
            documents: [modified, plain],
            active: modified,
            root: '/w',
            onSelect: (_) {},
            onClose: (_) {},
            onAction: (_, _) {},
            decorationOf: (path) => path == modified.path
                ? const IdeGitDecoration(
                    colorId: colorId,
                    tooltip: 'Modified',
                    letter: 'M',
                  )
                : null,
          ),
        ),
      ),
    );

    // The change's letter, after the name, in the change's color.
    expect(find.text('M'), findsOneWidget);
    expect(
      tester.widget<Text>(find.text('M')).style?.color,
      themeColors[colorId],
    );

    // The name too; the other file's stays in the tab's own color.
    TextSpan label(String name) => tester
            .widget<RichText>(
              find.descendant(
                of: find.byType(IdeTabBar),
                matching: find.textContaining(name, findRichText: true),
              ),
            )
            .text
        as TextSpan;
    expect(
      label('main.dart').children!.first.style?.color,
      themeColors[colorId],
    );
    expect(label('README.md').children!.first.style, isNull);
  });
}
