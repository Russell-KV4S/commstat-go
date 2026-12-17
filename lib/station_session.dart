import 'dart:async';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter/foundation.dart';

import 'backbone.dart';
import 'directed_log.dart';
import 'field_alerts.dart';
import 'field_log.dart';
import 'js8_client.dart';
import 'operator_options.dart';
import 'sync_log.dart';
import 'traffic.dart';

class StationSession extends ChangeNotifier {
  StationSession() {
    _packets = client.packets.listen((packet) {
      final entry = TrafficEntry.fromPacket(packet, DateTime.now());
      if (entry != null) unawaited(_receive(entry));
    });
    _states = client.states.listen((state) {
      final generation = ++_rigGeneration;
      if (state == LinkState.online) {
        unawaited(_identifyRig(generation));
      } else {
        rigCallsign = '';
      }
      if (!_closed) notifyListeners();
    });
  }

  final log = FieldLog();
  final client = Js8Client();
  final _alerts = FieldAlerts();
  final _backbone = BackboneClient();
  VoidCallback? onBackgroundWork;
  late final StreamSubscription<Map<String, dynamic>> _packets;
  late final StreamSubscription<LinkState> _states;
  final _changes = StreamController<void>.broadcast();
  Stream<void> get changes => _changes.stream;
  RigAddress? address;
  OperatorOptions operator = const OperatorOptions();
  String rigCallsign = '';
  String get effectiveCallsign =>
      operator.callsign.isEmpty ? rigCallsign : operator.callsign;
  String? storageError, backboneStatus, backboneQuiet;
  DateTime? lastBackboneSync;
  bool initialized = false, syncingBackbone = false;
  bool _closed = false, _visible = true, _backgroundEnabled = false;
  int _rigGeneration = 0, _settingsGeneration = 0;
  Timer? _poll, _retry;
  int _failures = 0;

  Future<void> initialize() async {
    try {
      operator = await log.operatorOptions();
      final saved = await log.loadAddress();
      if (_closed) return;
      address = saved?.$1;
      if (saved?.$2 == true) client.connect(address!);
      storageError = null;
      _scheduleBackbone();
    } catch (_) {
      storageError = 'Could not open the field log.';
    } finally {
      initialized = true;
      if (!_closed) notifyListeners();
    }
  }

  Future<void> _identifyRig(int generation) async {
    try {
      final call = await client.stationCallsign();
      if (_closed ||
          generation != _rigGeneration ||
          !isOperatorCallsign(call)) {
        return;
      }
      rigCallsign = call;
      notifyListeners();
      if (operator.callsign.isEmpty && operator.backbone) {
        unawaited(syncBackbone());
      }
    } catch (_) {
      // A configured operator callsign remains usable on older JS8Call APIs.
    }
  }

  void setLifecycle({required bool visible, required bool backgroundEnabled}) {
    final changed =
        _visible != visible || _backgroundEnabled != backgroundEnabled;
    if (!changed) return;
    final returningToForeground = !_visible && visible;
    _visible = visible;
    _backgroundEnabled = backgroundEnabled;
    client.setPaused(!visible && !backgroundEnabled);
    final stale =
        lastBackboneSync == null ||
        DateTime.now().difference(lastBackboneSync!) >=
            const Duration(minutes: 3);
    _scheduleBackbone(immediate: returningToForeground && stale);
  }

  Future<void> _receive(TrafficEntry entry) async {
    if (!_visible) onBackgroundWork?.call();
    try {
      final id = await log.receive(entry);
      _changed();
      if (id != null) unawaited(_notify(id, entry));
    } catch (_) {
      storageError = 'Could not save received traffic to the field log.';
      if (!_closed) notifyListeners();
    }
  }

  Future<void> _notify(int id, TrafficEntry entry) async {
    if (!operator.notifications || _closed) return;
    try {
      await _alerts.show(
        id,
        entry,
        effectiveCallsign,
        allReports: operator.allReports,
      );
    } catch (error) {
      debugPrint('CommStat Go local notification failed: ${error.runtimeType}');
    }
  }

