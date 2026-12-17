import 'package:commstat_go/alert_sounds.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _channel = MethodChannel('com.commstatgo/field_alerts');

void main() {
  testWidgets('each alert type shows its sound and opens its own settings', (
    tester,
  ) async {
    final opened = <Object?>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_channel, (call) async {
      if (call.method == 'sounds') {
        return {'priority': 'Siren', 'bulletins': 'Silent'};
      }
      if (call.method == 'requestPermission') return true;
      opened.add(call.arguments);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(_channel, null));

    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: AlertSoundsTile())),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Notification sounds'));
    await tester.pumpAndSettle();

    expect(find.text('Siren'), findsOneWidget);
    expect(find.text('Silent'), findsOneWidget);
    for (final (_, name, _) in alertTypes) {
      await tester.tap(find.text(name));
      await tester.pumpAndSettle();
    }
    expect(opened, [
      'priority',
      'statreps',
      'bulletins',
      'messages',
      'mentions',
      'news',
    ]);
  });

  testWidgets('the entry is hidden where sounds cannot be set', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: AlertSoundsTile())),
    );
    await tester.pumpAndSettle();
    expect(find.text('Notification sounds'), findsNothing);
  });
}
