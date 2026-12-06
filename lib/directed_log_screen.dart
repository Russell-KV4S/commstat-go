import 'package:material_ui/material_ui.dart';

import 'directed_follower.dart';

class DirectedLogScreen extends StatefulWidget {
  const DirectedLogScreen({
    super.key,
    required this.follower,
    required this.importCopy,
  });

  final DirectedFollower follower;
  final Future<void> Function() importCopy;

  @override
  State<DirectedLogScreen> createState() => _DirectedLogScreenState();
}

class _DirectedLogScreenState extends State<DirectedLogScreen> {
  bool _importing = false;

  Future<void> _importCopy() async {
    setState(() => _importing = true);
    try {
      await widget.importCopy();
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.follower,
    builder: (context, _) {
      final follower = widget.follower;
      final linked = follower.source;
      final last = follower.lastCheck?.toLocal();
      final enabled = follower.ready && !follower.busy && !_importing;
      return Scaffold(
        appBar: AppBar(title: const Text('DIRECTED.TXT')),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (linked != null)
              ListTile(
                leading: const Icon(Icons.description_outlined),
                title: Text(linked.name),
                subtitle: Text(
                  last == null
                      ? 'Waiting for first read'
                      : 'Last checked ${MaterialLocalizations.of(context).formatTimeOfDay(TimeOfDay.fromDateTime(last))}',
                ),
              )
            else
              const Padding(
                padding: EdgeInsets.only(bottom: 12),
                child: Text(
                  'Link the live JS8Call log from a location available in Files. CommStat Go reads new entries automatically while open.',
                ),
              ),
            if (follower.problem case final problem?)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(
                  problem,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            if (follower.busy || _importing) const LinearProgressIndicator(),
            FilledButton.icon(
              onPressed: enabled ? follower.choose : null,
              icon: const Icon(Icons.folder_open),
              label: Text(
                linked == null ? 'Link DIRECTED.TXT' : 'Link another file',
              ),
            ),
            if (linked != null)
              TextButton(
                onPressed: enabled ? follower.stop : null,
                child: const Text('Stop following'),
              ),
            const SizedBox(height: 16),
            OutlinedButton(
              onPressed: enabled ? _importCopy : null,
              child: const Text('Import a snapshot'),
            ),
          ],
        ),
      );
    },
  );
}
