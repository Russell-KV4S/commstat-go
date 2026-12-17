import 'package:flutter/services.dart';

import 'moderation.dart';
import 'operator_options.dart';
import 'station_grid.dart';
import 'traffic.dart';

class FieldAlerts {
  static const _channel = MethodChannel('com.commstatgo/field_alerts');
  static final _priority = RegExp(
    r'^(?:PRIORITY|URGENT|EMERGENCY)\b',
    caseSensitive: false,
  );

  Future<bool> requestPermission() async =>
      await _channel.invokeMethod<bool>('requestPermission') ?? false;

  /// A headline holding one of the user's alert words.
  Future<void> showNews(String word, String headline) =>
      _channel.invokeMethod<void>('show', {
        'id': headline.hashCode & 0x3fffffff,
        'category': 'news',
        'title': 'News: $word',
        'body': headline,
      });

  Future<bool> show(
    int id,
    TrafficEntry entry,
    String operator, {
    bool allReports = false,
  }) async {
    if (entry.direction != Direction.received) return false;
    if (BlockList.isBlocked(entry.sender)) return false;
    if (DateTime.now().toUtc().difference(entry.time).abs() >
        const Duration(minutes: 30)) {
      return false;
    }
    if (operator.isNotEmpty && _mentions(entry.sender, operator)) return false;

    final report = entry.report;
    final priority =
        report != null &&
        (StationStatus.fromReport(report) == StationStatus.red ||
            _priority.hasMatch(report.remarks.trimLeft()));
    final addressed =
        isOperatorCallsign(operator) &&
        entry.kind != TrafficKind.heartbeat &&
        (_mentions(entry.target, operator) || _mentions(entry.body, operator));

    final (channel, title) = switch (entry.kind) {
      _ when priority => ('priority', 'Priority StatRep from ${entry.sender}'),
      TrafficKind.report when allReports => (
        'statreps',
        'StatRep from ${entry.sender}',
      ),
      TrafficKind.bulletin => ('bulletins', 'Bulletin from ${entry.sender}'),
      TrafficKind.message when addressed => (
        'messages',
        'Message from ${entry.sender}',
      ),
      _ when addressed => ('mentions', 'Callsign mention from ${entry.sender}'),
      _ => ('', ''),
    };
    if (channel.isEmpty) return false;
    final text = report == null
        ? entry.body
        : [
            if (report.grid.isNotEmpty) report.grid,
            if (report.remarks.isNotEmpty) report.remarks,
            if (report.remarks.isEmpty) StationStatus.fromReport(report).label,
          ].join(' · ');
    final singleLine = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    final preview = String.fromCharCodes(singleLine.runes.take(180));
    await _channel.invokeMethod<void>('show', {
      'id': id % 2147483647,
      'category': channel,
      'title': title,
      'body': preview,
    });
    return true;
  }

  bool _mentions(String text, String call) => RegExp(
    '(?:^|[^A-Z0-9/])${RegExp.escape(call)}(?=\$|[^A-Z0-9/])',
    caseSensitive: false,
  ).hasMatch(text);
}
