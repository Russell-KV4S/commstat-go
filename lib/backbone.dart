import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'directed_log.dart';
import 'traffic.dart';

enum BackboneStream { data, messages }

class BackboneRecord {
  const BackboneRecord(this.stream, this.id, this.entry);
  final BackboneStream stream;
  final int id;
  final TrafficEntry? entry;
  String get identity => '${stream.name}:$id';
}

class BackboneBatch {
  const BackboneBatch(this.records);

  final List<BackboneRecord> records;

  static final _row = RegExp(r'^(\d+):\s+(.+)$');
  static final _deletion = RegExp(r'^::(?:STATREP|MESSAGE)-DELETE::\d+$');

  static BackboneBatch parse(String reply) {
    final contents = reply.trim().replaceAll('\r\n', '\n');
    if (contents == '1') return const BackboneBatch([]);
    if (contents.isEmpty || contents == '0') {
      throw const FormatException(
        'The backbone did not return a traffic feed.',
      );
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
    var messageLines = false;
    for (final raw in contents.split('\n')) {
      final line = raw.trim();
      if (line == 'MESSAGES::') {
        stream = BackboneStream.messages;
        messageLines = false;
        recognized = true;
        continue;
      }
      if (line.isEmpty) {
        if (messageLines) stream = BackboneStream.data;
        continue;
      }
      final row = _row.firstMatch(line);
      if (row == null) continue;
      final id = int.tryParse(row[1]!);
      if (id == null || id <= 0) continue;
      if (stream == BackboneStream.messages) messageLines = true;
      final payload = row[2]!;
      if (_deletion.hasMatch(payload) || payload.startsWith('::DELIVERED::')) {
        // Desktop administrative records advance the feed without altering local history.
        records.add(BackboneRecord(stream, id, null));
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

class BackboneClient {
  const BackboneClient();

  static final _heartbeat = Uri.https('commstat.app', '/heartbeat-808585.php');
  static final _datafeed = Uri.https('commstat.app', '/datafeed-808585.php');

  Future<BackboneBatch> fetch(
    String callsign,
    ({int data, int messages}) cursor,
  ) async {
    final url = _heartbeat.replace(
      queryParameters: {
        'cs': callsign,
        'id': cursor.data.toString(),
        'msg': cursor.messages.toString(),
        'qrz': '0',
        // Request the feed profile used by the reference desktop release.
        'db': '45',
        'build': '114',
        'version': '5.9.2',
      },
    );
    return BackboneBatch.parse(await _request(url));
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
    final id = int.tryParse(reply);
    if (id == null || id <= 0) {
      if (reply.startsWith('ERR::') && reply.length <= 160) {
        throw StateError(reply.substring(5).trim());
      }
      throw StateError('The backbone did not confirm publication.');
    }
    return id;
  }

  Future<String> _request(Uri url, {Map<String, String>? fields}) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      return await (() async {
        final request = await (fields == null
            ? client.getUrl(url)
            : client.postUrl(url));
        request.followRedirects = false;
        request.headers.set(HttpHeaders.acceptHeader, 'text/plain');
        request.headers.set(HttpHeaders.userAgentHeader, 'CommStat Go/0.9.4');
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
    } finally {
      client.close(force: true);
    }
  }
}
