import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import 'traffic.dart';

/// Stations the operator chose to hide. Kept on this phone only: blocking
/// cannot stop a station transmitting, it only hides what it sends here.
class BlockList {
  BlockList._();
  static const _key = 'blocked_stations';

  /// Base callsigns (no /P or /M suffix), upper case.
  static final blocked = ValueNotifier<Set<String>>(const {});

  static String base(String callsign) =>
      callsign.trim().split('/').first.toUpperCase();

  static bool isBlocked(String callsign) {
    final call = base(callsign);
    return call.isNotEmpty && blocked.value.contains(call);
  }

  static Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      blocked.value = {...?prefs.getStringList(_key)};
    } catch (_) {
      // Nothing is hidden.
    }
  }

  static Future<void> block(String callsign) =>
      _save({...blocked.value, base(callsign)}..remove(''));

  static Future<void> unblock(String callsign) =>
      _save({...blocked.value}..remove(base(callsign)));

  static Future<void> _save(Set<String> calls) async {
    blocked.value = Set.unmodifiable(calls);
    try {
      final list = calls.toList()..sort();
      await (await SharedPreferences.getInstance()).setStringList(_key, list);
    } catch (_) {
      // The change still applies for this session.
    }
  }
}

/// Whether [sender] is a station the operator could block: not empty and
/// not the operator's own callsign.
bool canBlock(String sender, String me) {
  final call = BlockList.base(sender);
  return call.isNotEmpty && !call.startsWith('@') && call != BlockList.base(me);
}

/// Asks before hiding everything [callsign] sends. True once blocked.
Future<bool> confirmBlock(BuildContext context, String callsign) async {
  final call = BlockList.base(callsign);
  final ok = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text('Block $call?'),
      content: Text(
        'Hides everything $call sends on this phone: traffic, StatReps, '
        'messages, the map pin and alerts. $call is not told and can still '
        'transmit. Unblock any time from the menu under Blocked stations.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Block'),
        ),
      ],
    ),
  );
  if (ok != true) return false;
  await BlockList.block(call);
  if (context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('$call blocked'),
        action: SnackBarAction(
          label: 'Undo',
          onPressed: () => unawaited(BlockList.unblock(call)),
        ),
      ),
    );
  }
  return true;
}

enum ReportReason {
  spam('Spam or flooding the channel'),
  abuse('Harassment or abuse'),
  offensive('Offensive or obscene language'),
  dangerous('Illegal, dangerous or false emergency'),
  other('Something else');

  const ReportReason(this.label);
  final String label;
}

/// The developer's public contact, as listed on Google Play.
const reportAddress = 'KV4S@outlook.com';

/// The report the operator sends to the developer, as a prefilled email.
Uri reportLink(TrafficEntry entry, ReportReason reason) {
  final subject =
      'CommStat Go content report: ${entry.sender} (${reason.name})';
  final body = [
    'Reason: ${reason.label}',
    'From: ${entry.sender}',
    if (entry.target.isNotEmpty) 'To: ${entry.target}',
    'Type: ${entry.kind.label}',
    'Time: ${entry.time.toUtc().toIso8601String()}',
    'Channel: ${entry.source.label}',
    '',
    'Text:',
    entry.raw.isNotEmpty ? entry.raw : entry.body,
    '',
    'Anything to add:',
    '',
  ].join('\n');
  // Percent-encoded by hand: mail apps show a "+" from query encoding.
  return Uri.parse(
    'mailto:$reportAddress'
    '?subject=${Uri.encodeComponent(subject)}'
    '&body=${Uri.encodeComponent(body)}',
  );
}

