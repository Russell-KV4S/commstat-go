import 'package:commstat_go/backbone.dart';
import 'package:commstat_go/rfi_watch_floor.dart';
import 'package:commstat_go/traffic.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('adopts the database version the server asks for', () async {
    final asked = <String>[];
    final client = BackboneClient(
      transport: (url) async {
        final db = url.queryParameters['db']!;
        asked.add(db);
        return db == '48' ? '1' : 'db_update\ndb:  48\nsql: SELECT 1;';
      },
    );
    final batch = await client.fetch('N0TST', (data: 0, messages: 0));
    expect(batch.records, isEmpty);
    expect(asked, ['47', '48']);
  });

  test('reads both spellings of check in and check out', () {
    final now = DateTime.utc(2026, 12, 10, 20);
    (int, int?, TrafficEntry) message(int id, String call, String text) => (
      id,
      id,
      TrafficEntry(
        time: now.subtract(Duration(minutes: 60 - id)),
        kind: TrafficKind.message,
        direction: Direction.received,
        source: TrafficSource.backbone,
        sender: call,
        target: '@WATCHER',
        body: 'MSG ,A0$id,$text,{^%3}',
        raw: '$call: @WATCHER MSG ,A0$id,$text,{^%3}',
      ),
    );
    final presence = computePresence([
      message(1, 'N0AAA', 'WF CHECKING IN*'),
      message(2, 'N0BBB', 'WF CHECKIN'),
      message(3, 'N0CCC', 'WF CHECKING IN*'),
      message(4, 'N0CCC', 'WF CHECKING OUT*'),
    ], now: now);
    expect(presence.onWatch.map((e) => e.callsign), ['N0BBB', 'N0AAA']);
    expect(presence.signedOut.map((e) => e.callsign), ['N0CCC']);
  });

  test('reads delete notices and ignores global id 0', () {
    final batch = BackboneBatch.parse(
      '20: ::STATREP-DELETE::15\n21: ::MESSAGE-DELETE::7\n22: ::MESSAGE-DELETE::0',
    );
    expect(batch.records.map((r) => r.deletes), [
      (kind: TrafficKind.report, id: 15),
      (kind: TrafficKind.message, id: 7),
      null,
    ]);
  });
}
