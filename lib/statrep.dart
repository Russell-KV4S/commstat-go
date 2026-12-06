enum ReportFormat {
  current('5.1'),
  legacy304('Legacy F!304'),
  legacy301('Legacy F!301');

  const ReportFormat(this.label);
  final String label;

  List<String> get fields => switch (this) {
    current => const [
      'Overall',
      'Power',
      'Water',
      'Medical',
      'Radio comms',
      'Travel',
      'Internet',
      'Fuel',
      'Food',
      'Crime',
      'Civil',
      'Weather',
    ],
    _ => const [
      'Landline',
      'Telecom',
      'AM/FM/TV',
      'Internet',
      'Water',
      'Power',
      'Natural gas',
      'NOAA',
    ],
  };

  List<String> choicesFor(int index) => switch ((this, index)) {
    (current, _) => const ['Green', 'Yellow', 'Red', 'Unknown'],
    (_, 1) => const ['Full', 'Partial', 'Limited', 'None'],
    _ => const ['Yes', 'Limited', 'No', 'Unknown'],
  };
}

const reportScopes = {
  '1': 'My QTH',
  '2': 'Community',
  '3': 'County',
  '4': 'Region',
  '5': 'Other location',
};

final stationPattern = RegExp(r'^[A-Z0-9]+(?:/[A-Z0-9]+)*$');
final targetPattern = RegExp(r'^(?:@[A-Z0-9]{1,8}|[A-Z0-9]+(?:/[A-Z0-9]+)*)$');
final gridPattern = RegExp(r'^[A-R]{2}[0-9]{2}(?:[A-X]{2}(?:[0-9]{2})?)?$');

class StatRep {
  const StatRep({
    required this.format,
    required this.grid,
    required this.scope,
    required this.id,
    required this.codes,
    required this.remarks,
  });

  final ReportFormat format;
  final String grid;
  final String scope;
  final String id;
  final String codes;
  final String remarks;

  static final _current = RegExp(
    r',([^,]*),([^,]*),([^,]+),(\+|\d{12}),(.*?),?\{(?:&%3?|F%)\}',
    caseSensitive: false,
    dotAll: true,
  );
  static final _legacy = RegExp(
    r'^(?:MSG\s+)?(?:(?:>[A-Z0-9/@]+\s+)+)?(F!30[14])\s+([0-9]+)(?:\s+(.*))?$',
    caseSensitive: false,
    dotAll: true,
  );

  static StatRep? decode(String body, {String fallbackGrid = ''}) {
    final modern = _current.firstMatch(body);
    if (modern != null) {
      final grid = modern[1]!.trim().toUpperCase();
      return StatRep(
        format: ReportFormat.current,
        grid: gridPattern.hasMatch(grid) ? grid : fallbackGrid,
        scope: modern[2]!.trim(),
        id: modern[3]!.trim(),
        codes: modern[4] == '+' ? '111111111111' : modern[4]!,
        remarks: modern[5]!.trim().replaceAll('||', '\n'),
      );
    }

    final legacy = _legacy.firstMatch(
      body.replaceFirst(RegExp(r'>\]$'), '').trim(),
    );
    if (legacy == null) return null;
    final hasScope = legacy[1]!.toUpperCase() == 'F!301';
    final digits = legacy[2]!;
    if (digits.length != (hasScope ? 9 : 8)) return null;
    return StatRep(
      format: hasScope ? ReportFormat.legacy301 : ReportFormat.legacy304,
      grid: fallbackGrid,
      scope: hasScope ? digits[0] : '1',
      id: '',
      codes: hasScope ? digits.substring(1) : digits,
      remarks: (legacy[3] ?? '').trim().replaceAll('||', '\n'),
    );
  }

  static String wireRemarks(String text) => text
      .trim()
      .toUpperCase()
      .replaceAll(RegExp(r'\r\n?|\n'), '||')
      .replaceAll(RegExp(r"[^A-Z0-9* |.?!'/:()#@+=&-]+"), ' ');

  static String reportId(DateTime time) {
    final utc = time.toUtc();
    final letter = String.fromCharCode(
      65 + utc.hour + (utc.hour >= 14 ? 1 : 0),
    );
    return '$letter${utc.minute.toString().padLeft(2, '0')}';
  }

  String encodeBody() {
    final text = wireRemarks(remarks);
    return switch (format) {
      ReportFormat.current =>
        ',$grid,$scope,$id,${codes == '111111111111' ? '+' : codes},$text,{&%}',
      ReportFormat.legacy304 => 'MSG F!304 $codes $text'.trimRight(),
      ReportFormat.legacy301 => 'MSG F!301 $scope$codes $text'.trimRight(),
    };
  }
}
