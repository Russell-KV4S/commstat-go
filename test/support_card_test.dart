import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:commstat_go/support_card.dart';

void main() {
  testWidgets('the coffee button opens the support page', (tester) async {
    final opened = <Uri>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SupportCard(
            open: (url) async {
              opened.add(url);
              return true;
            },
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('coffee')));
    await tester.pump();
    expect(opened, [Uri.parse('https://buymeacoffee.com/RussellThomas')]);
    expect(find.text('Could not open your browser.'), findsNothing);
  });

  testWidgets('a failed launch says so', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: SupportCard(open: (_) async => false)),
      ),
    );
    await tester.tap(find.byKey(const Key('coffee')));
    await tester.pump();
    expect(find.text('Could not open your browser.'), findsOneWidget);
  });
}
