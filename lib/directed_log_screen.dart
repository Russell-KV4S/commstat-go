import 'package:material_ui/material_ui.dart';

import 'directed_follower.dart';
import 'smb_log.dart';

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

  Future<void> _linkShare() async {
    final location = await showDialog<SmbLocation>(
      context: context,
      builder: (_) => const _ShareDialog(),
    );
    if (location != null) await widget.follower.linkShare(location);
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
                  'Link the live JS8Call log from Files or from a network share. CommStat Go reads new entries automatically while open.',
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
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: enabled ? _linkShare : null,
              icon: const Icon(Icons.lan_outlined),
              label: const Text('Link network share'),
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

class _ShareDialog extends StatefulWidget {
  const _ShareDialog();

  @override
  State<_ShareDialog> createState() => _ShareDialogState();
}

class _ShareDialogState extends State<_ShareDialog> {
  final _path = TextEditingController();
  final _user = TextEditingController();
  final _password = TextEditingController();
  final _domain = TextEditingController();
  String? _error;
  bool _hidden = true;

  @override
  void dispose() {
    _path.dispose();
    _user.dispose();
    _password.dispose();
    _domain.dispose();
    super.dispose();
  }

  void _submit() {
    final location = SmbLocation.parse(
      _path.text,
      username: _user.text,
      password: _password.text,
      domain: _domain.text,
    );
    if (location == null) {
      setState(
        () => _error =
            r'Enter the server, share, and file, such as \\SERVER\JS8Call\DIRECTED.TXT.',
      );
      return;
    }
    Navigator.pop(context, location);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Link network share'),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _path,
            keyboardType: TextInputType.url,
            autocorrect: false,
            decoration: InputDecoration(
              labelText: 'File on the share',
              hintText: r'\\SERVER\JS8Call\DIRECTED.TXT',
              errorText: _error,
              errorMaxLines: 3,
            ),
          ),
          TextField(
            controller: _user,
            autocorrect: false,
            decoration: const InputDecoration(
              labelText: 'Username (blank for guest)',
            ),
          ),
          TextField(
            controller: _password,
            obscureText: _hidden,
            autocorrect: false,
            enableSuggestions: false,
            decoration: InputDecoration(
              labelText: 'Password',
              suffixIcon: IconButton(
                icon: Icon(_hidden ? Icons.visibility : Icons.visibility_off),
                onPressed: () => setState(() => _hidden = !_hidden),
              ),
            ),
          ),
          TextField(
            controller: _domain,
            autocorrect: false,
            decoration: const InputDecoration(
              labelText: 'Domain or workgroup (optional)',
            ),
          ),
          const SizedBox(height: 12),
          const Text(
            "The login stays in this phone's secure storage. SMB is not encrypted on older servers, so use a trusted network.",
            style: TextStyle(fontSize: 12),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(onPressed: _submit, child: const Text('Link')),
    ],
  );
}
