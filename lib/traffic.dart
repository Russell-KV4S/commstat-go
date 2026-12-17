import 'operator_options.dart';
import 'statrep.dart';

enum TrafficKind {
  directed('Directed'),
  report('StatRep'),
  command('Command'),
  bulletin('Bulletin'),
  marquee('Marquee'),
  checkIn('Check-in'),
  heartbeat('Heartbeat'),
  message('Message');

  const TrafficKind(this.label);
  final String label;
}

enum TrafficSource {
  js8('JS8Call API'),
  directedFile('DIRECTED.TXT'),
  backbone('CommStat backbone'),
  local('Local');

  const TrafficSource(this.label);
  final String label;
}

enum Direction {
  received('Received'),
  saved('Saved locally'),
  submitted('Submitted to JS8Call'),
  published('Published to CommStat'),
  uncertain('Submission unconfirmed');

  const Direction(this.label);
  final String label;
}

class TrafficEntry {
  const TrafficEntry({
    required this.time,
    required this.kind,
    required this.sender,
    required this.target,
    required this.body,
    required this.raw,
    this.direction = Direction.received,
    this.source = TrafficSource.js8,
    this.grid = '',
    this.snr,
  });

  final DateTime time;
  final TrafficKind kind;
  final Direction direction;
  final TrafficSource source;
  final String sender, target, body, raw, grid;
  final int? snr;

  TrafficEntry withSource(TrafficSource source, {String? raw}) => TrafficEntry(
    time: time,
    kind: kind,
    sender: sender,
    target: target,
    body: body,
    raw: raw ?? this.raw,
    direction: direction,
    source: source,
    grid: grid,
    snr: snr,
  );

  String get comparisonBody => body
      .toUpperCase()
      .trim()
      .replaceFirst(RegExp(r'^MSG\s+'), '')
      .replaceAllMapped(RegExp(r'\{([&%^])%3\}'), (match) => '{${match[1]}%}')
      .replaceAll(RegExp(r'\s+'), ' ');

  static final _messageId = RegExp(
    r'^(?:MSG\s+)?,([^,]+),.*,\{\^%3?\}[+-]?$',
    caseSensitive: false,
    dotAll: true,
  );
  static final _incidentId = RegExp(
    r',[^,]*,[^,]*,([^,]+),[01],.*,\{(?:##|F#)\}',
    caseSensitive: false,
    dotAll: true,
  );

  /// The sender's short id of a CommStat item, or null. In Split Mode the radio
  /// and Internet copies share it while their text differs.
  String? get splitKey {
    if (kind == TrafficKind.report) {
      final id = report?.id ?? '';
      return id.isEmpty ? null : 'R:${id.toUpperCase()}';
    }
    final message = _messageId.firstMatch(body.trim());
    if (message != null) return 'M:${message[1]!.trim().toUpperCase()}';
    final incident = _incidentId.firstMatch(body);
    return incident == null ? null : 'I:${incident[1]!.trim().toUpperCase()}';
  }

  StatRep? get report => kind == TrafficKind.report
      ? StatRep.decode(body, fallbackGrid: grid)
      : null;

  Map<String, Object?> toRow() => {
    'time': time.millisecondsSinceEpoch,
    'kind': kind.name,
    'direction': direction.name,
    'source': source.name,
    'sender': sender,
    'target': target,
    'body': body,
    'raw': raw,
    'grid': grid,
    'snr': snr,
  };

  factory TrafficEntry.fromRow(Map<String, Object?> row) => TrafficEntry(
    time: DateTime.fromMillisecondsSinceEpoch(row['time'] as int, isUtc: true),
    kind: TrafficKind.values.byName(row['kind'] as String),
    direction: Direction.values.byName(row['direction'] as String),
    source: TrafficSource.values.byName(row['source'] as String? ?? 'js8'),
    sender: row['sender'] as String,
    target: row['target'] as String,
    body: row['body'] as String,
    raw: row['raw'] as String,
    grid: row['grid'] as String,
    snr: row['snr'] as int?,
  );

  static final _prefix = RegExp(r'^([A-Z0-9/]+):\s*', caseSensitive: false);
  static final _checkIn = RegExp(
    r'^(?:CHECK[ -]?IN|CK[ -]?IN|CHECKING IN)(?:\b|$)',
  );
  static final _bulletin = RegExp(r'^(?:BULLETIN|BUL)(?:\b|:)');
  static final _marquee = RegExp(r'^MARQUEE(?:\b|:)');
  static final _mail = RegExp(r'^MSG\s', caseSensitive: false);
  static final _structuredMail = RegExp(r'^MSG\s+,', caseSensitive: false);

