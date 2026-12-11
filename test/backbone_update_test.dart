import 'package:commstat_go/backbone.dart';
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
