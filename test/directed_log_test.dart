import 'dart:convert';
import 'dart:typed_data';

import 'package:commstat_go/directed_log.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // File.openRead and the Files picker deliver Stream<Uint8List>.
  test('reads DIRECTED.TXT lines from a byte-typed file stream', () async {
    final Stream<Uint8List> bytes = Stream.value(
      utf8.encode(
        '2026-12-05 19:23:51\t7.078000\t1215\t-09\tN0DEMO: @DEMO BULLETIN: TEST\n',
      ),
    );
    final lines = await directedLines(bytes).toList();
    expect(DirectedLogLine.parse(lines.single)?.entry.sender, 'N0DEMO');
  });
}