/// Lets the operator report [entry] and, optionally, block its sender.
Future<void> reportEntry(
  BuildContext context,
  TrafficEntry entry, {
  String me = '',
}) async {
  final blockable = canBlock(entry.sender, me);
  final result = await showDialog<(ReportReason, bool)>(
    context: context,
    builder: (context) => _ReportDialog(
      sender: BlockList.base(entry.sender),
      blockable: blockable,
    ),
  );
  if (result == null || !context.mounted) return;
  final (reason, block) = result;
  if (block && blockable) await BlockList.block(entry.sender);
  final link = reportLink(entry, reason);
  var opened = false;
  try {
    opened = await launchUrl(link, mode: LaunchMode.externalApplication);
  } catch (_) {}
  if (!opened) {
    await Clipboard.setData(
      ClipboardData(
        text: 'To: $reportAddress\n\n${link.queryParameters['body'] ?? ''}',
      ),
    );
  }
  if (!context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Text(
        [
          opened
              ? 'Report ready in your email app. Send it to reach the developer.'
              : 'No email app opened. The report is copied: email it to $reportAddress.',
          if (block && blockable) '${BlockList.base(entry.sender)} blocked.',
        ].join(' '),
      ),
    ),
  );
}

class _ReportDialog extends StatefulWidget {
  const _ReportDialog({required this.sender, required this.blockable});
  final String sender;
  final bool blockable;

  @override
  State<_ReportDialog> createState() => _ReportDialogState();
}

class _ReportDialogState extends State<_ReportDialog> {
  ReportReason? _reason;
  late bool _block = widget.blockable;

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Report this item'),
    scrollable: true,
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Your email app opens with a report to the CommStat Go developer. '
          'Radio traffic has no central server, so for anything illegal also '
          'contact your amateur radio authority.',
        ),
        const SizedBox(height: 8),
        RadioGroup<ReportReason>(
          groupValue: _reason,
          onChanged: (value) => setState(() => _reason = value),
          child: Column(
            children: [
              for (final reason in ReportReason.values)
                RadioListTile<ReportReason>(
                  value: reason,
                  title: Text(reason.label),
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                ),
            ],
          ),
        ),
        if (widget.blockable)
          CheckboxListTile(
            value: _block,
            onChanged: (value) => setState(() => _block = value ?? false),
            title: Text('Also block ${widget.sender}'),
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
          ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: _reason == null
            ? null
            : () => Navigator.pop(context, (_reason!, _block)),
        child: const Text('Report'),
      ),
    ],
  );
}

/// The Report and Block buttons under an item someone else sent.
class ModerationActions extends StatelessWidget {
  const ModerationActions({super.key, required this.entry, this.me = ''});
  final TrafficEntry entry;
  final String me;

  @override
  Widget build(BuildContext context) {
    if (entry.direction != Direction.received) return const SizedBox.shrink();
    final blockable = canBlock(entry.sender, me);
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        OutlinedButton.icon(
          onPressed: () => reportEntry(context, entry, me: me),
          icon: const Icon(Icons.flag_outlined),
          label: const Text('Report'),
        ),
        if (blockable)
          ValueListenableBuilder(
            valueListenable: BlockList.blocked,
            builder: (context, _, _) {
              final call = BlockList.base(entry.sender);
              return BlockList.isBlocked(call)
                  ? OutlinedButton.icon(
                      onPressed: () => BlockList.unblock(call),
                      icon: const Icon(Icons.undo),
                      label: Text('Unblock $call'),
                    )
                  : OutlinedButton.icon(
                      onPressed: () async {
                        if (await confirmBlock(context, call) &&
                            context.mounted) {
                          Navigator.maybePop(context);
                        }
                      },
                      icon: const Icon(Icons.block),
                      label: Text('Block $call'),
                    );
            },
          ),
      ],
    );
  }
}

/// Lists blocked stations so the operator can unblock them.
class BlockedStationsScreen extends StatelessWidget {
  const BlockedStationsScreen({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Blocked stations')),
    body: ValueListenableBuilder(
      valueListenable: BlockList.blocked,
      builder: (context, calls, _) {
        if (calls.isEmpty) {
          return const Center(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: Text(
                'No blocked stations.\n\nTo block one, open an item it sent '
                'and tap Block.',
                textAlign: TextAlign.center,
              ),
            ),
          );
        }
        final sorted = calls.toList()..sort();
        return ListView(
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 12, 16, 4),
              child: Text(
                'Everything these stations send is hidden on this phone.',
              ),
            ),
            for (final call in sorted)
              ListTile(
                leading: const Icon(Icons.block),
                title: Text(call),
                trailing: TextButton(
                  onPressed: () => BlockList.unblock(call),
                  child: const Text('Unblock'),
                ),
              ),
          ],
        );
      },
    ),
  );
}
