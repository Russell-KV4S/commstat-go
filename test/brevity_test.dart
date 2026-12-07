import 'package:flutter_test/flutter_test.dart';

import 'package:commstat_go/brevity.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('codes parse and rebuild in desktop order', () {
    final s = BrevitySelection.parse('1BFABAQB')!;
    expect(s.list, '1');
    expect(s.codes[BrevityField.event], 'B');
    expect(s.codes[BrevityField.phase], 'F');
    expect(s.codes[BrevityField.severity], 'A');
    expect(s.codes[BrevityField.impact], 'B');
    expect(s.codes[BrevityField.response], 'A');
    expect(s.codes[BrevityField.source], 'Q');
    expect(s.codes[BrevityField.station], 'B');
    expect(s.code, '1BFABAQB');
    expect(BrevitySelection.parse('7BFABAQB'), isNull);
    expect(BrevitySelection.parse('1BFAB'), isNull);
  });

  test('remarks keep one code, replacing an old one', () {
    expect(insertBrevityCode('', '1BFABAQB'), '1BFABAQB');
    expect(insertBrevityCode('Roads out', '1BFABAQB'), 'Roads out 1BFABAQB');
    expect(
      insertBrevityCode('Roads out 1AAAAAAA now', '1BFABAQB'),
      'Roads out 1BFABAQB now',
    );
    expect(brevityCodePattern.hasMatch('see 1BFABAQB ok'), isTrue);
    expect(brevityCodePattern.hasMatch('A1BFABAQB'), isFalse);
  });

  test('every list loads with choices and event defaults', () async {
    for (final id in brevityLists.keys) {
      final data = await BrevityData.load(id);
      for (final field in BrevityField.values) {
        final options = data.options(field);
        expect(
          options.where((o) => !o.isHeading),
          isNotEmpty,
          reason: '$id ${field.name}',
        );
        expect(options.first.code, 'A', reason: '$id ${field.name}');
      }
      expect(data.label(BrevityField.event), isNotEmpty);
    }
  });

  test('Natural Events earthquake fills its defaults', () async {
    final data = await BrevityData.load('1');
    expect(data.nameOf(BrevityField.event, 'B'), 'Earthquake');
    final d = data.defaultsFor('B');
    expect(d[BrevityField.phase], 'F');
    expect(d[BrevityField.source], 'Q');
    expect(d[BrevityField.impact], 'B');
    expect(
      data.options(BrevityField.impact, event: 'B').any((o) => o.code == 'B'),
      isTrue,
    );
  });

  test('decodes a code found in remarks', () async {
    final found = await decodeBrevity('storm damage 1MHBADBB please');
    expect(found, hasLength(1));
    expect(found.single.code, '1MHBADBB');
    expect(found.single.lines, hasLength(7));
    expect(found.single.lines.first.$2, isNotEmpty);
    expect(await decodeBrevity('no code here'), isEmpty);
  });

  test('a Bible verse choice decodes with its full text', () async {
    final found = await decodeBrevity('9TBCBADB');
    final inspiration = found.single.lines.firstWhere(
      (l) => l.$2.contains('Chronicles'),
    );
    expect(inspiration.$3, contains('LORD our God'));
  });

  test('BrevityData.load returns the cached instance', () async {
    final a = await BrevityData.load('1');
    final b = await BrevityData.load('1');
    expect(identical(a, b), isTrue);
  });
}
