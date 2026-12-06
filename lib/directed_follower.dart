import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'directed_source.dart';
import 'smb_log.dart';
import 'station_session.dart';

class DirectedFollower extends ChangeNotifier {
  DirectedFollower(this.session);

  static const _native = MethodChannel('com.commstatgo/directed_log');
  static const _chunkSize = 256 * 1024;
  static const _anchorSize = 64;

  final StationSession session;
  DirectedSource? source;
  DateTime? lastCheck;
  String? problem;
  bool busy = false, ready = false;
  bool _active = true, _reading = false, _closed = false;
  int _revision = 0;
  Timer? _timer;
  SmbLogReader? _smb;
  final _credentials = SmbCredentials();

  Future<void> initialize() async {
    try {
      source = await session.log.directedSource();
    } catch (_) {
      problem = 'Could not open the log following settings.';
    }
    if (_closed) return;
    ready = true;
    notifyListeners();
    _start();
  }

  void setActive(bool value) {
    if (_active == value) return;
    _active = value;
    _start();
  }

  void _start() {
    _timer?.cancel();
    if (!_active || _closed || source == null || busy) return;
    _timer = Timer.periodic(
      const Duration(seconds: 5),
      (_) => unawaited(check()),
    );
    unawaited(check());
  }

  Future<void> choose() async {
    if (busy || _closed) return;
    busy = true;
    notifyListeners();
    try {
      final chosen = await _native.invokeMapMethod<String, String>('choose');
      if (_closed || chosen == null) return;
      final previous = source;
      final token = chosen['token']!;
      final next = previous?.token == token
          ? previous!
          : DirectedSource.selected(token, chosen['name']!);
      if (!identical(previous, next)) {
        _revision++;
        await session.log.setDirectedSource(next);
        source = next;
        lastCheck = null;
        _release(previous);
      }
      problem = null;
    } catch (_) {
      if (!_closed) {
        problem = 'Could not link the file. Choose an accessible DIRECTED.TXT from Files.';
      }
    } finally {
      if (!_closed) {
        busy = false;
        notifyListeners();
        _start();
      }
    }
  }

  /// Follows a DIRECTED.TXT on a network share. The first read proves the
  /// address, login, and path before anything is saved.
  Future<bool> linkShare(SmbLocation location) async {
    if (busy || _closed) return false;
    busy = true;
    problem = null;
    notifyListeners();
    final reader = SmbLogReader(location);
    try {
      await reader.read(0, 1);
      if (_closed) return false;
      final previous = source;
      final next = previous?.token == location.token
          ? previous!
          : DirectedSource.selected(location.token, location.fileName);
      await _credentials.save(location);
      if (!identical(previous, next)) {
        _revision++;
        await session.log.setDirectedSource(next);
        source = next;
        lastCheck = null;
        _release(previous, keepShareLogin: true);
      }
      await _smb?.close();
      _smb = reader;
      return true;
    } on SmbLogException catch (error) {
      await reader.close();
      problem = error.message;
      return false;
    } catch (_) {
      await reader.close();
      problem = 'Could not link the network share.';
      return false;
    } finally {
      if (!_closed) {
        busy = false;
        notifyListeners();
        _start();
      }
    }
  }

  Future<void> stop() async {
    final previous = source;
    if (previous == null || busy || _closed) return;
    busy = true;
    _revision++;
    notifyListeners();
    try {
      await session.log.setDirectedSource(null);
      if (_closed) return;
      source = null;
      lastCheck = null;
      problem = null;
      _release(previous);
    } catch (_) {
      if (!_closed) problem = 'Could not remove the linked file.';
    } finally {
      if (!_closed) {
        busy = false;
        notifyListeners();
        _start();
      }
    }
  }

