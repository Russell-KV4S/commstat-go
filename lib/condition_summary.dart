import 'package:material_ui/material_ui.dart';

import 'statrep.dart';

const conditionGreen = Color(0xff267650);
const conditionYellow = Color(0xffc9970a);
const conditionRed = Color(0xffd0384b);
const _conditionGrey = Color(0xff6b7280);

/// The StatRep's colors at a glance: "All green", or the name of each category
/// that is not, worst first.
class ConditionSummary extends StatelessWidget {
  const ConditionSummary(this.report, {super.key});
  final StatRep report;

  @override
  Widget build(BuildContext context) {
    final red = <String>[], yellow = <String>[];
    var green = 0, other = 0;
    for (final (i, field) in report.format.fields.indexed) {
      final number = i < report.codes.length
          ? int.tryParse(report.codes[i]) ?? 0
          : 0;
      final choices = report.format.choicesFor(i);
      final value = number >= 1 && number <= choices.length
          ? choices[number - 1]
          : '';
      switch (value) {
        case 'Green' || 'Yes' || 'Full':
          green++;
        case 'Yellow' || 'Limited' || 'Partial':
          yellow.add(field);
        case 'Red' || 'No' || 'None':
          red.add(field);
        default:
          other++;
      }
    }
    final allGreen = green == report.format.fields.length;
    return Wrap(
      spacing: 4,
      runSpacing: 4,
      children: [
        for (final field in red) _pill(field, 'red', conditionRed),
        for (final field in yellow) _pill(field, 'yellow', conditionYellow),
        if (allGreen)
          _pill('All green', 'green', conditionGreen)
        else if (green > 0)
          _pill('$green green', 'green', conditionGreen),
        if (other > 0) _pill('$other unknown', 'unknown', _conditionGrey),
      ],
    );
  }

  Widget _pill(String text, String color, Color fill) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
    decoration: BoxDecoration(
      color: fill,
      borderRadius: BorderRadius.circular(8),
    ),
    child: Text(
      text,
      semanticsLabel: '$text, $color',
      style: TextStyle(
        fontSize: 12,
        fontWeight: FontWeight.w600,
        // Black reads better than white on the yellow fill.
        color: fill == conditionYellow ? Colors.black : Colors.white,
      ),
    ),
  );
}
