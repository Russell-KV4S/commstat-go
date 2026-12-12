import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:commstat_go/brevity_summary.dart';

void main() {
  // Expected text written by the desktop's brevity.py for the same codes.
  test('summaries match the desktop word for word', () {
    final expected =
        jsonDecode(
              File('test/fixtures/brevity_summaries.json').readAsStringSync(),
            )
            as Map<String, dynamic>;
    final lists = <String, Map<String, dynamic>>{};
    final wrong = <String>[];
    for (final entry in expected.entries) {
      final code = entry.key;
      final list = lists[code[0]] ??=
          jsonDecode(
                File('assets/brevity/${code[0]}.json').readAsStringSync(),
              )
              as Map<String, dynamic>;
      final got = brevitySummary(list, code.substring(1));
      if (got != entry.value) {
        wrong.add('$code\n  desktop: ${entry.value}\n  phone:   $got');
      }
    }
    expect(wrong, isEmpty, reason: wrong.take(5).join('\n'));
    expect(expected.length, greaterThan(1400));
  });
}
