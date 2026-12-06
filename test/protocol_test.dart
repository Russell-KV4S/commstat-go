import 'dart:async';
import 'dart:convert';
import 'dart:io';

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

  test('speed changes are guarded and confirmed by JS8Call', () async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);
    final client = Js8Client();
    addTearDown(client.close);
    var speed = 0;
    var transmitText = 'QUEUED';
    var accepts = true;
    var changes = 0;
    server.listen((socket) {
      addTearDown(socket.destroy);
      socket
          .cast<List<int>>()
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen((line) {
            final request = jsonDecode(line) as Map<String, dynamic>;
            final params = request['params'] as Map<String, dynamic>;
            if (request['type'] == 'MODE.SET_SPEED') {
              changes++;
              if (accepts) speed = params['SPEED'] as int;
              return;
            }
            final isSpeed = request['type'] == 'MODE.GET_SPEED';
            socket.writeln(
              jsonEncode({
                'type': isSpeed ? 'MODE.SPEED' : 'TX.TEXT',
                'value': isSpeed ? '' : transmitText,
                'params': {'_ID': params['_ID'], if (isSpeed) 'SPEED': speed},
              }),
            );
          });
    });

    final online = client.states.firstWhere(
      (state) => state == LinkState.online,
    );
    client.connect(RigAddress('127.0.0.1', server.port));
    await online;
    expect(await client.speed(), 0);
    await expectLater(client.setSpeed(1), throwsStateError);
    expect(changes, 0);
    transmitText = '';
    expect(await client.setSpeed(4), 4);
    accepts = false;
    expect(await client.setSpeed(8), 4);
    await expectLater(client.setSpeed(3), throwsArgumentError);
    expect(changes, 2);
  });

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
}
