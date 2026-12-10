import 'package:commstat_go/condition_summary.dart';
import 'package:commstat_go/statrep.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Future<List<String>> pills(WidgetTester tester, String body) async {
    await tester.pumpWidget(
      MaterialApp(home: ConditionSummary(StatRep.decode(body)!)),
    );
    return [for (final t in tester.widgetList<Text>(find.byType(Text))) t.data!];
  }

  testWidgets('an all-green report says so', (tester) async {
    expect(await pills(tester, ',EM63,1,A01,+,OK,{&%}'), ['All green']);
  });

  testWidgets('names red before yellow and counts the rest', (tester) async {
    expect(await pills(tester, ',EM63,1,A01,132141111111,OK,{&%}'), [
      'Power',
      'Water',
      '9 green',
      '1 unknown',
    ]);
  });
}
