import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'field_log.dart';

enum LinkState {
  offline('Offline'),
  connecting('Connecting'),
  online('Connected'),
  retrying('Reconnecting');

  const LinkState(this.label);
  final String label;
}

/// JS8Call speed modes and the values MODE.SET_SPEED takes for them.
const js8Speeds = {4: 'Slow', 0: 'Normal', 1: 'Fast', 2: 'Turbo', 8: 'Ultra'};

class Js8Client {
  Js8Client({
    this.firstRetry = const Duration(seconds: 2),
    this.requestTimeout = const Duration(seconds: 4),
  });

  final Duration firstRetry, requestTimeout;
  final _packets = StreamController<Map<String, dynamic>>.broadcast();
  final _states = StreamController<LinkState>.broadcast();
  Stream<Map<String, dynamic>> get packets => _packets.stream;
  Stream<LinkState> get states => _states.stream;

  Socket? _socket;
  Timer? _retry;
  int _generation = 0, _failureCount = 0, _lastRequest = 0;
  LinkState _state = LinkState.offline;
  LinkState get state => _state;
  RigAddress? _address;
  String? error;
  bool _transmitting = false;

  void connect(RigAddress address) {
    disconnect();
    _address = address;
    unawaited(_open(address, _generation));
  }

  void disconnect() {
    _generation++;
    _retry?.cancel();
    _socket?.destroy();
    _socket = null;
    error = null;
    _failureCount = 0;
    _change(LinkState.offline);
  }

  void _change(LinkState next) {
    _state = next;
    _states.add(next);
  }

  Future<void> _open(RigAddress address, int generation) async {
    _change(LinkState.connecting);
    try {
      final socket = await Socket.connect(
        address.host,
        address.port,
        timeout: requestTimeout,
      );
      if (generation != _generation) {
        socket.destroy();
        return;
      }
      _socket = socket;
      error = null;
      _change(LinkState.online);
      socket
          .cast<List<int>>()
          .transform(const Utf8Decoder(allowMalformed: true))
          .transform(const LineSplitter())
          .listen(
            (line) {
              if (!identical(socket, _socket)) return;
              try {
                final packet = jsonDecode(line);
                if (packet is Map<String, dynamic>) {
                  _failureCount = 0;
                  _packets.add(packet);
                }
              } on FormatException {
                // A malformed event does not affect the next newline-delimited event.
              }
            },
            onError: (Object reason) {
              if (identical(socket, _socket)) _lost(generation, reason);
            },
            onDone: () {
              if (identical(socket, _socket)) {
                _lost(generation, 'JS8Call closed the connection.');
              }
            },
            cancelOnError: true,
          );
    } on SocketException catch (reason) {
      _lost(generation, reason.message);
    } on ArgumentError catch (reason) {
      _lost(generation, reason.message ?? 'Invalid host.');
    }
  }

  void _lost(int generation, Object reason) {
    if (generation != _generation) return;
    _socket?.destroy();
    _socket = null;
    error = reason.toString();
    _change(LinkState.retrying);
    final exponent = _failureCount.clamp(0, 4);
    _failureCount++;
    _retry = Timer(
      firstRetry * (1 << exponent),
      () => unawaited(_open(_address!, generation)),
    );
  }

