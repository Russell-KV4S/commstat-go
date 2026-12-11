import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Whether the DIRECTED.TXT screen is in the menu. Tapping the logo on About
/// [taps] times turns it on, and it stays on.
class DirectedUnlock {
  static const taps = 10;
  static const _key = 'directed_unlocked';
  static final unlocked = ValueNotifier(false);

  static Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool(_key) ?? false) unlocked.value = true;
  }

  static Future<void> unlock() async {
    unlocked.value = true;
    await (await SharedPreferences.getInstance()).setBool(_key, true);
  }
}