  Future<void> saveOperator(
    OperatorOptions next, {
    required bool requestAlerts,
  }) async {
    if (requestAlerts && !await _alerts.requestPermission()) {
      throw StateError(
        'Notification permission is disabled. Turn it on in the device settings.',
      );
    }
    await log.saveOperator(next);
    if (_closed) return;
    final shouldReschedule =
        next.backbone != operator.backbone ||
        next.callsign != operator.callsign ||
        (next.notifications != operator.notifications && !_visible);
    if (next.backbone != operator.backbone ||
        next.callsign != operator.callsign) {
      _settingsGeneration++;
      syncingBackbone = false;
      backboneStatus = null;
      backboneQuiet = null;
      lastBackboneSync = null;
    }
    operator = next;
    notifyListeners();
    if (shouldReschedule) _scheduleBackbone();
  }

  void _scheduleBackbone({bool immediate = true}) {
    _poll?.cancel();
    _retry?.cancel();
    if (!operator.backbone || _closed) return;
    if (!_visible && !(_backgroundEnabled && operator.notifications)) return;
    _poll = Timer.periodic(
      const Duration(minutes: 3),
      (_) => unawaited(syncBackbone()),
    );
    if (immediate) unawaited(syncBackbone());
  }

  Future<void> syncBackbone() async {
    if (_closed || !operator.backbone || syncingBackbone) return;
    if (!_visible) onBackgroundWork?.call();
    final callsign = effectiveCallsign;
    if (!isOperatorCallsign(callsign)) {
      backboneStatus = 'Connect to JS8Call or enter your callsign to sync.';
      notifyListeners();
      return;
    }
    final generation = _settingsGeneration;
    syncingBackbone = true;
    backboneStatus = null;
    notifyListeners();
    try {
      final cursor = await log.backboneCursor(callsign);
      final batch = await _backbone.fetch(callsign, cursor);
      if (_closed ||
          generation != _settingsGeneration ||
          effectiveCallsign != callsign) {
        return;
      }
      final added = await log.storeBackbone(callsign, batch);
      if (_closed || generation != _settingsGeneration) return;
      lastBackboneSync = DateTime.now();
      await _checkQuiet(hasNew: batch.records.isNotEmpty);
      _failures = 0;
      _retry?.cancel();
      unawaited(
        SyncLog.instance.add(
          'Internet check: ${added.length} new'
          '${_visible ? '' : ' (in background)'}',
        ),
      );
      // A record that only lengthened or removed an item adds nothing.
      if (batch.records.isNotEmpty) {
        _changed();
      }
      // Show only the latest matching alert during a catch-up batch.
      for (final (id, entry) in added.reversed) {
        if (await _showFreshAlert(id, entry)) break;
      }
    } catch (error) {
      if (!_closed && generation == _settingsGeneration) {
        backboneStatus = error is FormatException ? error.message : 'Could not reach the CommStat backbone. Will retry while the app is running.';
        unawaited(
          SyncLog.instance.add(
            'Internet check FAILED: ${describeSyncError(error)}',
          ),
        );
        // Try again soon instead of waiting for the next three-minute check.
        if (++_failures <= 2 && (_poll?.isActive ?? false)) {
          _retry?.cancel();
          _retry = Timer(
            const Duration(seconds: 30),
            () => unawaited(syncBackbone()),
          );
        }
      }
    } finally {
      if (!_closed && generation == _settingsGeneration) {
        syncingBackbone = false;
        notifyListeners();
      }
    }
  }

  /// Remembers when the backbone last sent anything, across restarts.
  Future<void> _checkQuiet({required bool hasNew}) async {
    const key = 'backbone_last_new';
    try {
      final prefs = await SharedPreferences.getInstance();
      final now = DateTime.now();
      final stored = prefs.getInt(key);
      if (hasNew || stored == null) {
        await prefs.setInt(key, now.millisecondsSinceEpoch);
        backboneQuiet = null;
        return;
      }
      final warning = backboneQuietWarning(
        DateTime.fromMillisecondsSinceEpoch(stored),
        now,
      );
      if (warning != null && backboneQuiet == null) {
        unawaited(SyncLog.instance.add(warning));
      }
      backboneQuiet = warning;
    } catch (_) {
      // Only a hint; the check itself succeeded.
    }
  }