  Future<void> _write(
    Socket socket,
    String type,
    int id, [
    String value = '',
    Map<String, Object> params = const {},
  ]) async {
    if (!identical(socket, _socket)) {
      throw StateError('Connection changed. Reconnect and try again.');
    }
    socket.add(
      utf8.encode(
        '${jsonEncode({
          'type': type,
          'value': value,
          'params': {...params, '_ID': id},
        })}\n',
      ),
    );
    await socket.flush().timeout(requestTimeout);
  }

  int _nextId() {
    final now = DateTime.now().millisecondsSinceEpoch;
    return _lastRequest = now > _lastRequest ? now : _lastRequest + 1;
  }

  Future<String> _queryText(
    Socket socket,
    String request,
    String response,
  ) async => (await _query(socket, request, response))['value'] as String;

  Future<Map<String, dynamic>> _query(
    Socket socket,
    String request,
    String response,
  ) async {
    final id = _nextId();
    final reply = Completer<Map<String, dynamic>>();
    final sub = packets.listen((packet) {
      final params = packet['params'];
      if (packet['type'] == response &&
          packet['value'] is String &&
          params is Map &&
          params['_ID'].toString() == id.toString() &&
          !reply.isCompleted) {
        reply.complete(packet);
      }
    });
    final stateSub = states.listen((state) {
      if (!identical(socket, _socket) && !reply.isCompleted) {
        reply.complete(const {});
      }
    });
    try {
      await _write(socket, request, id);
      final value = await reply.future.timeout(
        requestTimeout,
        onTimeout: () => throw StateError('JS8Call did not reply to $request.'),
      );
      if (!identical(socket, _socket)) {
        throw StateError('The connection to JS8Call was lost.');
      }
      return value;
    } finally {
      await stateSub.cancel();
      await sub.cancel();
    }
  }

  Future<String> stationCallsign() async {
    final socket = _socket;
    if (socket == null) return '';
    final callsign = await _queryText(
      socket,
      'STATION.GET_CALLSIGN',
      'STATION.CALLSIGN',
    );
    return callsign.trim().toUpperCase();
  }

  Future<int> _readSpeed(Socket socket) async {
    final reply = await _query(socket, 'MODE.GET_SPEED', 'MODE.SPEED');
    final speed = (reply['params'] as Map)['SPEED'];
    if (speed is! int) throw StateError('JS8Call did not report its speed.');
    return speed;
  }

  Future<int> speed() {
    final socket = _socket;
    if (socket == null) throw StateError('Connect to JS8Call first.');
    return _readSpeed(socket);
  }

  /// Changes the station's speed and returns the speed JS8Call then reports.
  Future<int> setSpeed(int speed) async {
    if (!js8Speeds.containsKey(speed)) {
      throw ArgumentError.value(speed, 'speed');
    }
    final socket = _socket;
    if (socket == null) throw StateError('Connect to JS8Call first.');
    if (_transmitting) {
      throw StateError('Wait for the current station request to finish.');
    }
    _transmitting = true;
    try {
      final transmitText = await _queryText(socket, 'TX.GET_TEXT', 'TX.TEXT');
      if (transmitText.trim().isNotEmpty) {
        throw StateError(
          'Clear the transmit text in JS8Call before changing speed.',
        );
      }
      await _write(socket, 'MODE.SET_SPEED', _nextId(), '', {'SPEED': speed});
      return await _readSpeed(socket);
    } finally {
      _transmitting = false;
    }
  }

  Future<void> submitReport(
    String message,
    String expectedCallsign,
    Future<void> Function() beforeSubmit,
  ) async {
    final socket = _socket;
    if (socket == null) throw StateError('Connect to JS8Call first.');
    if (_transmitting) {
      throw StateError('A report submission is already in progress.');
    }
    _transmitting = true;
    try {
      final callsign = await _queryText(
        socket,
        'STATION.GET_CALLSIGN',
        'STATION.CALLSIGN',
      );
      if (callsign.trim().toUpperCase() != expectedCallsign) {
        throw StateError('The report callsign must match JS8Call ($callsign).');
      }
      final selected = await _queryText(
        socket,
        'RX.GET_CALL_SELECTED',
        'RX.CALL_SELECTED',
      );
      if (selected.trim().isNotEmpty) {
        throw StateError('Deselect $selected in JS8Call before sending.');
      }
      final transmitText = await _queryText(socket, 'TX.GET_TEXT', 'TX.TEXT');
      if (transmitText.trim().isNotEmpty) {
        throw StateError('Clear the transmit text in JS8Call before sending.');
      }
      await beforeSubmit();
      await _write(socket, 'TX.SEND_MESSAGE', _nextId(), message);
    } finally {
      _transmitting = false;
    }
  }

  Future<void> close() async {
    disconnect();
    await _packets.close();
    await _states.close();
  }
}
