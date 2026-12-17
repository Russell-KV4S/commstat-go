import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

const _channel = MethodChannel('com.commstatgo/field_alerts');

/// The kinds of alert, by the Android channel each one is posted to.
const alertTypes = [
  ('priority', 'Priority StatReps', Icons.priority_high),
  ('statreps', 'All StatReps', Icons.assignment_outlined),
  ('bulletins', 'Bulletins', Icons.campaign_outlined),
  ('messages', 'Messages', Icons.mail_outline),
  ('mentions', 'Callsign mentions', Icons.alternate_email),
  ('news', 'News alert words', Icons.newspaper_outlined),
];

/// Each alert type's current sound, or null where the phone has no per-type
/// sounds (iOS, and Android before 8).
Future<Map<String, String>?> alertSounds() async {
  try {
    return await _channel.invokeMapMethod<String, String>('sounds');
  } on MissingPluginException {
    return null;
  } on PlatformException {
    return null;
  }
}

/// Lets the user give each alert type its own sound. Android owns the sound of
/// a notification channel, so choosing one happens on its settings page.
class AlertSoundsScreen extends StatefulWidget {
  const AlertSoundsScreen({super.key});

  @override
  State<AlertSoundsScreen> createState() => _AlertSoundsScreenState();
}

class _AlertSoundsScreenState extends State<AlertSoundsScreen> {
  Map<String, String> _sounds = const {};
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    // Coming back from the settings page shows the newly chosen sound.
    _lifecycle = AppLifecycleListener(onResume: () => unawaited(_load()));
    unawaited(_load());
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final sounds = await alertSounds();
    if (mounted && sounds != null) setState(() => _sounds = sounds);
  }

  Future<void> _choose(String type) async {
    try {
      // Without permission Android shows the type as blocked, with no sound.
      await _channel.invokeMethod<bool>('requestPermission');
      await _channel.invokeMethod<void>('soundSettings', type);
    } on PlatformException catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(error.message ?? 'Sound settings could not be opened.'),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Notification sounds')),
    body: ListView(
      children: [
        const Padding(
          padding: EdgeInsets.all(16),
          child: Text(
            'Tap an alert type, then choose Sound on the Android page that opens. Each type keeps its own sound and vibration.',
          ),
        ),
        for (final (type, name, icon) in alertTypes)
          ListTile(
            leading: Icon(icon),
            title: Text(name),
            subtitle: Text(_sounds[type] ?? ''),
            trailing: const Icon(Icons.open_in_new),
            onTap: () => unawaited(_choose(type)),
          ),
      ],
    ),
  );
}

/// The entry on the notification settings page; hidden where unsupported.
class AlertSoundsTile extends StatefulWidget {
  const AlertSoundsTile({super.key});

  @override
  State<AlertSoundsTile> createState() => _AlertSoundsTileState();
}

class _AlertSoundsTileState extends State<AlertSoundsTile> {
  late final Future<Map<String, String>?> _supported = alertSounds();

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _supported,
    builder: (context, snapshot) => snapshot.data == null
        ? const SizedBox.shrink()
        : ListTile(
            leading: const Icon(Icons.music_note_outlined),
            title: const Text('Notification sounds'),
            subtitle: const Text('A different sound for each type of alert.'),
            onTap: () => Navigator.push<void>(
              context,
              MaterialPageRoute(builder: (_) => const AlertSoundsScreen()),
            ),
          ),
  );
}
