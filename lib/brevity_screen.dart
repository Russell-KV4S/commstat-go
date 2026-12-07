import 'package:material_ui/material_ui.dart';

import 'brevity.dart';

/// Builds an eight-character Brevity code and returns it to the caller.
class BrevityScreen extends StatefulWidget {
  const BrevityScreen({super.key, this.initial = ''});

  /// A code already in the remarks, to edit.
  final String initial;

  @override
  State<BrevityScreen> createState() => _BrevityScreenState();
}

class _BrevityScreenState extends State<BrevityScreen> {
  BrevityData? _data;
  BrevitySelection? _selection;
  String? _error;

  @override
  void initState() {
    super.initState();
    final parsed = BrevitySelection.parse(widget.initial);
    _open(parsed?.list ?? '1', parsed);
  }

  Future<void> _open(String list, [BrevitySelection? keep]) async {
    try {
      final data = await BrevityData.load(list);
      if (!mounted) return;
      setState(() {
        _data = data;
        _selection = keep ?? BrevitySelection(list);
        _error = null;
      });
    } catch (_) {
      if (mounted) setState(() => _error = 'Could not load the Brevity list.');
    }
  }

  void _pick(BrevityField field, String code) {
    final data = _data!;
    final selection = _selection!;
    setState(() {
      selection.codes[field] = code;
      if (field == BrevityField.event) {
        // The desktop fills the other fields from the event's defaults.
        for (final entry in data.defaultsFor(code).entries) {
          selection.codes[entry.key] = entry.value;
        }
        final impacts = data.options(BrevityField.impact, event: code);
        final impact = selection.codes[BrevityField.impact];
        if (impact != null && !impacts.any((o) => o.code == impact)) {
          selection.codes.remove(BrevityField.impact);
        }
      }
    });
  }

  Widget _picker(BrevityField field) {
    final data = _data!;
    final selection = _selection!;
    final event = selection.codes[BrevityField.event];
    final options = data.options(field, event: event);
    final current = selection.codes[field];
    final valid = options.any((o) => !o.isHeading && o.code == current);
    return DropdownButtonFormField<String>(
      key: ValueKey((data.id, field, event, valid ? current : null)),
      initialValue: valid ? current : null,
      isExpanded: true,
      decoration: InputDecoration(
        labelText: data.label(field),
        isDense: true,
        helperText: current != null && !valid && field == BrevityField.impact
            ? 'Pick an impact for this event'
            : null,
      ),
      items: [
        for (final o in options)
          DropdownMenuItem<String>(
            value: o.isHeading ? '#${o.name}' : o.code,
            enabled: !o.isHeading,
            child: o.isHeading
                ? Text(
                    o.name.toUpperCase(),
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: Theme.of(context).colorScheme.primary,
                      fontWeight: FontWeight.bold,
                    ),
                  )
                : Text(
                    '${o.code} · ${o.name}',
                    overflow: TextOverflow.ellipsis,
                  ),
          ),
      ],
      selectedItemBuilder: (context) => [
        for (final o in options)
          Text(
            o.isHeading ? '' : '${o.code} · ${o.name}',
            overflow: TextOverflow.ellipsis,
          ),
      ],
      onChanged: (value) {
        if (value != null && !value.startsWith('#')) _pick(field, value);
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final data = _data;
    final selection = _selection;
    final code = selection?.code;
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Brevity code')),
      body: _error != null
          ? Center(child: Text(_error!))
          : data == null || selection == null
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
              children: [
                DropdownButtonFormField<String>(
                  key: ValueKey(data.id),
                  initialValue: data.id,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'List',
                    isDense: true,
                  ),
                  items: [
                    for (final e in brevityLists.entries)
                      DropdownMenuItem(
                        value: e.key,
                        child: Text('${e.key} · ${e.value}'),
                      ),
                  ],
                  onChanged: (value) {
                    if (value != null && value != data.id) _open(value);
                  },
                ),
                const SizedBox(height: 12),
                _picker(BrevityField.event),
                const SizedBox(height: 12),
                for (final pair in const [
                  (BrevityField.phase, BrevityField.severity),
                  (BrevityField.impact, BrevityField.response),
                  (BrevityField.source, BrevityField.station),
                ])
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(child: _picker(pair.$1)),
                        const SizedBox(width: 10),
                        Expanded(child: _picker(pair.$2)),
                      ],
                    ),
                  ),
                const SizedBox(height: 4),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      children: [
                        Text(
                          code ?? '${selection.list}· · · · · · ·',
                          key: const Key('brevity-code'),
                          style: theme.textTheme.headlineMedium?.copyWith(
                            fontFamily: 'monospace',
                            letterSpacing: 3,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          code == null
                              ? 'Choose all seven fields to finish the code.'
                              : [
                                  for (final f in [
                                    BrevityField.event,
                                    BrevityField.phase,
                                    BrevityField.severity,
                                    BrevityField.impact,
                                  ])
                                    data.nameOf(
                                      f,
                                      selection.codes[f]!,
                                      event:
                                          selection.codes[BrevityField.event],
                                    ),
                                ].where((n) => n.isNotEmpty).join(' · '),
                          textAlign: TextAlign.center,
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                FilledButton.icon(
                  onPressed: code == null
                      ? null
                      : () => Navigator.of(context).pop(code),
                  icon: const Icon(Icons.add_comment_outlined),
                  label: const Text('Put in remarks'),
                ),
              ],
            ),
    );
  }
}

/// The plain-English meaning of any Brevity code in [text]; empty when none.
class BrevityDecodedView extends StatefulWidget {
  const BrevityDecodedView({super.key, required this.text});
  final String text;

  @override
  State<BrevityDecodedView> createState() => _BrevityDecodedViewState();
}

class _BrevityDecodedViewState extends State<BrevityDecodedView> {
  Future<List<BrevityDecoded>>? _future;

  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(BrevityDecodedView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.text != widget.text) _sync();
  }

  void _sync() {
    _future = brevityCodePattern.hasMatch(widget.text.toUpperCase())
        ? decodeBrevity(widget.text)
        : null;
  }

  @override
  Widget build(BuildContext context) {
    final future = _future;
    if (future == null) return const SizedBox.shrink();
    return FutureBuilder(
      future: future,
      builder: (context, snapshot) {
        final decoded = snapshot.data ?? const [];
        if (decoded.isEmpty) return const SizedBox.shrink();
        final theme = Theme.of(context);
        return Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final item in decoded)
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Brevity ${item.code} · ${item.title}',
                          style: theme.textTheme.titleSmall,
                        ),
                        const SizedBox(height: 6),
                        for (final (caption, name, detail) in item.lines)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 4),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text.rich(
                                  TextSpan(
                                    children: [
                                      TextSpan(
                                        text: '$caption: ',
                                        style: TextStyle(
                                          color: theme
                                              .colorScheme
                                              .onSurfaceVariant,
                                        ),
                                      ),
                                      TextSpan(text: name),
                                    ],
                                  ),
                                ),
                                if (detail.isNotEmpty)
                                  Padding(
                                    padding: const EdgeInsets.only(
                                      left: 12,
                                      top: 2,
                                    ),
                                    child: SelectableText(
                                      detail,
                                      style: theme.textTheme.bodyMedium
                                          ?.copyWith(
                                            fontStyle: FontStyle.italic,
                                          ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}