  static TrafficEntry? fromPacket(
    Map<String, dynamic> packet,
    DateTime now, {
    TrafficSource source = TrafficSource.js8,
    String? originalLine,
  }) {
    if (packet['type'] != 'RX.DIRECTED') return null;
    final data = packet['params'];
    final params = data is Map<String, dynamic> ? data : <String, dynamic>{};
    String field(String name) => params[name]?.toString().trim() ?? '';

    final raw = packet['value'] is String ? packet['value'] as String : '';
    var body = raw.trim().replaceFirst(RegExp(r'\s*[♢♦]\s*$'), '').trimRight();
    var sender = field('FROM').toUpperCase();
    var target = field('TO').toUpperCase();

    var prefix = _prefix.firstMatch(body);
    if (prefix != null) {
      if (sender.isEmpty) sender = prefix[1]!.toUpperCase();
      String base(String call) => call.split('/').first.toUpperCase();
      while (prefix != null && base(prefix[1]!) == base(sender)) {
        body = body.substring(prefix.end);
        prefix = _prefix.firstMatch(body);
      }
    }
    if (target.isEmpty) {
      final first = body.split(RegExp(r'[\s,>]+')).first.toUpperCase();
      if (targetPattern.hasMatch(first) &&
          (first.startsWith('@') || isOperatorCallsign(first))) {
        target = first;
      }
    }
    if (target.isNotEmpty) {
      body = body.replaceFirst(
        RegExp(
          '^${RegExp.escape(target)}(?=\\s|,|\$)\\s*',
          caseSensitive: false,
        ),
        '',
      );
    }
    final cmd = field('CMD').toUpperCase();
    if (body.isEmpty || body.toUpperCase() == cmd) {
      body = [
        cmd,
        field('TEXT'),
        field('EXTRA'),
      ].where((part) => part.isNotEmpty).toSet().join(' ');
    }
    if (sender.isEmpty || body.isEmpty) return null;

    final gridInMessage = RegExp(
      r'^(?:GRID|HEARTBEAT|CQ)\s+([A-R]{2}\d{2}(?:[A-X]{2}(?:\d{2})?)?)\b',
      caseSensitive: false,
    ).firstMatch(body)?[1];
    final suppliedGrid =
        (field('GRID').isNotEmpty ? field('GRID') : gridInMessage ?? '')
            .toUpperCase();
    final grid = gridPattern.hasMatch(suppliedGrid) ? suppliedGrid : '';
    final upper = body.toUpperCase();
    final message = upper.replaceFirst(RegExp(r'^MSG\s+'), '');
    final kind = switch (message) {
      _
          when _structuredMail.hasMatch(body.trim()) &&
              !body.contains('{%%}') &&
              !body.contains('{%%3}') =>
        TrafficKind.message,
      _ when StatRep.decode(body) != null => TrafficKind.report,
      _ when message == 'CS?' || message.startsWith('CS? ') =>
        TrafficKind.command,
      _ when _marquee.hasMatch(message) => TrafficKind.marquee,
      _
          when _bulletin.hasMatch(message) ||
              body.contains('{%%}') ||
              body.contains('{%%3}') =>
        TrafficKind.bulletin,
      _
          when (target == '@HB' && cmd != 'HEARTBEAT SNR') ||
              cmd == 'HEARTBEAT' ||
              upper == 'HEARTBEAT' ||
              (upper.startsWith('HEARTBEAT ') &&
                  !upper.startsWith('HEARTBEAT SNR')) =>
        TrafficKind.heartbeat,
      _ when _checkIn.hasMatch(upper) => TrafficKind.checkIn,
      _ when _mail.hasMatch(body.trim()) => TrafficKind.message,
      _ => TrafficKind.directed,
    };

    final timestamp = int.tryParse(field('UTC'));
    return TrafficEntry(
      time: timestamp != null && timestamp > 0 && timestamp < 253402300800000
          ? DateTime.fromMillisecondsSinceEpoch(timestamp, isUtc: true)
          : now.toUtc(),
      kind: kind,
      sender: sender,
      target: target,
      body: body,
      raw: originalLine ?? (raw.isEmpty ? body : raw),
      source: source,
      grid: grid,
      snr: int.tryParse(field('SNR')),
    );
  }
}

TrafficEntry? decodeWireTraffic(
  String message,
  DateTime time, {
  required TrafficSource source,
  required int? snr,
  required String originalLine,
}) => TrafficEntry.fromPacket(
  {
    'type': 'RX.DIRECTED',
    'value': message,
    'params': {'SNR': snr, 'UTC': time.millisecondsSinceEpoch},
  },
  time,
  source: source,
  originalLine: originalLine,
);
