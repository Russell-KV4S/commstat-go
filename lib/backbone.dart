import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'directed_log.dart';
import 'traffic.dart';

enum BackboneStream { data, messages }

class BackboneRecord {
  const BackboneRecord(this.stream, this.id, this.entry, {this.deletes});
  final BackboneStream stream;
  final int id;
  final TrafficEntry? entry;

  /// The earlier item the server says was deleted, as on the desktop.
  final ({TrafficKind kind, int id})? deletes;
  String get identity => '${stream.name}:$id';
}

class BackboneBatch {
  const BackboneBatch(this.records);

  final List<BackboneRecord> records;

  static final _row = RegExp(r'^(\d+):\s+(.+)$');
  static final _deletion = RegExp(r'^::(STATREP|MESSAGE)-DELETE::(\d+)$');

  static BackboneBatch parse(String reply) {
    final contents = reply.trim().replaceAll('\r\n', '\n');
    // As on the desktop, "1", "0" and an empty reply all mean nothing new.
    if (contents.isEmpty || contents == '0' || contents == '1') {
      return const BackboneBatch([]);
    }
    if (RegExp(
      r'^(?:db_update|qrz_update|program_update)\b',
      caseSensitive: false,
    ).hasMatch(contents)) {
      throw const FormatException(
        'The server requested a desktop-only update.',
      );
    }

    final records = <BackboneRecord>[];
    var stream = BackboneStream.data;
    var recognized = false;
    var inMessages = false;
    for (final raw in contents.split('\n')) {
      final line = raw.trim();
      if (line == 'MESSAGES::') {
        stream = BackboneStream.messages;
        recognized = true;
        continue;
      }
      if (line.isEmpty) {
        // As on the desktop: the first blank line after the messages block
        // starts an unlabeled block belonging to the data feed.
        if (inMessages) {
          stream = BackboneStream.data;
          inMessages = false;
        }
        continue;
      }
      final row = _row.firstMatch(line);
      if (row == null) continue;
      if (stream == BackboneStream.messages) inMessages = true;
      final id = int.tryParse(row[1]!);
      if (id == null || id <= 0) continue;
      final payload = row[2]!;
      final deletion = _deletion.firstMatch(payload);
      if (deletion != null || payload.startsWith('::DELIVERED::')) {
        // Delivery notices only advance the feed. Global id 0 means "none",
        // so it never deletes anything.
        final target = int.tryParse(deletion?[2] ?? '') ?? 0;
        records.add(
          BackboneRecord(
            stream,
            id,
            null,
            deletes: target <= 0
                ? null
                : (
                    kind: deletion![1] == 'STATREP'
                        ? TrafficKind.report
                        : TrafficKind.message,
                    id: target,
                  ),
          ),
        );
        recognized = true;
        continue;
      }
      final parsed = DirectedLogLine.parse(payload);
      if (parsed == null) continue;
      final entry = parsed.entry;
      records.add(
        BackboneRecord(
          stream,
          id,
          entry.withSource(TrafficSource.backbone, raw: payload),
        ),
      );
      recognized = true;
    }
    if (!recognized) {
      throw const FormatException(
        'The backbone reply was not a supported traffic feed.',
      );
    }
    return BackboneBatch(records);
  }
}

/// How long checks may bring nothing new before the operator is warned. An old
/// release is answered like a quiet net, so only the length tells them apart.
const backboneQuietLimit = Duration(hours: 12);

String? backboneQuietWarning(DateTime lastNew, DateTime now) =>
    now.difference(lastNew) < backboneQuietLimit
    ? null
    : 'Nothing new from the backbone in ${now.difference(lastNew).inHours} '
          'hours. If others are active, CommStat Go may need an update.';

class BackboneClient {
  BackboneClient({this.transport});

  /// Replaces the HTTPS GET in tests.
  final Future<String> Function(Uri url)? transport;

  /// The desktop database version this client reports. The server answers an
  /// older number with a `db_update` instead of traffic.
  int _database = 49;

  static final _databaseUpdate = RegExp(r'^db_update\s+db:\s*(\d+)');

  /// The desktop build this client reports. The server answers an older
  /// number with a `program_update` naming the current build.
  int _build = 118;

  static final _programUpdate = RegExp(r'^program_update\s+build:\s*(\d+)');

  HttpClient? _http;
  HttpClient get _client => _http ??= HttpClient()
    ..connectionTimeout = const Duration(seconds: 8)
    ..idleTimeout = const Duration(seconds: 15);

