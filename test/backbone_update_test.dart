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
        return db == '50' ? '1' : 'db_update\ndb:  50\nsql: SELECT 1;';
      },
    );
    final batch = await client.fetch('N0TST', (data: 0, messages: 0));
    expect(batch.records, isEmpty);
    expect(asked, ['49', '50']);
  });

  test('adopts the build number the server asks for', () async {
    final asked = <String>[];
    final client = BackboneClient(
      transport: (url) async {
        final build = url.queryParameters['build']!;
        asked.add(build);
        return build == '130'
            ? '1'
            : 'program_update\nbuild:  130\nurl: https://example.invalid/x.zip';
      },
    );
    final batch = await client.fetch('N0TST', (data: 0, messages: 0));
    expect(batch.records, isEmpty);
    expect(asked, ['118', '130']);
    await client.fetch('N0TST', (data: 0, messages: 0));
    expect(asked, ['118', '130', '130']);
  });

  test('does not go back to an older build', () async {
    final client = BackboneClient(
      transport: (_) async => 'program_update\nbuild: 100\nurl: x',
    );
    expect(
      client.fetch('N0TST', (data: 0, messages: 0)),
      throwsA(isA<FormatException>()),
    );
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
