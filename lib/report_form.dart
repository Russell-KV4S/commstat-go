import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'brevity.dart';
import 'brevity_screen.dart';
import 'js8_client.dart';
import 'operator_options.dart';
import 'saved_groups.dart';
import 'station_session.dart';
import 'statrep.dart';
import 'traffic.dart';

enum _ReportDelivery { local, radio, backbone, both }

class ReportForm extends StatefulWidget {
  const ReportForm({super.key, required this.session});
  final StationSession session;

  @override
  State<ReportForm> createState() => _ReportFormState();
}

class _ReportFormState extends State<ReportForm> {
  final _form = GlobalKey<FormState>();
  late final _sender = TextEditingController(
    text: widget.session.effectiveCallsign,
  );
  final _target = TextEditingController();
  final _grid = TextEditingController();
  final _remarks = TextEditingController();

  /// Split Mode: added to the Internet copy only.
  final _detail = TextEditingController();
  var _format = ReportFormat.current;
  var _scope = '1';
  var _delivery = _ReportDelivery.radio;
  var _codes = List.filled(12, '4');
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _restore();
  }

  /// Destination, grid and scope start as they were last time.
  Future<void> _restore() async {
    final target = await LastUsed.get('report_target');
    final grid = await LastUsed.get('report_grid');
    final scope = await LastUsed.get('report_scope');
    final delivery = await LastUsed.get('report_delivery');
    if (!mounted) return;
    setState(() {
      if (_target.text.isEmpty) _target.text = target;
      if (_grid.text.isEmpty) _grid.text = grid;
      if (reportScopes.containsKey(scope)) _scope = scope;
      _delivery = switch (delivery) {
        'both' => _ReportDelivery.both,
        'backbone' => _ReportDelivery.backbone,
        _ => _ReportDelivery.radio,
      };
    });
  }

  @override
  void dispose() {
    _sender.dispose();
    _target.dispose();
    _grid.dispose();
    _remarks.dispose();
    _detail.dispose();
    super.dispose();
  }

  Future<void> _finish(_ReportDelivery delivery) async {
    if (_busy) return;
    final invalid = _form.currentState!.validateGranularly();
    if (invalid.isNotEmpty) {
      await Scrollable.ensureVisible(
        invalid.first.context,
        alignment: 0.2,
        duration: const Duration(milliseconds: 180),
      );
      return;
    }
    final now = DateTime.now().toUtc();
    final sender = _sender.text.trim().toUpperCase();
    final target = _target.text.trim().toUpperCase();
    unawaited(LastUsed.set('report_target', target));
    if (delivery != _ReportDelivery.local) {
      unawaited(LastUsed.set('report_delivery', delivery.name));
    }
    if (_format == ReportFormat.current) {
      unawaited(LastUsed.set('report_grid', _grid.text.trim().toUpperCase()));
      unawaited(LastUsed.set('report_scope', _scope));
    }
    final report = StatRep(
      format: _format,
      grid: _format == ReportFormat.current
          ? _grid.text.trim().toUpperCase()
          : '',
      scope: _format == ReportFormat.legacy304 ? '1' : _scope,
      id: StatRep.reportId(now),
      codes: _codes.join(),
      remarks: _remarks.text,
    );
    final encoded = report.encodeBody();
    final internet = delivery == _ReportDelivery.backbone;
    final both = delivery == _ReportDelivery.both;
    final body = internet ? encoded.replaceFirst('{&%}', '{&%3}') : encoded;
    final wire = '$sender: $target $body';
    final destination = internet ? 'CommStat' : 'JS8Call';
    final detail = both ? _detail.text.trim() : '';
    final fullBody = detail.isEmpty
        ? body
        : StatRep(
            format: report.format,
            grid: report.grid,
            scope: report.scope,
            id: report.id,
            codes: report.codes,
            remarks: '${_remarks.text.trim()}\n$detail',
          ).encodeBody();
    final fullWire = '$sender: $target $fullBody';
    setState(() {
      _busy = true;
      _error = null;
    });
    int? pendingId;
    var submitted = false;
    String? onlineFailure;
    TrafficEntry entry(Direction direction) => TrafficEntry(
      time: now,
      kind: TrafficKind.report,
      direction: direction,
      source: delivery == _ReportDelivery.radio || both
          ? TrafficSource.js8
          : internet
          ? TrafficSource.backbone
          : TrafficSource.local,
      sender: sender,
      target: target,
      body: body,
      raw: wire,
      grid: report.grid,
    );

    try {
      if (delivery != _ReportDelivery.local) {
        final confirmed = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(
              both
                  ? 'Send by radio and online?'
                  : internet
                  ? 'Publish to CommStat?'
                  : 'Send via radio?',
            ),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (internet || both)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Text(
                        both
                            ? 'The report goes out by radio first. If that succeeds, your callsign and report are also sent to commstat.app.'
                            : 'Your callsign and report will be sent to commstat.app.',
                      ),
                    ),
                  SelectableText(wire),
                  if (detail.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    const Text('Internet copy:'),
                    SelectableText(fullWire),
                  ],
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: Text(
                  internet
                      ? 'Publish'
                      : both
                      ? 'Send both'
                      : 'Send',
                ),
              ),
            ],
          ),
        );
        if (confirmed != true || !mounted) return;
        if (internet) {
          if (!widget.session.operator.backbone ||
              widget.session.effectiveCallsign != sender ||
              !isOperatorCallsign(sender)) {
            throw StateError(
              'Enable the backbone and match the configured operator callsign.',
            );
          }
          final pending = entry(Direction.uncertain);
          final id = pendingId = await widget.session.add(pending);
          final int serverId;
          try {
            serverId = await widget.session.publishToBackbone(pending);
          } on StateError {
            await widget.session.remove(id);
            pendingId = null;
            rethrow;
          }
          submitted = true;
          await widget.session.markPublished(id, serverId);
        } else {
          await widget.session.client.submitReport(wire, sender, () async {
            pendingId = await widget.session.add(entry(Direction.uncertain));
          });
          submitted = true;
          await widget.session.markSubmitted(pendingId!);
          if (both) {
            // The radio send already succeeded; an online failure is reported
            // without undoing it.
            try {
              final copy = TrafficEntry(
                time: now,
                kind: TrafficKind.report,
                direction: Direction.uncertain,
                source: TrafficSource.js8,
                sender: sender,
                target: target,
                body: fullBody,
                raw: fullWire,
                grid: report.grid,
              );
              final serverId = await widget.session.publishToBackbone(copy);
              await widget.session.markPublished(pendingId!, serverId);
              if (detail.isNotEmpty) {
                await widget.session.replaceText(
                  pendingId!,
                  fullBody,
                  fullWire,
                );
              }
            } catch (error) {
              onlineFailure = error is StateError
                  ? error.message.toString()
                  : 'Check the connection and try publishing again.';
            }
          }
        }
      } else {
        await widget.session.add(entry(Direction.saved));
      }
      if (mounted) {
        Navigator.pop(context, switch (delivery) {
          _ReportDelivery.radio => 'Submitted to JS8Call',
          _ReportDelivery.backbone => 'Published to CommStat',
          _ReportDelivery.both =>
            onlineFailure == null
                ? 'Sent by radio and published to CommStat'
                : 'Sent by radio. Online publishing failed: $onlineFailure',
          _ReportDelivery.local => 'StatRep saved to field log',
        });
      }
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = switch ((pendingId, submitted, error)) {
          (_, true, _) =>
            '$destination accepted the report. The log still shows submission unconfirmed.',
          (_?, false, StateError(:final message)) when internet =>
            message.toString(),
          (_?, false, _) =>
            'Submission unconfirmed. Check $destination before trying again.',
          (_, _, StateError(:final message)) => message.toString(),
          _ => 'Could not finish the operation. Check the connection and field log.',
        };
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _textField(
    TextEditingController controller,
    String label,
    RegExp pattern,
    String invalid, {
    String? hint,
  }) => TextFormField(
    controller: controller,
    enabled: !_busy,
    autocorrect: false,
    textCapitalization: TextCapitalization.characters,
    textInputAction: TextInputAction.next,
    decoration: InputDecoration(labelText: label, hintText: hint),
    validator: (value) =>
        pattern.hasMatch((value ?? '').trim().toUpperCase()) ? null : invalid,
  );

  Widget _condition(int i) => DropdownButtonFormField<String>(
    key: ValueKey((_format, i, _codes[i])),
    initialValue: _codes[i].isEmpty ? null : _codes[i],
    isExpanded: true,
    decoration: InputDecoration(labelText: _format.fields[i], isDense: true),
    items: [
      for (final (index, value) in _format.choicesFor(i).indexed)
        DropdownMenuItem(
          value: '${index + 1}',
          child: Text(value, overflow: TextOverflow.ellipsis),
        ),
    ],
    onChanged: _busy ? null : (value) => setState(() => _codes[i] = value!),
    validator: (value) => value == null ? 'Select' : null,
  );

  Future<void> _brevity() async {
    final code = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => BrevityScreen(
          initial:
              brevityCodePattern.firstMatch(_remarks.text.toUpperCase())?[0] ??
              '',
        ),
      ),
    );
    if (code == null || !mounted) return;
    setState(() => _remarks.text = insertBrevityCode(_remarks.text, code));
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.session,
    builder: (context, _) {
      final connected = widget.session.client.state == LinkState.online;
      final internetOk =
          widget.session.operator.backbone &&
          _format == ReportFormat.current &&
          widget.session.effectiveCallsign.isNotEmpty;
      final choice = internetOk ? _delivery : _ReportDelivery.radio;
      final needsRadio = choice != _ReportDelivery.backbone;
      return Scaffold(
        appBar: AppBar(title: const Text('New StatRep')),
        body: Form(
          key: _form,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                DropdownButtonFormField<ReportFormat>(
                  initialValue: _format,
                  decoration: const InputDecoration(labelText: 'Format'),
                  items: [
                    for (final format in ReportFormat.values)
                      DropdownMenuItem(
                        value: format,
                        child: Text(format.label),
                      ),
                  ],
                  onChanged: _busy
                      ? null
                      : (format) => setState(() {
                          _format = format!;
                          _scope = '1';
                          _codes = List.filled(
                            _format.fields.length,
                            _format == ReportFormat.current ? '4' : '',
                          );
                        }),
                ),
                const SizedBox(height: 12),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: _textField(
                        _sender,
                        'Your callsign',
                        stationPattern,
                        'Enter a callsign',
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: DestinationField(
                        controller: _target,
                        label: 'Destination',
                        hint: 'Callsign or @group',
                        enabled: !_busy,
                        validator: (value) =>
                            validateTarget(value, 'Callsign or @group'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (_format == ReportFormat.current) ...[
                      Expanded(
                        child: _textField(
                          _grid,
                          'Maidenhead grid',
                          gridPattern,
                          'Enter a valid 4, 6, or 8 character grid',
                          hint: 'EM63',
                        ),
                      ),
                      const SizedBox(width: 10),
                    ],
                    if (_format != ReportFormat.legacy304)
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          key: ValueKey(_format),
                          initialValue: _scope,
                          isExpanded: true,
                          decoration: const InputDecoration(labelText: 'Scope'),
                          items: [
                            for (final scope in reportScopes.entries)
                              if (scope.key != '5' ||
                                  _format == ReportFormat.legacy301)
                                DropdownMenuItem(
                                  value: scope.key,
                                  child: Text(
                                    scope.value,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                          ],
                          onChanged: _busy
                              ? null
                              : (scope) => setState(() => _scope = scope!),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Conditions',
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                    ),
                    if (_format == ReportFormat.current)
                      TextButton(
                        onPressed: _busy
                            ? null
                            : () =>
                                  setState(() => _codes = List.filled(12, '1')),
                        child: const Text('Set all green'),
                      ),
                  ],
                ),
                const SizedBox(height: 4),
                for (var i = 0; i < _format.fields.length; i += 2)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(child: _condition(i)),
                        const SizedBox(width: 10),
                        Expanded(
                          child: i + 1 < _format.fields.length
                              ? _condition(i + 1)
                              : const SizedBox.shrink(),
                        ),
                      ],
                    ),
                  ),
                const SizedBox(height: 10),
                TextFormField(
                  controller: _remarks,
                  enabled: !_busy,
                  minLines: 2,
                  maxLines: 5,
                  decoration: InputDecoration(
                    labelText: choice == _ReportDelivery.both
                        ? 'Remarks, radio and Internet (optional)'
                        : 'Remarks (optional)',
                  ),
                  validator: (value) {
                    final limit = switch (choice) {
                      _ReportDelivery.backbone => 1500,
                      _ReportDelivery.both when _detail.text.trim().isNotEmpty =>
                        150,
                      _ => 500,
                    };
                    return StatRep.wireRemarks(value ?? '').length > limit
                        ? 'Use at most $limit characters in the encoded remarks'
                        : null;
                  },
                ),
                if (choice == _ReportDelivery.both) ...[
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: _detail,
                    enabled: !_busy,
                    minLines: 2,
                    maxLines: 6,
                    decoration: const InputDecoration(
                      labelText: 'More detail, Internet only (optional)',
                      helperText:
                          'Split Mode: not sent by radio. Remarks are then '
                          'limited to 150 characters.',
                      helperMaxLines: 2,
                    ),
                    validator: (value) =>
                        StatRep.wireRemarks(
                              '${_remarks.text.trim()}\n${value ?? ''}',
                            ).length >
                            1500
                        ? 'Use at most 1500 characters in total'
                        : null,
                  ),
                ],
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton.icon(
                    onPressed: _busy ? null : _brevity,
                    icon: const Icon(Icons.pin_outlined),
                    label: const Text('Brevity code'),
                  ),
                ),
                const SizedBox(height: 8),
                if (_busy) const LinearProgressIndicator(),
                if (_error case final error?) ...[
                  const SizedBox(height: 12),
                  Text(
                    error,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                if (internetOk) ...[
                  SegmentedButton<_ReportDelivery>(
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment(
                        value: _ReportDelivery.radio,
                        icon: Icon(Icons.cell_tower),
                        label: Text('Radio'),
                      ),
                      ButtonSegment(
                        value: _ReportDelivery.both,
                        icon: Icon(Icons.public),
                        label: Text('Radio + Internet'),
                      ),
                      ButtonSegment(
                        value: _ReportDelivery.backbone,
                        icon: Icon(Icons.cloud_upload_outlined),
                        label: Text('Internet'),
                      ),
                    ],
                    selected: {choice},
                    onSelectionChanged: _busy
                        ? null
                        : (value) {
                            setState(() => _delivery = value.first);
                            // Remembered at once, not only after a send.
                            unawaited(
                              LastUsed.set('report_delivery', value.first.name),
                            );
                          },
                  ),
                  const SizedBox(height: 12),
                ],
                FilledButton.icon(
                  onPressed: _busy || (needsRadio && !connected)
                      ? null
                      : () => _finish(choice),
                  icon: Icon(
                    choice == _ReportDelivery.backbone
                        ? Icons.cloud_upload_outlined
                        : Icons.send,
                  ),
                  label: const Text('Review and send'),
                ),
                Center(
                  child: TextButton(
                    onPressed: _busy
                        ? null
                        : () => _finish(_ReportDelivery.local),
                    child: const Text('Save locally only'),
                  ),
                ),
                if (!connected && needsRadio)
                  const Text(
                    'Connect to JS8Call to send by radio.',
                    textAlign: TextAlign.center,
                  ),
              ],
            ),
          ),
        ),
      );
    },
  );
}
