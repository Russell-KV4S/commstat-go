import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A short, on-device record of when the app checked for traffic and when the
/// phone paused it, to track down late alerts. It holds no message content.
class SyncLog {
  SyncLog({DateTime Function()? now}) : _now = now ?? DateTime.now;

  static final instance = SyncLog();

  static const _key = 'sync_log', _max = 300;
  static const beat = Duration(minutes: 1);

  /// A heartbeat this late means Android stopped running the app for a while.
  static const pauseAfter = Duration(seconds: 150);

  final DateTime Function() _now;
  Future<void> _queue = Future.value();
  DateTime? _lastBeat;

  Future<void> add(String event) {
    final line = '${_now().toUtc().toIso8601String()}|$event';
    return _queue = _queue.then((_) async {
      try {
        final prefs = await SharedPreferences.getInstance();
        final lines = [...?prefs.getStringList(_key), line];
        await prefs.setStringList(
          _key,
          lines.length > _max ? lines.sublist(lines.length - _max) : lines,
        );
      } catch (_) {
        // The log is only a diagnostic; losing a line is harmless.
      }
    });
  }

  /// Call about once a [beat]. Records a pause when the last call is too old.
  void tick() {
    final now = _now();
    final last = _lastBeat;
    _lastBeat = now;
    if (last != null && now.difference(last) > pauseAfter) {
      unawaited(add('PAUSED for ${now.difference(last).inMinutes} min'));
    }
  }

  /// Forgets the last beat, so time spent deliberately stopped is not a pause.
  void rest() => _lastBeat = null;

  /// Newest first.
  Future<List<({DateTime time, String event})>> read() async {
    await _queue;
    final prefs = await SharedPreferences.getInstance();
    return [
      for (final line in (prefs.getStringList(_key) ?? const []).reversed)
        if (line.indexOf('|') case final at when at > 0)
          if (DateTime.tryParse(line.substring(0, at)) case final time?)
            (time: time.toLocal(), event: line.substring(at + 1)),
    ];
  }

  Future<void> clear() => _queue = _queue.then((_) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_key);
  });
}

/// Why a check failed, short and without the address or callsign.
String describeSyncError(Object error) => switch (error) {
  TimeoutException() => 'timed out',
  HandshakeException() => 'secure connection failed',
  SocketException(:final message, :final osError) => [
    message,
    ?osError?.message,
  ].where((part) => part.isNotEmpty).join(': '),
  HttpException(:final message) => message,
  FormatException(:final message) => message,
  _ => '${error.runtimeType}',
};

/// Records why Android ended the app on recent runs (Android 11 and later).
/// Each exit is written once.
Future<void> logRecentExits() async {
  try {
    final exits = await const MethodChannel(
      'com.commstatgo/background',
    ).invokeListMethod<Map<Object?, Object?>>('recentExits');
    if (exits == null) return;
    final prefs = await SharedPreferences.getInstance();
    var newest = prefs.getInt('sync_log_last_exit') ?? 0;
    // Android lists the newest first.
    for (final exit in exits.reversed) {
      final at = exit['time'], reason = exit['reason'];
      if (at is! int || reason is! String || at <= newest) continue;
      newest = at;
      final time = DateTime.fromMillisecondsSinceEpoch(at);
      final detail = exit['detail'];
      await SyncLog.instance.add(
        'Was closed ${formatSyncLine(time, reason)}'
        '${detail is String && detail.isNotEmpty ? ' ($detail)' : ''}',
      );
    }
    await prefs.setInt('sync_log_last_exit', newest);
  } on MissingPluginException {
    // Not Android.
  } on PlatformException {
    // Only a diagnostic.
  }
}

String formatSyncLine(DateTime time, String event) {
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(time.month)}-${two(time.day)} '
      '${two(time.hour)}:${two(time.minute)}:${two(time.second)}  $event';
}

class SyncLogScreen extends StatefulWidget {
  const SyncLogScreen({super.key});

  @override
  State<SyncLogScreen> createState() => _SyncLogScreenState();
}

class _SyncLogScreenState extends State<SyncLogScreen> {
  List<String>? _lines;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final entries = await SyncLog.instance.read();
    if (!mounted) return;
    setState(() {
      _lines = [for (final e in entries) formatSyncLine(e.time, e.event)];
    });
  }

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: _lines!.join('\n')));
    if (mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Sync log copied')));
    }
  }

  Future<void> _clear() async {
    await SyncLog.instance.clear();
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final lines = _lines;
    final any = lines != null && lines.isNotEmpty;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Sync log'),
        actions: [
          IconButton(
            tooltip: 'Copy',
            icon: const Icon(Icons.copy),
            onPressed: any ? _copy : null,
          ),
          IconButton(
            tooltip: 'Clear',
            icon: const Icon(Icons.delete_outline),
            onPressed: any ? _clear : null,
          ),
        ],
      ),
      body: lines == null
          ? const Center(child: CircularProgressIndicator())
          : lines.isEmpty
          ? const Center(child: Text('Nothing recorded yet.'))
          : ListView.builder(
              padding: const EdgeInsets.all(12),
              itemCount: lines.length,
              itemBuilder: (context, i) => Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Text(lines[i]),
              ),
            ),
    );
  }
}