  Future<bool> _showFreshAlert(int id, TrafficEntry entry) async {
    if (!operator.notifications || _closed) return false;
    try {
      final shown = await _alerts.show(
        id,
        entry,
        effectiveCallsign,
        allReports: operator.allReports,
      );
      if (shown) unawaited(SyncLog.instance.add('Alert sent'));
      return shown;
    } catch (error) {
      debugPrint(
        'CommStat Go traffic notification failed: ${error.runtimeType}',
      );
      return false;
    }
  }

  Future<int> publishToBackbone(TrafficEntry entry, {bool direct = false}) {
    if (!operator.backbone ||
        effectiveCallsign != entry.sender ||
        !isOperatorCallsign(entry.sender)) {
      throw StateError(
        'Enable the backbone and match the configured operator callsign.',
      );
    }
    return _backbone.publish(entry, direct: direct);
  }

  Future<({int added, int duplicates, int skipped})> importDirected(
    Stream<List<int>> bytes, {
    bool alert = false,
  }) async {
    var added = 0, duplicates = 0, skipped = 0;
    var unnotified = 0;
    final batch = <DirectedLogLine>[];

    Future<void> commit() async {
      if (batch.isEmpty) return;
      if (!_visible) onBackgroundWork?.call();
      final inserted = await log.importDirected(batch);
      added += inserted.length;
      duplicates += batch.length - inserted.length;
      batch.clear();
      if (inserted.isNotEmpty) {
        unnotified += inserted.length;
        if (unnotified >= 1000) {
          unnotified = 0;
          _changed();
        }
      }
      if (alert) {
        for (final (id, entry) in inserted.reversed) {
          if (await _showFreshAlert(id, entry)) break;
        }
      }
    }

    await for (final raw in directedLines(bytes)) {
      if (raw.trim().isEmpty) continue;
      final row = raw.length > 16384 ? null : DirectedLogLine.parse(raw);
      if (row == null) {
        skipped++;
        continue;
      }
      batch.add(row);
      if (batch.length == 250) await commit();
    }
    await commit();
    if (unnotified > 0) _changed();
    return (added: added, duplicates: duplicates, skipped: skipped);
  }

  Future<void> setConnection(RigAddress next) async {
    await log.saveAddress(next, reconnect: true);
    if (_closed) return;
    address = next;
    client.connect(next);
  }

  Future<void> disconnect() async {
    client.disconnect();
    final rig = address;
    if (rig != null) await log.saveAddress(rig, reconnect: false);
  }

  void _changed() {
    if (_closed) return;
    _changes.add(null);
    if (storageError != null) {
      storageError = null;
      notifyListeners();
    }
  }

  Future<int> add(TrafficEntry entry) async {
    final id = await log.add(entry);
    _changed();
    return id;
  }

  Future<void> markSubmitted(int id) async {
    await log.markSubmitted(id);
    _changed();
  }

  Future<void> replaceText(int id, String body, String raw) async {
    await log.replaceText(id, body, raw);
    _changed();
  }

  Future<void> markPublished(
    int id,
    int serverId, {
    BackboneStream? stream,
  }) async {
    await log.markPublished(id, serverId, stream: stream);
    _changed();
  }

  Future<void> remove(int id) async {
    await log.deleteRow(id);
    _changed();
  }

  @override
  void dispose() {
    _retry?.cancel();
    _closed = true;
    _poll?.cancel();
    _backbone.close();
    unawaited(_packets.cancel());
    unawaited(_states.cancel());
    unawaited(_changes.close());
    unawaited(client.close());
    unawaited(log.close());
    super.dispose();
  }
}
