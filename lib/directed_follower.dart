import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'directed_source.dart';
import 'js8_client.dart';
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
  VoidCallback? onBackgroundWork;
  bool busy = false, ready = false;
  bool get hasLink => source != null;
  bool _active = true, _inBackground = false, _reading = false, _closed = false;
  int _revision = 0, _idlePolls = 0, _errorStreak = 0;
  int? _lastKnownModified;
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

  void setActive(bool value) => setMode(active: value, inBackground: false);

  void setMode({required bool active, required bool inBackground}) {
    final changed = _active != active || _inBackground != inBackground;
    if (!changed) return;
    final returningToForeground = _inBackground && !inBackground && active;
    _active = active;
    _inBackground = inBackground;
    if (returningToForeground) {
      _idlePolls = 0;
      _errorStreak = 0;
    }
    _start();
  }

  void _start() {
    _timer?.cancel();
    if (!_active || _closed || source == null || busy) return;
    unawaited(check());
  }

  Duration _nextInterval() {
    if (_errorStreak > 0) {
      final seconds = (10 * (1 << _errorStreak.clamp(0, 5))).clamp(10, 300);
      return Duration(seconds: seconds);
    }
    if (_inBackground) {
      if (session.client.state == LinkState.online) {
        return const Duration(seconds: 60);
      }
      return _idlePolls >= 4
          ? const Duration(seconds: 30)
          : const Duration(seconds: 15);
    }
    if (_idlePolls >= 24) return const Duration(seconds: 30);
    if (_idlePolls >= 12) return const Duration(seconds: 15);
    if (_idlePolls >= 6) return const Duration(seconds: 10);
    return const Duration(seconds: 5);
  }

  void _scheduleNext() {
    _timer?.cancel();
    if (!_active || _closed || source == null || busy) return;
    _timer = Timer(_nextInterval(), () => unawaited(check()));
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
        _lastKnownModified = null;
        _idlePolls = 0;
        _errorStreak = 0;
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
      if (_closed) {
        await reader.close();
        return false;
      }
      final previous = source;
      final next = previous?.token == location.token
          ? previous!
          : DirectedSource.selected(location.token, location.fileName);
      await _credentials.save(location);
      if (!identical(previous, next)) {
        _revision++;
        _lastKnownModified = null;
        _idlePolls = 0;
        _errorStreak = 0;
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
      _lastKnownModified = null;
      _idlePolls = 0;
      _errorStreak = 0;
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
    var sawNewBytes = false;
    var hadProblem = problem != null;
    try {
      if (current.caughtUp && current.offset > 0) {
        final meta = await _stat(current.token);
        if (!_current(revision)) return;
        if (meta != null &&
            meta.size == current.offset &&
            meta.modified != null &&
            meta.modified != 0 &&
            meta.modified == _lastKnownModified) {
          _idlePolls++;
          _errorStreak = 0;
          final now = DateTime.now();
          final minuteChanged =
              lastCheck == null ||
              lastCheck!.hour != now.hour ||
              lastCheck!.minute != now.minute;
          lastCheck = now;
          problem = null;
          if (hadProblem || minuteChanged) notifyListeners();
          return;
        }
        if (meta != null) {
          _lastKnownModified = meta.modified;
        }
      }

      if (_inBackground) onBackgroundWork?.call();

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
          _lastKnownModified = null;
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

        sawNewBytes = true;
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
        _errorStreak = 0;
        if (sawNewBytes) {
          _idlePolls = 0;
          final meta = await _stat(current!.token);
          if (!_current(revision)) return;
          if (meta != null) {
            _lastKnownModified = meta.modified;
          }
        } else {
          _idlePolls++;
        }
        final now = DateTime.now();
        final minuteChanged =
            lastCheck == null ||
            lastCheck!.hour != now.hour ||
            lastCheck!.minute != now.minute;
        lastCheck = now;
        problem = null;
        if (sawNewBytes || hadProblem || minuteChanged) notifyListeners();
      }
    } catch (error) {
      if (_current(revision)) {
        _errorStreak++;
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
      if (_current(revision)) _scheduleNext();
    }
  }

  Future<({int size, int? modified})?> _stat(String token) async {
    if (token.startsWith(SmbLocation.tokenPrefix)) {
      final reader = await _smbReader(token);
      return reader.stat();
    }
    try {
      final data = await _native
          .invokeMapMethod<String, Object?>('stat', {'token': token})
          .timeout(const Duration(seconds: 5));
      if (data == null) return null;
      final size = (data['size'] as num?)?.toInt();
      if (size == null) return null;
      final modified = (data['modified'] as num?)?.toInt();
      return (size: size, modified: modified);
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    } on TimeoutException {
      return null;
    }
  }

  Future<SmbLogReader> _smbReader(String token) async {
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
    return reader;
  }

  Future<Uint8List> _read(String token, int offset) async {
    if (token.startsWith(SmbLocation.tokenPrefix)) {
      final reader = await _smbReader(token);
      return reader.read(offset, _chunkSize);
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