  static final _heartbeat = Uri.https('commstat.app', '/heartbeat-808585.php');
  static final _datafeed = Uri.https('commstat.app', '/datafeed-808585.php');

  Future<BackboneBatch> fetch(
    String callsign,
    ({int data, int messages}) cursor,
  ) async {
    for (var attempt = 0; ; attempt++) {
      final url = _heartbeat.replace(
      queryParameters: {
        'cs': callsign,
        'id': cursor.data.toString(),
        'msg': cursor.messages.toString(),
        'qrz': '0',
        // Request the feed profile used by the reference desktop release.
        'db': '$_database',
        'build': '$_build',
        'version': '6.0',
      },
    );
      final reply = (await (transport ?? _request)(url)).trim();
      // Only the numbers are taken from an update. Its SQL or download is for
      // the desktop and is never run or fetched here.
      int? offered(RegExp update) =>
          int.tryParse(update.firstMatch(reply)?[1] ?? '');
      if (attempt < 5) {
        final database = offered(_databaseUpdate);
        if (database != null && database > _database) {
          _database = database;
          continue;
        }
        final build = offered(_programUpdate);
        if (build != null && build > _build) {
          _build = build;
          continue;
        }
      }
      return BackboneBatch.parse(reply);
    }
  }

  /// [direct] marks a message to one callsign, which the datafeed expects with
  /// a `DM:` prefix.
  Future<int> publish(TrafficEntry report, {bool direct = false}) async {
    final stamp = report.time
        .toUtc()
        .toIso8601String()
        .substring(0, 19)
        .replaceFirst('T', ' ');
    final reply = (await _request(
      _datafeed,
      fields: {
        'cs': report.sender,
        'data': '${direct ? 'DM:' : ''}$stamp\t0\t0\t30\t${report.raw}',
      },
    )).trim();
    return publishedId(reply);
  }

  /// The id the server gave a published item. Anything else is a refusal, and
  /// the server's own words are passed on so the operator can see why.
  static int publishedId(String reply) {
    final id = int.tryParse(reply);
    if (id != null && id > 0) return id;
    final refused = reply.startsWith('ERR::');
    var said = (refused ? reply.substring(5) : reply)
        .replaceAll(RegExp(r'<[^>]*>|\s+'), ' ')
        .replaceAll(RegExp(r' {2,}'), ' ')
        .trim();
    if (said.length > 200) said = '${said.substring(0, 200)}...';
    if (refused && said.isNotEmpty) throw StateError(said);
    // What the server answered when it stopped serving an older release.
    if (said == '0') {
      throw StateError(
        'The server did not accept it (it replied 0). It may require a newer '
        'CommStat version; check for an app update.',
      );
    }
    throw StateError(
      'The backbone did not confirm publication. '
      '${said.isEmpty ? 'Its reply was empty.' : 'It replied: $said'}',
    );
  }

  Future<String> _request(Uri url, {Map<String, String>? fields}) async {
    final client = _client;
    return (() async {
      final request = await (fields == null
          ? client.getUrl(url)
          : client.postUrl(url));
      request.followRedirects = false;
      request.headers.set(HttpHeaders.acceptHeader, 'text/plain');
      request.headers.set(HttpHeaders.userAgentHeader, 'CommStat Go/0.9.33');
      if (fields != null) {
        final payload = utf8.encode(
          fields.entries
              .map(
                (entry) =>
                    '${Uri.encodeQueryComponent(entry.key)}=${Uri.encodeQueryComponent(entry.value)}',
              )
              .join('&'),
        );
        request.headers.contentType = ContentType(
          'application',
          'x-www-form-urlencoded',
          charset: 'utf-8',
        );
        request.contentLength = payload.length;
        request.add(payload);
      }
      final response = await request.close();
      if (response.statusCode != HttpStatus.ok) {
        await response.drain<void>();
        throw HttpException('Backbone returned HTTP ${response.statusCode}.');
      }
      final bytes = BytesBuilder(copy: false);
      await for (final block in response) {
        if (bytes.length + block.length > 4 * 1024 * 1024) {
          throw const FormatException('Backbone reply exceeds 4 MB.');
        }
        bytes.add(block);
      }
      return utf8.decode(bytes.takeBytes());
    })().timeout(const Duration(seconds: 20));
  }

  void close() {
    _http?.close(force: true);
    _http = null;
  }
}
