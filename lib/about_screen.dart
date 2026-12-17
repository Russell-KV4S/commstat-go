import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import 'advanced_options.dart';
import 'support_card.dart';

/// What the app is, who made it, and which version is running.
class AboutScreen extends StatefulWidget {
  const AboutScreen({super.key, this.version});

  /// Replaces the installed version in tests.
  final Future<String>? version;

  static Future<String> installedVersion() async {
    final info = await PackageInfo.fromPlatform();
    return 'Version ${info.version} (build ${info.buildNumber})';
  }

  @override
  State<AboutScreen> createState() => _AboutScreenState();
}

class _AboutScreenState extends State<AboutScreen> {
  late Future<String> _version =
      widget.version ?? AboutScreen.installedVersion();
  var _logoTaps = 0;

  Future<void> _tapLogo() async {
    if (DirectedUnlock.unlocked.value ||
        ++_logoTaps < DirectedUnlock.taps) {
      return;
    }
    final messenger = ScaffoldMessenger.of(context);
    await DirectedUnlock.unlock();
    messenger.showSnackBar(
      const SnackBar(content: Text('DIRECTED.TXT unlocked')),
    );
  }

  @override
  void didUpdateWidget(AboutScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.version != oldWidget.version) {
      _version = widget.version ?? AboutScreen.installedVersion();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final heading = theme.textTheme.titleMedium?.copyWith(
      color: theme.colorScheme.primary,
    );
    Widget section(String title, String body) => Padding(
      padding: const EdgeInsets.only(top: 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: heading),
          const SizedBox(height: 6),
          Text(body, style: theme.textTheme.bodyLarge?.copyWith(height: 1.4)),
        ],
      ),
    );
    return Scaffold(
      appBar: AppBar(title: const Text('About')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
        children: [
          Center(
            child: GestureDetector(
              key: const Key('about-logo'),
              onTap: _tapLogo,
              child: Icon(
                Icons.cell_tower,
                size: 56,
                color: theme.colorScheme.primary,
              ),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'CommStat Go',
            textAlign: TextAlign.center,
            style: theme.textTheme.headlineMedium,
          ),
          FutureBuilder<String>(
            future: _version,
            builder: (context, snapshot) => Text(
              snapshot.data ?? 'Version …',
              key: const Key('about-version'),
              textAlign: TextAlign.center,
              style: theme.textTheme.titleSmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'Your field desk, in your pocket.',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyLarge?.copyWith(
              fontStyle: FontStyle.italic,
            ),
          ),
          section(
            'What it does',
            'JS8Call does the heavy lifting: it hears whispers from the other '
                'side of the planet at signal levels your ears would call '
                'silence. CommStat Go is the clipboard that keeps up. It '
                'listens to JS8Call, sorts the chatter into traffic, condition '
                'reports and messages, puts stations on a map, and lets you '
                'answer without leaving the couch, the truck or the tent.',
          ),
          section(
            'Why it exists',
            'When the grid goes sideways, the people who can still say '
                '"all clear" or "send water" in a standard form are the ones '
                'who get help to the right place fastest. StatReps, Brevity '
                'codes and groups are the shared language. The app just makes '
                'sure you do not need a desk, a laptop or a good memory to '
                'speak it.',
          ),
          section(
            'Radio first, Internet second',
            'Every item wears a badge saying how it arrived: Radio, Internet '
                'or both. The radio path never needs the Internet. The '
                'Internet path is a bonus for when it happens to be there, '
                'and the app never pretends the two are the same thing.',
          ),
          section(
            'Your data stays with you',
            'Your log lives on this phone. Nothing leaves it except what you '
                'choose to send, and Privacy and data in the menu spells out '
                'exactly what that is. No ads, no tracking, no account.',
          ),
          section(
            'Standing on shoulders',
            'JS8Call is the work of Jordan Sherer, KN4CRD, and the JS8 '
                'community. CommStat Go is an independent companion to it and '
                'to the CommStat desktop program, not a replacement for '
                'either. Map data comes from OpenStreetMap contributors.',
          ),
          section(
            'The fine print',
            'This is volunteer software for amateur radio. It is built with '
                'care, but it is not a certified emergency system. Keep a '
                'paper log and a spare battery, and always follow your '
                'license and your net control.',
          ),
          const SizedBox(height: 22),
          OutlinedButton.icon(
            onPressed: () async {
              final messenger = ScaffoldMessenger.of(context);
              var opened = false;
              try {
                opened = await launchUrl(
                  Uri.parse('https://commstat.app/help.php'),
                  mode: LaunchMode.externalApplication,
                );
              } catch (_) {
                // No browser to open it with.
              }
              if (!opened) {
                messenger.showSnackBar(
                  const SnackBar(content: Text('Could not open the manual.')),
                );
              }
            },
            icon: const Icon(Icons.menu_book_outlined),
            label: const Text('CommStat desktop user manual'),
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: () => showLicensePage(
              context: context,
              applicationName: 'CommStat Go',
            ),
            icon: const Icon(Icons.description_outlined),
            label: const Text('Open source licenses'),
          ),
          const SizedBox(height: 12),
          const SupportCard(),
          const SizedBox(height: 24),
          Text(
            '73 de KV4S',
            textAlign: TextAlign.center,
            style: theme.textTheme.titleMedium,
          ),
        ],
      ),
    );
  }
}
