import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

const supportPage = 'https://buymeacoffee.com/RussellThomas';

/// An optional tip jar at the top of the settings screen.
class SupportCard extends StatefulWidget {
  const SupportCard({super.key, this.open});

  /// Replaces the browser launch in tests.
  final Future<bool> Function(Uri url)? open;

  @override
  State<SupportCard> createState() => _SupportCardState();
}

class _SupportCardState extends State<SupportCard> {
  String? _problem;

  Future<void> _open() async {
    var opened = false;
    try {
      final url = Uri.parse(supportPage);
      opened =
          await (widget.open?.call(url) ??
              launchUrl(url, mode: LaunchMode.externalApplication));
    } catch (_) {
      opened = false;
    }
    if (mounted) {
      setState(() => _problem = opened ? null : 'Could not open your browser.');
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const Text(
        "CommStat Go is a free, open source ham radio project that I build in my spare time. If you're enjoying it, a coffee helps keep it going. It's completely optional, and every feature is yours either way. 73!",
      ),
      const SizedBox(height: 12),
      Center(
        child: Semantics(
          button: true,
          label: 'Buy me a coffee',
          child: Tooltip(
            message: 'Opens your browser',
            excludeFromSemantics: true,
            child: InkWell(
              key: const Key('coffee'),
              borderRadius: BorderRadius.circular(10),
              onTap: _open,
              child: Image.asset(
                'assets/buy-me-a-coffee.png',
                width: 218,
                height: 61,
                filterQuality: FilterQuality.medium,
                excludeFromSemantics: true,
              ),
            ),
          ),
        ),
      ),
      const SizedBox(height: 6),
      SelectableText(
        supportPage,
        textAlign: TextAlign.center,
        style: Theme.of(context).textTheme.bodySmall,
      ),
      if (_problem != null)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(
            _problem!,
            textAlign: TextAlign.center,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        ),
      const Divider(height: 32),
    ],
  );
}
