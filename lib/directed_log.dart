import 'dart:convert';

import 'traffic.dart';

/// JS8Call logs the UTC receipt time, dial frequency, offset, SNR, and wire text.
final _logLine = RegExp(
  r'^(\d{4}-\d{2}-\d{2})[ T](\d{2}:\d{2}:\d{2})(?:\s+|Z\s+)'
  r'(\d+(?:[.,]\d+)?)\s+([+-]?\d+)\s+([+-]?\d+)\s+(.+)$',
);

class DirectedLogLine {
  const DirectedLogLine(this.identity, this.entry);

  final String identity;
  final TrafficEntry entry;

  static DirectedLogLine? parse(String raw) {
    final line = raw.trim();
    final match = _logLine.firstMatch(line);
    if (match == null) return null;
    final dateTime = '${match[1]}T${match[2]}';
    final time = DateTime.tryParse('${dateTime}Z');
    if (time == null || !time.toIso8601String().startsWith(dateTime)) {
      return null;
    }
    final value = match[6]!;
    final entry = decodeWireTraffic(
      value,
      time,
      source: TrafficSource.directedFile,
      snr: int.tryParse(match[5]!),
      originalLine: line,
    );
    if (entry == null) return null;
    return DirectedLogLine(line, entry);
  }
}

// bind accepts the Stream<Uint8List> that file reads return. transform rejects it
// at runtime.
Stream<String> directedLines(Stream<List<int>> bytes) =>
    const Utf8Decoder(allowMalformed: true)
        .bind(bytes)
        .transform(const LineSplitter());
