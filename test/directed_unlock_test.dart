import 'package:commstat_go/about_screen.dart';
import 'package:commstat_go/advanced_options.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('the tenth tap on the logo unlocks with a toast', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(
      MaterialApp(home: AboutScreen(version: Future.value('Version 1'))),
    );
    final logo = find.byKey(const Key('about-logo'));
    for (var i = 0; i < 9; i++) {
      await tester.tap(logo);
    }
    await tester.pump();
    expect(DirectedUnlock.unlocked.value, isFalse);
    expect(find.byType(SnackBar), findsNothing);

    await tester.tap(logo);
    await tester.pumpAndSettle();
    expect(DirectedUnlock.unlocked.value, isTrue);
    expect(find.text('DIRECTED.TXT unlocked'), findsOneWidget);

    DirectedUnlock.unlocked.value = false;
    await DirectedUnlock.load();
    expect(DirectedUnlock.unlocked.value, isTrue);
  });
}
