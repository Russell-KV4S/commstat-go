import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Android foreground service that keeps the app running in the background.
/// On other platforms the setting is unavailable and does nothing.
class BackgroundMode extends ChangeNotifier {
  BackgroundMode() {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'stopped' && !_closed && enabled) {
        enabled = false;
        notifyListeners();
      }
    });
  }

  static const _channel = MethodChannel('com.commstatgo/background');

  bool enabled = false, unrestricted = false, available = true;
  bool _closed = false;
  String? problem;

  void pulseWakeLock() {
    if (!_closed && enabled && available) {
      unawaited(
        _channel.invokeMethod<void>('pulseWakeLock').catchError((Object _) {}),
      );
    }
  }

  @override
  void dispose() {
    _closed = true;
    _channel.setMethodCallHandler(null);
    super.dispose();
  }

  Future<void> refresh() async {
    try {
      final state = await _channel.invokeMapMethod<String, Object?>('state');
      if (state == null) return;
      final next = state['enabled'] == true;
      final free = state['unrestricted'] == true;
      if (next != enabled || free != unrestricted || !available) {
        enabled = next;
        unrestricted = free;
        available = true;
        notifyListeners();
      }
    } on MissingPluginException {
      if (available) {
        available = false;
        notifyListeners();
      }
    } on PlatformException {
      // Keep the last known state.
    }
  }

  /// Starts the service again when the saved setting is on, such as after the
  /// app is reopened.
  Future<void> restore() async {
    await refresh();
    if (enabled) await set(true);
  }

  Future<void> set(bool value) async {
    try {
      if (value && !enabled) {
        // Android hides the service notification without this permission.
        await const MethodChannel('com.commstatgo/field_alerts')
            .invokeMethod<bool>('requestPermission')
            .catchError((Object _) => false);
      }
      await _channel.invokeMethod<void>('set', value);
      enabled = value;
      problem = null;
    } on PlatformException catch (error) {
      problem = error.message ?? 'Background operation could not be changed.';
    }
    notifyListeners();
  }

  /// Stops the service because the app is closing. The saved setting is left
  /// as it is, so [restore] starts it again on the next launch.
  Future<void> stop() async {
    try {
      await _channel.invokeMethod<void>('stop');
      enabled = false;
      notifyListeners();
    } on PlatformException catch (error) {
      problem = error.message ?? 'Background operation could not be stopped.';
      notifyListeners();
    }
  }

  Future<void> openBatterySettings() async {
    try {
      await _channel.invokeMethod<void>('batterySettings');
    } on PlatformException catch (error) {
      problem = error.message;
      notifyListeners();
    }
  }
}
