import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import 'news_feed.dart';

class PrivacyScreen extends StatelessWidget {
  const PrivacyScreen({super.key});

  static final _policyUrl = httpsAddress(
    const String.fromEnvironment('COMMSTAT_PRIVACY_POLICY_URL'),
  );

  static const _sections = {
    'On your device':
        'Traffic, linked log settings, station details, headlines, and reports '
        'are stored in app storage. Station map positions come from Maidenhead '
        'grids in traffic and reports. You can remove the local history through '
        'your device settings. Device backups may retain a copy, depending on '
        'your settings.',
    'JS8Call':
        'CommStat Go connects to the station you configure. When you choose to '
        'send a report or message, it passes it to your JS8Call station for radio '
        'transmission. Other stations may receive and keep it.',
    'Optional internet features':
        'If you enable the CommStat backbone, sync requests send your callsign '
        'and feed position to commstat.app. Publishing sends the report or message and '
        'callsign you confirm. A configured headline feed receives requests '
        'from your device, and article links open in your browser. While the '
        'street map is on (the default), your device requests map tiles for the area you view from '
        'the tile server you choose, and keeps them for offline use. These '
        'services handle their own records.',
    'Reports and blocking':
        'Report on an item opens your email app with a message to the '
        "CommStat Go developer that includes the item's callsigns, time, and "
        'text. Nothing is sent unless you send that email. Blocking a station '
        'hides what it sends on this device only. The block list stays on '
        'your device and the station is not told.',
    'Notifications':
        'Alerts are created on your device for eligible traffic. If you turn on background '
        'operation, a persistent notification keeps the app connected to JS8Call. '
        'Your device '
        'notification settings control what appears on the lock screen.',
  };

  Future<void> _openPolicy(BuildContext context, Uri url) async {
    try {
      if (await launchUrl(url, mode: LaunchMode.externalApplication)) return;
    } catch (_) {
      // Fall back to a message when the device cannot open the browser.
    }
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not open the privacy policy.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Privacy and data')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
        children: [
          if (_policyUrl case final url?)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Privacy policy'),
              trailing: const Icon(Icons.open_in_new),
              onTap: () => _openPolicy(context, url),
            ),
          for (final section in _sections.entries)
            Padding(
              padding: const EdgeInsets.only(bottom: 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(section.key, style: theme.textTheme.titleMedium),
                  const SizedBox(height: 6),
                  Text(section.value),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
