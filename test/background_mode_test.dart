import 'package:commstat_go/background_mode.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('closing the app keeps the saved background setting', () async {
    var saved = true;
    final calls = <String>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('com.commstatgo/background'),
          (call) async {
            calls.add(call.method);
            if (call.method == 'set') saved = call.arguments as bool;
            if (call.method == 'state') {
              return {'enabled': saved, 'unrestricted': false};
            }
            return null;
          },
        );

    final first = BackgroundMode();
    await first.restore();
    await first.stop();
    expect(calls, isNot(contains('batterySettings')));
    expect(saved, isTrue);

    calls.clear();
    final next = BackgroundMode();
    await next.restore();
    expect(next.enabled, isTrue);
    expect(calls, ['state', 'set']);
    first.dispose();
    next.dispose();
  });
}
