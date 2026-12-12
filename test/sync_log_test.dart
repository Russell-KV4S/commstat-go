import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:commstat_go/sync_log.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('records events newest first and notes pauses', () async {
    SharedPreferences.setMockInitialValues({});
    var now = DateTime.utc(2026, 12, 12, 10);
    final log = SyncLog(now: () => now);

    log.tick();
    now = now.add(const Duration(minutes: 1));
    log.tick();
    await log.add('Internet check: 0 new');
    now = now.add(const Duration(minutes: 20));
    log.tick();
    // A deliberate stop is not a pause.
    log.rest();
    now = now.add(const Duration(minutes: 30));
    log.tick();

    final entries = await log.read();
    expect(entries.map((e) => e.event), [
      'PAUSED for 20 min',
      'Internet check: 0 new',
    ]);
    await log.clear();
    expect(await log.read(), isEmpty);
  });

  test('keeps only the newest lines', () async {
    SharedPreferences.setMockInitialValues({});
    final log = SyncLog();
    for (var i = 0; i < 310; i++) {
      await log.add('event $i');
    }
    final entries = await log.read();
    expect(entries, hasLength(300));
    expect(entries.first.event, 'event 309');
  });
}
