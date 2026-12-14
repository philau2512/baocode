import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:baocode/chat/widgets/code_citation.dart';
import 'package:baocode/chat/widgets/markdown_alert.dart';
import 'package:baocode/chat/widgets/markdown_view.dart';

Future<void> pumpMarkdown(WidgetTester tester, String data) =>
    tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CodeCitationScope(root: '/p', child: MarkdownView(data)),
        ),
      ),
    );

/// The texts shown, whole, joined.
String shown(WidgetTester tester) => [
  for (final text in tester.widgetList<RichText>(find.byType(RichText)))
    text.text.toPlainText(),
].join('\n');

void main() {
  testWidgets('a quote opening with [!NOTE] is the type\'s alert, not a '
      'quote card', (tester) async {
    await pumpMarkdown(
      tester,
      '> [!NOTE]\n> File backup stays.\n>\n> - first\n> - second',
    );
    expect(find.byType(MarkdownAlertBlock), findsOneWidget);
    expect(find.byType(MarkdownQuoteBlock), findsNothing);
    expect(find.text('NOTE'), findsOneWidget);
    final text = shown(tester);
    // The marker is read as the type, not shown with the text.
    expect(text, isNot(contains('[!NOTE]')));
    expect(text, contains('File backup stays.'));
    expect(text, contains('first'));
    expect(text, contains('second'));
  });

  testWidgets('each type is its own alert', (tester) async {
    for (final type in ['TIP', 'IMPORTANT', 'WARNING', 'CAUTION']) {
      await pumpMarkdown(tester, '> [!$type]\n> Careful.');
      expect(find.byType(MarkdownAlertBlock), findsOneWidget);
      expect(find.text(type), findsOneWidget);
    }
  });

  testWidgets('a quote opening with none stays a quote card', (tester) async {
    await pumpMarkdown(tester, '> A plan, not an alert.');
    expect(find.byType(MarkdownQuoteBlock), findsOneWidget);
    expect(find.byType(MarkdownAlertBlock), findsNothing);
  });
}
