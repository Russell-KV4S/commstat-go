import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'js8_client.dart';

/// Shows the connected station's JS8Call speed and changes it on request.
class SpeedControl extends StatefulWidget {
  const SpeedControl({super.key, required this.client});

  final Js8Client client;

  @override
  State<SpeedControl> createState() => _SpeedControlState();
}

class _SpeedControlState extends State<SpeedControl> {
  int? _speed;
  bool _busy = true;
  String? _problem;

  @override
  void initState() {
    super.initState();
    unawaited(_run(widget.client.speed));
  }

  Future<void> _run(Future<int> Function() request, [int? wanted]) async {
    setState(() {
      _busy = true;
      _problem = null;
    });
    try {
      final speed = await request();
      if (!mounted) return;
      _speed = speed;
      if (wanted != null && speed != wanted) {
        _problem = 'JS8Call did not change to ${js8Speeds[wanted]}.';
      }
    } on StateError catch (error) {
      _problem = error.message;
    } catch (_) {
      _problem = 'Could not reach JS8Call.';
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final known = js8Speeds.containsKey(_speed);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        DropdownButtonFormField<int>(
          key: ValueKey((_speed, _busy)),
          initialValue: known ? _speed : null,
          decoration: InputDecoration(
            labelText: 'Station speed',
            helperText: _speed != null && !known
                ? 'JS8Call reports mode $_speed'
                : 'Changes JS8Call on the station',
          ),
          items: [
            for (final speed in js8Speeds.entries)
              DropdownMenuItem(value: speed.key, child: Text(speed.value)),
          ],
          onChanged: _busy
              ? null
              : (speed) {
                  if (speed == null || speed == _speed) return;
                  unawaited(_run(() => widget.client.setSpeed(speed), speed));
                },
        ),
        if (_busy) const LinearProgressIndicator(),
        if (_problem case final problem?) ...[
          Text(
            problem,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
          TextButton(
            onPressed: _busy ? null : () => _run(widget.client.speed),
            child: const Text('Read speed again'),
          ),
        ],
      ],
    );
  }
}