  void _release(DirectedSource? previous, {bool keepShareLogin = false}) {
    if (previous != null &&
        previous.token.startsWith(SmbLocation.tokenPrefix)) {
      if (!keepShareLogin) {
        unawaited(_credentials.clear().catchError((Object _) {}));
        unawaited(_smb?.close());
        _smb = null;
      }
      return;
    }
    if (previous != null) {
      unawaited(
        _native
            .invokeMethod<void>('release', previous.token)
            .catchError((Object _) {}),
      );
    }
  }

  bool _current(int revision) =>
      !_closed && _active && !busy && _revision == revision;

  Future<void> check() async {
    var current = source;
    if (current == null || _reading || !_current(_revision)) return;
    final revision = _revision;
    _reading = true;
    // The first read and file rotations backfill quietly.
    var alert = current.caughtUp;
    try {
      for (var i = 0; i < 8 && _current(revision); i++) {
        final start = current!.offset - current.anchor.length;
        var bytes = await _read(current.token, start);
        if (!_current(revision)) return;
        if (bytes.length < current.anchor.length ||
            !listEquals(
              current.anchor,
              Uint8List.sublistView(bytes, 0, current.anchor.length),
            )) {
          // The file was truncated or replaced. Reread from the beginning.
          alert = false;
          current = DirectedSource.selected(current.token, current.name);
          bytes = await _read(current.token, 0);
          if (!_current(revision)) return;
          await session.log.advanceDirectedSource(current);
          if (!_current(revision)) return;
          source = current;
        }

        final end = bytes.lastIndexOf(10);
        final alreadyRead = current.anchor.length;
        if (end < alreadyRead) {
          if (bytes.length == _chunkSize) {
            throw const FormatException(
              'The log contains a line too long to follow.',
            );
          }
          if (!current.caughtUp) {
            final caughtUp = current.atEnd();
            await session.log.advanceDirectedSource(caughtUp);
            if (!_current(revision)) return;
            source = caughtUp;
          }
          break;
        }

        await session.importDirected(
          Stream.value(Uint8List.sublistView(bytes, alreadyRead, end + 1)),
          alert: alert,
        );
        if (!_current(revision)) return;
        final anchorStart = end + 1 >= _anchorSize ? end + 1 - _anchorSize : 0;
        final next = DirectedSource(
          current.token,
          current.name,
          current.offset + end + 1 - alreadyRead,
          Uint8List.fromList(
            Uint8List.sublistView(bytes, anchorStart, end + 1),
          ),
          current.caughtUp || bytes.length < _chunkSize,
        );
        await session.log.advanceDirectedSource(next);
        if (!_current(revision)) return;
        current = next;
        source = next;
        if (bytes.length < _chunkSize) break;
      }
      if (_current(revision)) {
        lastCheck = DateTime.now();
        problem = null;
        notifyListeners();
      }
    } catch (error) {
      if (_current(revision)) {
        final message = error is FormatException
            ? error.message
            : error is SmbLogException
            ? error.message
            : 'The linked log is unavailable. The app will retry automatically.';
        if (problem != message) {
          problem = message;
          notifyListeners();
        }
      }
    } finally {
      _reading = false;
    }
  }

  Future<Uint8List> _read(String token, int offset) async {
    if (token.startsWith(SmbLocation.tokenPrefix)) {
      var reader = _smb;
      if (reader == null) {
        final location = await _credentials.load(token);
        if (location == null) {
          throw const FormatException(
            'The network share login is missing. Link the share again.',
          );
        }
        reader = _smb = SmbLogReader(location);
      }
      return reader
          .read(offset, _chunkSize)
          .timeout(const Duration(seconds: 20));
    }
    final data = await _native
        .invokeMethod<Uint8List>('read', {
          'token': token,
          'offset': offset,
          'limit': _chunkSize,
        })
        .timeout(const Duration(seconds: 12));
    if (data == null) throw StateError('The log reader returned no data.');
    return data;
  }

  @override
  void dispose() {
    _closed = true;
    _timer?.cancel();
    unawaited(_smb?.close());
    super.dispose();
  }
}
