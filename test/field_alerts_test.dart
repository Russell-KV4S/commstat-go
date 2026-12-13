import 'package:commstat_go/field_alerts.dart';
import 'package:commstat_go/traffic.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _channel = MethodChannel('com.commstatgo/field_alerts');

TrafficEntry _entry(TrafficKind kind, String target, String body) =>
    TrafficEntry(
      time: DateTime.now().toUtc(),
      kind: kind,
      sender: 'W1ABC',
      target: target,
      body: body,
      raw: body,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('messages have their own type, apart from callsign mentions', () async {
    final shown = <String>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, (call) async {
          shown.add((call.arguments as Map)['category'] as String);
          return null;
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_channel, null),
    );
    final alerts = FieldAlerts();
    Future<bool> show(TrafficKind kind, String target, String body) =>
        alerts.show(1, _entry(kind, target, body), 'N0CALL');

    expect(await show(TrafficKind.message, 'N0CALL', 'MSG HELLO'), isTrue);
    expect(await show(TrafficKind.message, '@NET', 'MSG QSL N0CALL'), isTrue);
    expect(await show(TrafficKind.message, '@NET', 'MSG HELLO ALL'), isFalse);
    expect(await show(TrafficKind.directed, 'N0CALL', 'ARE YOU THERE'), isTrue);
    expect(shown, ['messages', 'messages', 'mentions']);
  });
}
