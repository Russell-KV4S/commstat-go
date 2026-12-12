import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:commstat_go/backbone.dart';
import 'package:commstat_go/field_log.dart';
import 'package:commstat_go/js8_client.dart';
import 'package:commstat_go/statrep.dart';
import 'package:commstat_go/traffic.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> packet(String value, {String cmd = ''}) => {
  'type': 'RX.DIRECTED',
  'value': value,
  'params': {
    'FROM': 'N0TST/P',
    'TO': '@TEST',
    'CMD': cmd,
    'GRID': 'EM63',
    'SNR': -12,
    'UTC': 1796486400000,
  },
};

void main() {
  final time = DateTime.utc(2026, 12, 5, 14, 7);

  test('5.1 fixture decodes with a repeated callsign and JS8 end marker', () {
    final event = TrafficEntry.fromPacket(
      packet('N0TST: N0TST: @TEST ,EM63AA,2,P07,+,POWER OK||WATER OK,{&%} ♢'),
      time,
    )!;
    expect(event.sender, 'N0TST/P');
    expect(event.target, '@TEST');
    expect(event.snr, -12);
    expect(event.time.millisecondsSinceEpoch, 1796486400000);
    final report = event.report!;
    expect(report.grid, 'EM63AA');
    expect(report.codes, '111111111111');
    expect(report.remarks, 'POWER OK\nWATER OK');
    expect(report.encodeBody(), ',EM63AA,2,P07,+,POWER OK||WATER OK,{&%}');
    expect(StatRep.reportId(time), 'P07');
    expect(TrafficEntry.fromRow(event.toRow()).raw, endsWith('♢'));
  });

  test(
    'F!304 and F!301 use distinct scope rules and keep their condition codes',
    () {
      final f304 = StatRep.decode('MSG F!304 12344123 ROAD OPEN')!;
      final f301 = StatRep.decode('MSG F!301 312344123 ROAD OPEN')!;
      expect(f304.format, ReportFormat.legacy304);
      expect(f304.scope, '1');
      expect(f301.format, ReportFormat.legacy301);
      expect(f301.scope, '3');
      expect(f301.codes, f304.codes);
      expect(f301.encodeBody(), 'MSG F!301 312344123 ROAD OPEN');
      expect(f304.encodeBody(), 'MSG F!304 12344123 ROAD OPEN');
      expect(StatRep.decode('MSG F!301 31234'), isNull);
    },
  );

  test(
    'filters commands, group alerts, marquees, check-ins, and heartbeats',
    () {
      for (final (body, kind) in [
        ('CS?', TrafficKind.command),
        ('MSG BULLETIN: NET AT 1900 UTC', TrafficKind.bulletin),
        (',M05,FIRES,{%%}', TrafficKind.bulletin),
        ('MARQUEE: BRIDGE CLOSED', TrafficKind.marquee),
        ('CHECK-IN WITH NET CONTROL', TrafficKind.checkIn),
        ('HEARTBEAT', TrafficKind.heartbeat),
        ('SIGNAL CHECK', TrafficKind.directed),
      ]) {
        final event = TrafficEntry.fromPacket(
          packet('N0TST: @TEST $body ♢', cmd: body == 'HEARTBEAT' ? body : ''),
          time,
        );
        expect(event?.kind, kind, reason: body);
      }
    },
  );

  test(
    'TCP framing survives split reads and reconnects when JS8Call closes',
    () async {
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);
      final client = Js8Client(firstRetry: const Duration(milliseconds: 25));
      addTearDown(client.close);
      final received = client.packets.take(2).toList();
      var connections = 0;

      server.listen((socket) async {
        connections++;
        final event = jsonEncode(packet('N0TST: @TEST CS?'));
        if (connections == 1) {
          socket.write('invalid JSON\n${event.substring(0, 30)}');
          await socket.flush();
          socket.write('${event.substring(30)}\n');
          await socket.close();
        } else {
          socket.write('$event\n');
          await socket.flush();
          socket.destroy();
        }
      });

      client.connect(RigAddress('127.0.0.1', server.port));
      expect(await received.timeout(const Duration(seconds: 3)), hasLength(2));
      expect(connections, 2);
    },
  );

  test(
    'TX checks station state, journals before writing, and sends only once',
    () async {
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);
      final client = Js8Client();
      addTearDown(client.close);
      final submitted = Completer<String>();
      var selected = 'N1BUSY';
      var journaled = false;
      var sends = 0;
      server.listen((socket) {
        addTearDown(socket.destroy);
        socket
            .cast<List<int>>()
            .transform(utf8.decoder)
            .transform(const LineSplitter())
            .listen((line) {
              final request = jsonDecode(line) as Map<String, dynamic>;
              if (request['type'] == 'TX.SEND_MESSAGE') {
                expect(journaled, isTrue);
                sends++;
                submitted.complete(request['value'] as String);
                return;
              }
              final (type, value) = switch (request['type']) {
                'STATION.GET_CALLSIGN' => ('STATION.CALLSIGN', 'N0TST'),
                'RX.GET_CALL_SELECTED' => ('RX.CALL_SELECTED', selected),
                'TX.GET_TEXT' => ('TX.TEXT', ''),
                _ => throw StateError('Unexpected JS8Call API request'),
              };
              socket.writeln(
                jsonEncode({
                  'type': type,
                  'value': value,
                  'params': request['params'],
                }),
              );
            });
      });

      final online = client.states.firstWhere(
        (state) => state == LinkState.online,
      );
      client.connect(RigAddress('127.0.0.1', server.port));
      await online;
      const wire = 'N0TST: @TEST ,EM63,1,P07,+,,{&%}';
      Future<void> journal() async {
        journaled = true;
      }

      await expectLater(
        client.submitReport(wire, 'N0TST', journal),
        throwsStateError,
      );
      expect(journaled, isFalse);
      expect(sends, 0);
      selected = '';
      await client.submitReport(wire, 'N0TST', journal);
      expect(await submitted.future.timeout(const Duration(seconds: 3)), wire);
      expect(sends, 1);
    },
  );

  test('plain and structured MSG messages stay TrafficKind.message', () {
    final plainCheckIn = TrafficEntry.fromPacket({
      'type': 'RX.DIRECTED',
      'value': 'N0TST: KV4S MSG CHECKING IN ON YOU ♢',
      'params': {'FROM': 'N0TST', 'TO': 'KV4S'},
    }, time)!;
    expect(plainCheckIn.kind, TrafficKind.message);

    final structuredWithKeyword = TrafficEntry.fromPacket({
      'type': 'RX.DIRECTED',
      'value': 'N0TST: KV4S MSG ,A01,BULLETIN TEST,{^%} ♢',
      'params': {'FROM': 'N0TST', 'TO': 'KV4S'},
    }, time)!;
    expect(structuredWithKeyword.kind, TrafficKind.message);
  });

  test('BackboneBatch.parse treats quiet replies as nothing new', () {
    for (final reply in ['', '  \n', '0', '1']) {
      expect(BackboneBatch.parse(reply).records, isEmpty, reason: '"$reply"');
    }
  });

  test('BackboneBatch.parse ends the MESSAGES:: block at a blank line', () {
    const reply = '''
10: 2026-12-06 12:00:00\t7.078\t1000\t-10\tN0TST: @TEST ,EM63,1,M00,+,OK,{&%}
MESSAGES::

20: 2026-12-06 12:01:00\t7.078\t1000\t-10\tN0TST: KV4S MSG ,M01,ONE,{^%}
21: 2026-12-06 12:02:00\t7.078\t1000\t-10\tN0TST: KV4S MSG ,M02,TWO,{^%}

30: 2026-12-06 12:03:00\t7.078\t1000\t-10\tN0TST: @TEST ,EM63,1,M03,+,OK,{&%}
''';
    final batch = BackboneBatch.parse(reply);
    expect(batch.records, hasLength(4));
    expect(batch.records[0].stream, BackboneStream.data);
    expect(batch.records[1].stream, BackboneStream.messages);
    expect(batch.records[2].stream, BackboneStream.messages);
    expect(batch.records[3].stream, BackboneStream.data);
  });

  test('Js8Client tears down and reconnects on query timeout', () async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);
    final client = Js8Client(
      firstRetry: const Duration(milliseconds: 25),
      requestTimeout: const Duration(milliseconds: 80),
    );
    addTearDown(client.close);

    var connections = 0;
    final reconnected = Completer<void>();
    server.listen((socket) {
      addTearDown(socket.destroy);
      connections++;
      if (connections >= 2 && !reconnected.isCompleted) {
        reconnected.complete();
      }
      // Deliberately never reply so stationCallsign() times out.
    });

    final online = client.states.firstWhere((s) => s == LinkState.online);
    client.connect(RigAddress('127.0.0.1', server.port));
    await online;

    await expectLater(client.stationCallsign(), throwsStateError);
    await reconnected.future.timeout(const Duration(seconds: 3));
    expect(connections, greaterThanOrEqualTo(2));
  });
}
