import 'dart:convert';

import 'package:sqflite/sqflite.dart';

import 'backbone.dart';
import 'directed_log.dart';
import 'directed_source.dart';
import 'news_feed.dart';
import 'operator_options.dart';
import 'station_grid.dart';
import 'traffic.dart';

class RigAddress {
  const RigAddress(this.host, this.port);
  final String host;
  final int port;

  @override
  String toString() => host.contains(':') ? '[$host]:$port' : '$host:$port';
}

class FieldLog {
  Future<Database>? _opening;
  Future<Database> get _database => _opening ??= _open();

  Future<Database> _open() async {
    try {
      return await openDatabase(
        '${await getDatabasesPath()}/commstat_go.db',
        version: 7,
        onConfigure: (db) async {
          try {
            await db.rawQuery('PRAGMA journal_mode=WAL');
            await db.rawQuery('PRAGMA synchronous=NORMAL');
          } catch (_) {}
        },
        onCreate: (db, _) async {
          await db.execute('''
            CREATE TABLE traffic (
              id INTEGER PRIMARY KEY, time INTEGER NOT NULL, kind TEXT NOT NULL,
              direction TEXT NOT NULL, sender TEXT NOT NULL, target TEXT NOT NULL,
              body TEXT NOT NULL, raw TEXT NOT NULL, grid TEXT NOT NULL, snr INTEGER
            )
          ''');
          await db.execute(
            'CREATE INDEX traffic_by_time ON traffic(time DESC, id DESC)',
          );
          await db.execute(
            'CREATE INDEX traffic_by_kind ON traffic(kind, time DESC, id DESC)',
          );
          await db.execute('''
            CREATE TABLE rig (
              id INTEGER PRIMARY KEY CHECK (id = 1), host TEXT NOT NULL,
              port INTEGER NOT NULL, reconnect INTEGER NOT NULL
            )
          ''');
          await _createVersionTwo(db);
          await _createVersionThree(db);
          await _createVersionFour(db);
          await _createVersionFive(db);
          await _createVersionSix(db);
        },
        onUpgrade: (db, oldVersion, _) async {
          if (oldVersion < 2) {
            await _createVersionTwo(db);
            await _backfillStations(db);
          }
          if (oldVersion < 3) await _createVersionThree(db);
          if (oldVersion < 4) await _createVersionFour(db);
          if (oldVersion < 5) await _createVersionFive(db);
          if (oldVersion < 6) await _createVersionSix(db);
          if (oldVersion >= 3 && oldVersion < 7) {
            // Earlier builds could move the message bookmark past real
            // messages. Fetch them again; duplicates are ignored.
            await db.execute('UPDATE feed_cursor SET message_cursor = 0');
          }
        },
      );
    } catch (_) {
      _opening = null;
      rethrow;
    }
  }

  Future<void> close() async {
    final opening = _opening;
    _opening = null;
    if (opening != null) {
      final db = await opening;
      await db.close();
    }
  }

