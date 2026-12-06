import 'package:material_ui/material_ui.dart';

import 'operator_options.dart';
import 'station_session.dart';

class OperatorScreen extends StatefulWidget {
  const OperatorScreen({super.key, required this.session});
  final StationSession session;

  @override
  State<OperatorScreen> createState() => _OperatorScreenState();
}

class _OperatorScreenState extends State<OperatorScreen> {
  late final _callsign = TextEditingController(
    text: widget.session.operator.callsign,
  );
  late bool _notifications = widget.session.operator.notifications;
  late bool _backbone = widget.session.operator.backbone;
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _callsign.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final call = _callsign.text.trim().toUpperCase();
    if (call.isNotEmpty && !isOperatorCallsign(call)) {
      setState(
        () =>
            _error = 'Enter a valid amateur callsign or leave the field blank.',
      );
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.session.saveOperator(
        OperatorOptions(
          callsign: call,
          backbone: _backbone,
          notifications: _notifications,
        ),
        requestAlerts: _notifications && !widget.session.operator.notifications,
      );
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('Settings saved')));
      }
    } catch (error) {
      if (mounted) {
        setState(
          () => _error = error is StateError
              ? error.message.toString()
              : 'Could not save the settings.',
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.session,
    builder: (context, _) {
      final session = widget.session;
      final last = session.lastBackboneSync?.toLocal();
      final dirty =
          _callsign.text.trim().toUpperCase() != session.operator.callsign ||
          _notifications != session.operator.notifications ||
          _backbone != session.operator.backbone;
      return Scaffold(
        appBar: AppBar(title: const Text('Notifications and backbone')),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            TextField(
              controller: _callsign,
              enabled: !_saving,
              textCapitalization: TextCapitalization.characters,
              autocorrect: false,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                labelText: 'Operator callsign (optional)',
                hintText: session.rigCallsign.isEmpty
                    ? null
                    : session.rigCallsign,
                helperText: 'Leave blank to use the connected JS8Call station.',
              ),
            ),
            const SizedBox(height: 12),
            SwitchListTile(
              title: const Text('On-device alerts'),
              subtitle: const Text(
                'Priority StatReps, bulletins, and callsign mentions when new traffic arrives.',
              ),
              value: _notifications,
              onChanged: _saving
                  ? null
                  : (next) => setState(() => _notifications = next),
            ),
            SwitchListTile(
              title: const Text('CommStat backbone'),
              subtitle: const Text(
                'Send your callsign to commstat.app to retrieve traffic over the internet.',
              ),
              value: _backbone,
              onChanged: _saving
                  ? null
                  : (next) => setState(() => _backbone = next),
            ),
            if (_error case final error?)
              Padding(
                padding: const EdgeInsets.all(8),
                child: Text(
                  error,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            FilledButton(
              onPressed: _saving || !dirty ? null : _save,
              child: const Text('Save settings'),
            ),
            if (session.operator.backbone) ...[
              const SizedBox(height: 16),
              if (session.syncingBackbone) const LinearProgressIndicator(),
              if (session.backboneStatus case final status?)
                ListTile(title: Text(status)),
              if (last != null)
                ListTile(
                  title: const Text('Last backbone sync'),
                  subtitle: Text(
                    '${MaterialLocalizations.of(context).formatShortDate(last)} '
                    '${MaterialLocalizations.of(context).formatTimeOfDay(TimeOfDay.fromDateTime(last))}',
                  ),
                ),
              OutlinedButton.icon(
                onPressed: session.syncingBackbone || _saving || dirty
                    ? null
                    : session.syncBackbone,
                icon: const Icon(Icons.sync),
                label: const Text('Sync now'),
              ),
            ],
          ],
        ),
      );
    },
  );
}
