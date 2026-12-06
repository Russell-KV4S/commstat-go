import 'statrep.dart';

bool isOperatorCallsign(String value) =>
    stationPattern.hasMatch(value) &&
    RegExp(r'[A-Z]').hasMatch(value) &&
    RegExp(r'[0-9]').hasMatch(value);

class OperatorOptions {
  const OperatorOptions({
    this.callsign = '',
    this.backbone = false,
    this.notifications = false,
    this.allReports = false,
  });

  final String callsign;
  final bool backbone, notifications, allReports;

  factory OperatorOptions.fromRow(Map<String, Object?> row) => OperatorOptions(
    callsign: row['callsign'] as String,
    backbone: row['backbone'] == 1,
    notifications: row['notifications'] == 1,
    allReports: row['all_reports'] == 1,
  );

  Map<String, Object?> toRow() => {
    'id': 1,
    'callsign': callsign,
    'backbone': backbone ? 1 : 0,
    'notifications': notifications ? 1 : 0,
    'all_reports': allReports ? 1 : 0,
  };
}