  Future<void> _createVersionTwo(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE news_feed (
        id INTEGER PRIMARY KEY CHECK (id = 1), url TEXT NOT NULL,
        headlines TEXT NOT NULL, updated INTEGER
      )
    ''');
    await db.execute('''
      CREATE TABLE stations (
        callsign TEXT PRIMARY KEY NOT NULL, grid TEXT NOT NULL,
        position_time INTEGER NOT NULL, status TEXT NOT NULL,
        report_time INTEGER NOT NULL, report_grid TEXT NOT NULL
      )
    ''');
  }

  Future<void> _createVersionThree(DatabaseExecutor db) async {
    await db.execute(
      "ALTER TABLE traffic ADD COLUMN source TEXT NOT NULL DEFAULT 'js8'",
    );
    await db.execute(
      "UPDATE traffic SET source = 'local' WHERE direction != 'received'",
    );
    await db.execute(
      'CREATE INDEX traffic_by_wire ON traffic(sender, target, time)',
    );
    await db.execute('''
      CREATE TABLE operator_settings (
        id INTEGER PRIMARY KEY CHECK (id = 1), callsign TEXT NOT NULL,
        notifications INTEGER NOT NULL, backbone INTEGER NOT NULL
      )
    ''');
    await db.execute('''
      CREATE TABLE feed_cursor (
        callsign TEXT PRIMARY KEY NOT NULL,
        data_cursor INTEGER NOT NULL, message_cursor INTEGER NOT NULL
      )
    ''');
    await db.execute('''
      CREATE TABLE traffic_links (
        source TEXT NOT NULL, identity TEXT NOT NULL, traffic_id INTEGER NOT NULL,
        PRIMARY KEY (source, identity)
      )
    ''');
    await db.execute(
      'CREATE INDEX links_by_traffic ON traffic_links(source, traffic_id)',
    );
  }

  Future<void> _createVersionFour(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE directed_follow (
        id INTEGER PRIMARY KEY CHECK (id = 1), token TEXT NOT NULL,
        name TEXT NOT NULL, byte_offset INTEGER NOT NULL, anchor BLOB NOT NULL,
        caught_up INTEGER NOT NULL
      )
    ''');
  }

  /// Lets the operator ask for an alert on every StatRep, not just priority ones.
  Future<void> _createVersionSix(DatabaseExecutor db) async {
    await db.execute(
      'ALTER TABLE operator_settings ADD COLUMN all_reports INTEGER NOT NULL DEFAULT 0',
    );
  }

  /// Messages become their own kind, with a table remembering which are read.
  /// Messages already stored count as read so the mailbox starts empty.
  Future<void> _createVersionFive(DatabaseExecutor db) async {
    await db.execute(
      "UPDATE traffic SET kind = 'message' WHERE kind = 'directed' AND UPPER(body) LIKE 'MSG %'",
    );
    await db.execute(
      'CREATE TABLE mail_read (traffic_id INTEGER PRIMARY KEY NOT NULL)',
    );
    await db.execute(
      "INSERT INTO mail_read(traffic_id) SELECT id FROM traffic WHERE kind = 'message'",
    );
  }

  /// A clause leaving out rows sent by [blocked] stations, or null.
  static (String, List<Object?>)? _notBlocked(
    Set<String> blocked, [
    String column = 'sender',
  ]) {
    if (blocked.isEmpty) return null;
    final marks = List.filled(blocked.length, '?').join(', ');
    return (
      "UPPER(CASE WHEN INSTR($column, '/') > 0 THEN SUBSTR($column, 1, INSTR($column, '/') - 1) ELSE $column END) NOT IN ($marks)",
      blocked.toList(),
    );
  }

  Future<int> unreadMailCount(
    String callsign, {
    Set<String> blocked = const {},
  }) async {
    final trimmed = callsign.trim();
    if (trimmed.isEmpty) return 0;
    final base = trimmed.split('/').first.toUpperCase();
    final hidden = _notBlocked(blocked, 't.sender');
    final rows = await (await _database).rawQuery(
      '''
      SELECT COUNT(*) AS count FROM traffic t
      LEFT JOIN mail_read r ON r.traffic_id = t.id
      WHERE t.kind = ? AND r.traffic_id IS NULL
        AND NOT t.target LIKE '@%'
        AND UPPER(CASE WHEN INSTR(t.sender, '/') > 0 THEN SUBSTR(t.sender, 1, INSTR(t.sender, '/') - 1) ELSE t.sender END) != ?
        AND UPPER(CASE WHEN INSTR(t.target, '/') > 0 THEN SUBSTR(t.target, 1, INSTR(t.target, '/') - 1) ELSE t.target END) = ?
        ${hidden == null ? '' : 'AND ${hidden.$1}'}
      ''',
      [TrafficKind.message.name, base, base, ...?hidden?.$2],
    );
    return Sqflite.firstIntValue(rows) ?? 0;
  }

  Future<void> deleteRow(int id) async =>
      (await _database).delete('traffic', where: 'id = ?', whereArgs: [id]);

  /// Messages with their row ids and optional backbone global ID, newest first.
  Future<List<(int, int?, TrafficEntry)>> messageTraffic({
    int limit = 1000,
  }) async {
    final rows = await (await _database).rawQuery(
      '''
      SELECT t.*, (
        SELECT l.identity FROM traffic_links l
        WHERE l.traffic_id = t.id AND l.source = ?
        LIMIT 1
      ) AS backbone_identity
      FROM traffic t
      WHERE t.kind = ?
      ORDER BY t.time DESC, t.id DESC
      LIMIT ?
      ''',
      [TrafficSource.backbone.name, TrafficKind.message.name, limit],
    );
    return [
      for (final row in rows)
        (
          row['id'] as int,
          _parseBackboneId(row['backbone_identity'] as String?),
          TrafficEntry.fromRow(row),
        ),
    ];
  }

  static int? _parseBackboneId(String? identity) {
    if (identity == null || identity.isEmpty) return null;
    final colon = identity.indexOf(':');
    return int.tryParse(colon >= 0 ? identity.substring(colon + 1) : identity);
  }

  /// Messages with their row ids, newest first.
  Future<List<(int, TrafficEntry)>> mailbox({
    required int limit,
    Set<String> blocked = const {},
  }) async {
    final hidden = _notBlocked(blocked);
    final rows = await (await _database).query(
      'traffic',
      where: hidden == null ? 'kind = ?' : 'kind = ? AND ${hidden.$1}',
      whereArgs: [TrafficKind.message.name, ...?hidden?.$2],
      orderBy: 'time DESC, id DESC',
      limit: limit,
    );
    return [
      for (final row in rows) (row['id'] as int, TrafficEntry.fromRow(row)),
    ];
  }

  Future<Set<int>> readMailIds() async => {
    for (final row in await (await _database).query('mail_read'))
      row['traffic_id'] as int,
  };

  Future<void> markMailRead(Iterable<int> ids) async {
    final batch = (await _database).batch();
    for (final id in ids) {
      batch.insert('mail_read', {
        'traffic_id': id,
      }, conflictAlgorithm: ConflictAlgorithm.ignore);
    }
    await batch.commit(noResult: true);
  }

  Future<DirectedSource?> directedSource() async {
    final rows = await (await _database).query('directed_follow', limit: 1);
    return rows.isEmpty ? null : DirectedSource.fromRow(rows.single);
  }

  Future<void> setDirectedSource(DirectedSource? source) async {
    final db = await _database;
    if (source == null) {
      await db.delete('directed_follow', where: 'id = 1');
    } else {
      await db.insert(
        'directed_follow',
        source.toRow(),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
  }

  Future<void> advanceDirectedSource(DirectedSource source) async =>
      (await _database).update(
        'directed_follow',
        {
          'byte_offset': source.offset,
          'anchor': source.anchor,
          'caught_up': source.caughtUp ? 1 : 0,
        },
        where: 'id = 1 AND token = ?',
        whereArgs: [source.token],
      );

  Future<OperatorOptions> operatorOptions() => _readOperator();

  Future<OperatorOptions> _readOperator([DatabaseExecutor? transaction]) async {
    final db = transaction ?? await _database;
    final rows = await db.query('operator_settings', limit: 1);
    return rows.isEmpty
        ? const OperatorOptions()
        : OperatorOptions.fromRow(rows.single);
  }

  Future<void> saveOperator(OperatorOptions options) async =>
      (await _database).insert(
        'operator_settings',
        options.toRow(),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );

  Future<({int data, int messages})> backboneCursor(
    String callsign, [
    DatabaseExecutor? transaction,
  ]) async {
    final db = transaction ?? await _database;
    final rows = await db.query(
      'feed_cursor',
      where: 'callsign = ?',
      whereArgs: [callsign],
    );
    if (rows.isEmpty) return (data: 0, messages: 0);
    return (
      data: rows.single['data_cursor'] as int,
      messages: rows.single['message_cursor'] as int,
    );
  }

  Future<List<(int, TrafficEntry)>> storeBackbone(
    String callsign,
    BackboneBatch batch,
  ) async => (await _database).transaction((transaction) async {
    final options = await _readOperator(transaction);
    if (!options.backbone ||
        options.callsign.isNotEmpty && options.callsign != callsign) {
      return [];
    }
    final cursor = await backboneCursor(callsign, transaction);
    var data = cursor.data;
    var messages = cursor.messages;
    final inserted = <(int, TrafficEntry)>[];
    for (final record in batch.records) {
      if (record.stream == BackboneStream.data) {
        if (record.id <= cursor.data) continue;
        if (record.id > data) data = record.id;
      } else {
        if (record.id <= cursor.messages) continue;
        if (record.id > messages) messages = record.id;
      }
      if (record.deletes case final target?) {
        await _deleteFromBackbone(transaction, target.kind, target.id);
        continue;
      }
      final entry = record.entry;
      if (entry == null) continue;
      final id = await _incoming(transaction, entry, identity: record.identity);
      if (id != null) inserted.add((id, entry));
    }
    await transaction.insert('feed_cursor', {
      'callsign': callsign,
      'data_cursor': data,
      'message_cursor': messages,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
    return inserted;
  });

  /// Removes what the server says was deleted, however else it was also heard,
  /// and works the sender's map status out again from what is left.
  Future<void> _deleteFromBackbone(
    DatabaseExecutor db,
    TrafficKind kind,
    int globalId,
  ) async {
    final rows = await db.rawQuery(
      '''
      SELECT t.id, t.sender FROM traffic t
      JOIN traffic_links l ON l.traffic_id = t.id
      WHERE l.source = ? AND l.identity IN (?, ?) AND t.kind = ?
      ''',
      [
        TrafficSource.backbone.name,
        for (final stream in BackboneStream.values) '${stream.name}:$globalId',
        kind.name,
      ],
    );
    for (final row in rows) {
      final id = row['id'] as int;
      await db.delete('traffic', where: 'id = ?', whereArgs: [id]);
      // Row ids can be reused, so nothing may keep pointing at this one.
      await db.delete('traffic_links', where: 'traffic_id = ?', whereArgs: [id]);
      await db.delete('mail_read', where: 'traffic_id = ?', whereArgs: [id]);
      final sender = row['sender'] as String;
      await db.delete('stations', where: 'callsign = ?', whereArgs: [sender]);
      final remaining = await db.query(
        'traffic',
        where: 'sender = ?',
        whereArgs: [sender],
        orderBy: 'time, id',
      );
      for (final other in remaining) {
        final entry = TrafficEntry.fromRow(other);
        if (StationPin.tracks(entry)) await _observe(db, entry);
      }
    }
  }

  Future<List<(int, TrafficEntry)>> importDirected(
    List<DirectedLogLine> lines,
  ) async => (await _database).transaction((transaction) async {
    final inserted = <(int, TrafficEntry)>[];
    for (final line in lines) {
      final id = await _incoming(
        transaction,
        line.entry,
        identity: line.identity,
      );
      if (id != null) inserted.add((id, line.entry));
    }
    return inserted;
  });

  Future<void> _link(
    DatabaseExecutor db,
    TrafficSource source,
    String identity,
    int id,
  ) async {
    await db.insert('traffic_links', {
      'source': source.name,
      'identity': identity,
      'traffic_id': id,
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
  }

  Future<int?> receive(TrafficEntry entry) async => (await _database)
      .transaction((transaction) => _incoming(transaction, entry));

  Future<int?> _incoming(
    DatabaseExecutor db,
    TrafficEntry entry, {
    String? identity,
  }) async {
    if (identity != null &&
        (await db.query(
          'traffic_links',
          columns: ['traffic_id'],
          where: 'source = ? AND identity = ?',
          whereArgs: [entry.source.name, identity],
          limit: 1,
        )).isNotEmpty) {
      return null;
    }

    final time = entry.time.millisecondsSinceEpoch;
    final limit =
        entry.kind == TrafficKind.report || entry.kind == TrafficKind.bulletin
        ? 600000
        : 30000;
    // A Split Mode pair can arrive further apart than two copies of one text.
    final split = entry.splitKey;
    final window = split == null ? limit : 600000;
    final candidates = await db.rawQuery(
      '''
      SELECT traffic.* FROM traffic
      WHERE sender = ? AND target = ? AND time BETWEEN ? AND ?
        AND direction IN ('received', 'submitted', 'published')
        AND (source != ? OR time = ?)
        AND NOT EXISTS (
          SELECT 1 FROM traffic_links
          WHERE traffic_links.traffic_id = traffic.id AND traffic_links.source = ?
        )
      ORDER BY ABS(time - ?)
    ''',
      [
        entry.sender,
        entry.target,
        time - window,
        time + window,
        entry.source.name,
        time,
        entry.source == TrafficSource.directedFile ? entry.source.name : '',
        time,
      ],
    );
    final wire = entry.comparisonBody;
    for (final row in candidates) {
      final previous = TrafficEntry.fromRow(row);
      final isBackbone =
          entry.source == TrafficSource.backbone ||
          previous.source == TrafficSource.backbone;
      final delta = (time - previous.time.millisecondsSinceEpoch).abs();
      final same = previous.comparisonBody == wire;
      final splitPair =
          !same &&
          split != null &&
          isBackbone &&
          previous.splitKey == split &&
          delta <= window;
      if (!splitPair &&
          (!same || delta > (isBackbone ? limit : 30000))) {
        continue;
      }
      final id = row['id'] as int;
      if (identity != null) await _link(db, entry.source, identity, id);
      // Keep the fuller text of the two, whichever arrived first.
      if (splitPair &&
          entry.source == TrafficSource.backbone &&
          wire.length > previous.comparisonBody.length) {
        await db.update(
          'traffic',
          {'body': entry.body},
          where: 'id = ?',
          whereArgs: [id],
        );
      }
      if (entry.source == TrafficSource.js8 &&
          previous.direction == Direction.received &&
          previous.source != TrafficSource.js8) {
        await db.update(
          'traffic',
          {
            'source': entry.source.name,
            'snr': entry.snr ?? previous.snr,
            if (entry.grid.isNotEmpty) 'grid': entry.grid,
          },
          where: 'id = ?',
          whereArgs: [id],
        );
      }
      if (StationPin.tracks(entry)) await _observe(db, entry);
      return null;
    }

    final id = await db.insert('traffic', entry.toRow());
    if (identity != null) await _link(db, entry.source, identity, id);
    if (StationPin.tracks(entry)) await _observe(db, entry);
    return id;
  }

  /// Swaps in the longer Internet text of a Split Mode item we sent by radio.
  Future<void> replaceText(int id, String body, String raw) async {
    await (await _database).update(
      'traffic',
      {'body': body, 'raw': raw},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<void> markPublished(
    int id,
    int serverId, {
    BackboneStream? stream,
  }) async => (await _database).transaction((transaction) async {
    await transaction.update(
      'traffic',
      {'direction': Direction.published.name},
      where: 'id = ?',
      whereArgs: [id],
    );
    final rows = await transaction.query(
      'traffic',
      where: 'id = ?',
      whereArgs: [id],
    );
    final resolved =
        stream ??
        (rows.isNotEmpty && rows.single['kind'] == TrafficKind.message.name
            ? BackboneStream.messages
            : BackboneStream.data);
    await _link(
      transaction,
      TrafficSource.backbone,
      '${resolved.name}:$serverId',
      id,
    );
    if (rows.isNotEmpty) {
      await _observe(transaction, TrafficEntry.fromRow(rows.single));
    }
  });

  Future<void> _backfillStations(DatabaseExecutor db) async {
    final stations = <String, StationPin>{};
    var cursor = 0;
    while (true) {
      final rows = await db.query(
        'traffic',
        where: "id > ? AND direction IN ('received', 'submitted') AND (kind = 'report' OR grid != '')",
        whereArgs: [cursor],
        orderBy: 'id',
        limit: 250,
      );
      if (rows.isEmpty) break;
      cursor = rows.last['id'] as int;
      for (final row in rows) {
        final entry = TrafficEntry.fromRow(row);
        final next = StationPin.observe(stations[entry.sender], entry);
        if (next != null) stations[entry.sender] = next;
      }
    }
    final batch = db.batch();
    for (final station in stations.values) {
      batch.insert('stations', station.toRow());
    }
    await batch.commit(noResult: true);
  }

  Future<void> _observe(DatabaseExecutor db, TrafficEntry entry) async {
    final rows = await db.query(
      'stations',
      where: 'callsign = ?',
      whereArgs: [entry.sender],
    );
    final previous = rows.isEmpty ? null : StationPin.fromRow(rows.single);
    final next = StationPin.observe(previous, entry);
    if (next != null && !identical(next, previous)) {
      await db.insert(
        'stations',
        next.toRow(),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
  }

  Future<int> add(TrafficEntry entry) async {
    final db = await _database;
    if (!StationPin.tracks(entry)) return db.insert('traffic', entry.toRow());
    return db.transaction((transaction) async {
      final id = await transaction.insert('traffic', entry.toRow());
      await _observe(transaction, entry);
      return id;
    });
  }

  Future<void> markSubmitted(int id) async =>
      (await _database).transaction((transaction) async {
        await transaction.update(
          'traffic',
          {'direction': Direction.submitted.name},
          where: 'id = ?',
          whereArgs: [id],
        );
        final rows = await transaction.query(
          'traffic',
          where: 'id = ?',
          whereArgs: [id],
        );
        if (rows.isNotEmpty) {
          await _observe(transaction, TrafficEntry.fromRow(rows.single));
        }
      });

  Future<List<StationPin>> stations({Set<String> blocked = const {}}) async {
    final hidden = _notBlocked(blocked, 'callsign');
    final rows = await (await _database).query(
      'stations',
      where: hidden == null ? "grid != ''" : "grid != '' AND ${hidden.$1}",
      whereArgs: hidden?.$2,
      orderBy: 'callsign',
    );
    return rows.map(StationPin.fromRow).toList(growable: false);
  }

  Future<NewsFeed?> loadNews() async {
    final rows = await (await _database).query('news_feed', limit: 1);
    return rows.isEmpty ? null : NewsFeed.fromRow(rows.single);
  }

  Future<void> setNewsSource(Uri? source) async {
    final db = await _database;
    if (source == null) {
      await db.delete('news_feed', where: 'id = 1');
      return;
    }
    await db.insert('news_feed', {
      'id': 1,
      'url': source.toString(),
      'headlines': '[]',
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> cacheNews(NewsFeed feed) async => (await _database).update(
    'news_feed',
    {
      'headlines': jsonEncode(
        feed.headlines.map((headline) => headline.toJson()).toList(),
      ),
      'updated': feed.updated?.millisecondsSinceEpoch,
    },
    where: 'id = 1 AND url = ?',
    whereArgs: [feed.url.toString()],
  );

  Future<List<TrafficEntry>> entries({
    TrafficKind? kind,
    Iterable<String> groups = const [],
    String query = '',
    bool hideSnr = false,
    bool hideHeartbeats = false,
    bool hideAcks = false,
    Set<String> blocked = const {},
    required int limit,
  }) async {
    final where = <String>[];
    final args = <Object?>[];
    if (_notBlocked(blocked) case (final clause, final calls)?) {
      where.add(clause);
      args.addAll(calls);
    }
    if (hideSnr) {
      // Signal reports such as "SNR -12" or "HEARTBEAT SNR +03", and SNR
      // queries: text that is only "SNR?", repeated or not, with the
      // destination and JS8Call's end-of-message diamond, such as
      // "SNR? @AMRRON SNR? ♢".
      where.add(
        "NOT (UPPER(TRIM(body)) GLOB 'SNR [-+0-9]*' OR "
        "UPPER(TRIM(body)) GLOB 'HEARTBEAT SNR [-+0-9]*' OR "
        "(INSTR(UPPER(body), 'SNR?') > 0 AND TRIM(REPLACE(REPLACE(REPLACE("
        "REPLACE(REPLACE(UPPER(body), 'SNR?', ''), '♢', ''), '♦', ''), "
        "'◊', ''), UPPER(target), '')) = ''))",
      );
    }
    if (hideHeartbeats) where.add("kind != 'heartbeat'");
    if (hideAcks) {
      // Bare acknowledgements: text that is only ACK, repeated or not, with
      // the destination, the sender and JS8Call's end-of-message diamond,
      // such as "ACK K4THR ACK ◊". The callsigns go first, so one with ACK
      // in it (W1ACK) is neither cut apart nor taken for an ACK.
      const calls =
          "REPLACE(REPLACE(UPPER(body), UPPER(target), ''), UPPER(sender), '')";
      where.add(
        "NOT (INSTR($calls, 'ACK') > 0 AND TRIM(REPLACE(REPLACE(REPLACE("
        "REPLACE(REPLACE($calls, 'ACK', ''), '♢', ''), '♦', ''), '◊', ''), "
        "':', '')) = '')",
      );
    }
    final wanted = {for (final group in groups) group.toUpperCase()};
    if (wanted.isNotEmpty) {
      where.add(
        "UPPER(target) IN "
        "(${List.filled(wanted.length, '?').join(',')})",
      );
      args.addAll(wanted);
    } else if (kind != null) {
      where.add('kind = ?');
      args.add(kind.name);
    }
    final text = query.trim();
    if (text.isNotEmpty) {
      final like =
          '%${text.replaceAll('!', '!!').replaceAll('%', '!%').replaceAll('_', '!_')}%';
      where.add(
        "(sender LIKE ? ESCAPE '!' OR target LIKE ? ESCAPE '!' OR body LIKE ? ESCAPE '!' OR grid LIKE ? ESCAPE '!')",
      );
      args.addAll([like, like, like, like]);
    }
    final rows = await (await _database).query(
      'traffic',
      where: where.isEmpty ? null : where.join(' AND '),
      whereArgs: args.isEmpty ? null : args,
      orderBy: 'time DESC, id DESC',
      limit: limit,
    );
    return rows.map(TrafficEntry.fromRow).toList();
  }

  Future<(RigAddress, bool)?> loadAddress() async {
    final rows = await (await _database).query('rig', limit: 1);
    if (rows.isEmpty) return null;
    final row = rows.single;
    return (
      RigAddress(row['host'] as String, row['port'] as int),
      row['reconnect'] == 1,
    );
  }

  Future<void> saveAddress(
    RigAddress address, {
    required bool reconnect,
  }) async {
    await (await _database).insert('rig', {
      'id': 1,
      'host': address.host,
      'port': address.port,
      'reconnect': reconnect ? 1 : 0,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }
}
