import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'app_theme.dart';
import 'backbone.dart';
import 'js8_client.dart';
import 'operator_options.dart';
import 'mail_message.dart';
import 'moderation.dart';
import 'station_session.dart';
import 'statrep.dart';
import 'brevity_screen.dart';
import 'channel_badge.dart';
import 'saved_groups.dart';
import 'traffic.dart';

String _stamp(DateTime time) =>
    '${time.toUtc().toIso8601String().substring(5, 16).replaceFirst('T', ' ')} UTC';

/// Counts messages addressed to the operator that are not yet opened.
Future<int> unreadMailCount(StationSession session) =>
    session.log.unreadMailCount(
      session.effectiveCallsign,
      blocked: BlockList.blocked.value,
    );

class MailboxScreen extends StatefulWidget {
  const MailboxScreen({
    super.key,
    required this.session,
    this.embedded = false,
    this.active = true,
    this.onRead,
  });
  final StationSession session;

  /// True when shown as a tab of the main screen: just the folders and list,
  /// with no app bar or button of its own.
  final bool embedded;
  final bool active;

  /// Called after a message detail is closed, so the caller can refresh its
  /// unread count.
  final VoidCallback? onRead;

  @override
  State<MailboxScreen> createState() => _MailboxScreenState();
}

class _MailboxScreenState extends State<MailboxScreen> {
  var _folder = MailFolder.inbox;
  late Future<(List<MailMessage>, Set<int>)> _data = _load();
  late final StreamSubscription<void> _updates;
  Timer? _debounce;
  bool _dirty = false;

  @override
  void initState() {
    super.initState();
    BlockList.blocked.addListener(_blockedChanged);
    _updates = widget.session.changes.listen((_) {
      if (!widget.active) {
        _dirty = true;
        return;
      }
      _debounce ??= Timer(const Duration(milliseconds: 250), () {
        _debounce = null;
        if (mounted) setState(() => _data = _load());
      });
    });
  }

  @override
  void didUpdateWidget(MailboxScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active && !oldWidget.active && _dirty) {
      _dirty = false;
      _data = _load();
    }
  }

  void _blockedChanged() {
    if (mounted) setState(() => _data = _load());
  }

  @override
  void dispose() {
    BlockList.blocked.removeListener(_blockedChanged);
    _debounce?.cancel();
    unawaited(_updates.cancel());
    super.dispose();
  }

  Future<(List<MailMessage>, Set<int>)> _load() async {
    final log = widget.session.log;
    final rows = await log.mailbox(
      limit: 500,
      blocked: BlockList.blocked.value,
    );
    final messages = [
      for (final (id, entry) in rows) ?MailMessage.from(id, entry),
    ];
    return (messages, await log.readMailIds());
  }

  Future<void> _open(MailMessage message) async {
    await widget.session.log.markMailRead([message.rowId]);
    widget.onRead?.call();
    if (!mounted) return;
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) =>
            MailDetailScreen(session: widget.session, message: message),
      ),
    );
    widget.onRead?.call();
    if (mounted) setState(() => _data = _load());
  }

  Future<void> _compose({String target = '', String text = ''}) async {
    final result = await Navigator.push<String>(
      context,
      MaterialPageRoute(
        builder: (_) => MailComposeScreen(
          session: widget.session,
          target: target,
          text: text,
        ),
      ),
    );
    if (!mounted || result == null) return;
    setState(() {
      _folder = MailFolder.sent;
      _data = _load();
    });
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(result)));
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.session,
    builder: (context, _) {
      final me = widget.session.effectiveCallsign;
      final body = Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: SegmentedButton<MailFolder>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: MailFolder.inbox, label: Text('Inbox')),
                ButtonSegment(value: MailFolder.sent, label: Text('Sent')),
              ],
              selected: {_folder},
              onSelectionChanged: (next) =>
                  setState(() => _folder = next.first),
            ),
          ),
          if (me.isEmpty)
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text(
                'Connect to JS8Call or set your callsign under Notifications and backbone to see which messages are yours.',
              ),
            ),
          Expanded(
            child: FutureBuilder(
              future: _data,
              builder: (context, snapshot) {
                if (!snapshot.hasData) {
                  return const Center(child: CircularProgressIndicator());
                }
                final (messages, read) = snapshot.data!;
                final shown = [
                  for (final message in messages)
                    if (message.folder(me) == _folder) message,
                ];
                if (shown.isEmpty) {
                  return Center(
                    child: Text(switch (_folder) {
                      MailFolder.inbox => 'No messages to you yet.',
                      MailFolder.groups => 'No group messages yet.',
                      MailFolder.sent => 'Nothing sent yet.',
                    }),
                  );
                }
                return ListView.separated(
                  padding: const EdgeInsets.only(bottom: 88),
                  itemCount: shown.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (context, index) {
                    final message = shown[index];
                    final unread =
                        _folder != MailFolder.sent &&
                        !read.contains(message.rowId);
                    final entry = message.entry;
                    final who = _folder == MailFolder.sent
                        ? 'To ${entry.target}'
                        : entry.target.startsWith('@')
                        ? '${entry.sender} → ${entry.target}'
                        : entry.sender;
                    return ListTile(
                      leading: Icon(
                        unread ? Icons.mark_email_unread : Icons.mail_outline,
                        color: unread
                            ? Theme.of(context).colorScheme.primary
                            : null,
                      ),
                      title: Text(
                        who,
                        style: TextStyle(
                          fontWeight: unread ? FontWeight.bold : null,
                        ),
                      ),
                      subtitle: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          ChannelBadge(entry),
                          const SizedBox(height: 2),
                          Text(
                            message.text,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                      trailing: Text(
                        _stamp(entry.time),
                        style: Theme.of(context).textTheme.labelSmall,
                      ),
                      onTap: () => _open(message),
                    );
                  },
                );
              },
            ),
          ),
        ],
      );
      if (widget.embedded) return body;
      return Scaffold(
        appBar: AppBar(title: const Text('Messages')),
        floatingActionButton: FloatingActionButton.extended(
          onPressed: _compose,
          icon: const Icon(Icons.edit_outlined),
          label: const Text('New message'),
        ),
        body: body,
      );
    },
  );
}

class MailDetailScreen extends StatefulWidget {
  const MailDetailScreen({
    super.key,
    required this.session,
    required this.message,
  });
  final StationSession session;
  final MailMessage message;

  @override
  State<MailDetailScreen> createState() => _MailDetailScreenState();
}

class _MailDetailScreenState extends State<MailDetailScreen> {
  @override
  void initState() {
    super.initState();
    unawaited(widget.session.log.markMailRead([widget.message.rowId]));
  }

  @override
  Widget build(BuildContext context) {
    final message = widget.message;
    final entry = message.entry;
    final me = widget.session.effectiveCallsign;
    final mine = message.sentBy(me);
    return Scaffold(
      appBar: AppBar(title: const Text('Message')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
        children: [
          Text(
            '${entry.sender} → ${entry.target}',
            style: Theme.of(context).textTheme.headlineSmall,
          ),
          const SizedBox(height: 6),
          Align(alignment: Alignment.centerLeft, child: ChannelBadge(entry)),
          const SizedBox(height: 6),
          Text(
            [
              _stamp(entry.time),
              entry.direction.label,
              entry.source.label,
              if (entry.snr != null && !DisplayPrefs.hideSnr.value)
                '${entry.snr} dB',
              if (message.messageId.isNotEmpty) 'ID ${message.messageId}',
            ].join(' · '),
          ),
          const SizedBox(height: 20),
          SelectableText(
            message.text,
            style: Theme.of(context).textTheme.bodyLarge,
          ),
          BrevityDecodedView(text: message.text),
          const SizedBox(height: 24),
          if (!mine)
            FilledButton.icon(
              onPressed: () async {
                final result = await Navigator.push<String>(
                  context,
                  MaterialPageRoute(
                    builder: (_) => MailComposeScreen(
                      session: widget.session,
                      target: entry.sender,
                      text: '',
                      replyTo: channelOf(entry),
                    ),
                  ),
                );
                if (!context.mounted || result == null) return;
                Navigator.pop(context);
                ScaffoldMessenger.of(context)
                    .showSnackBar(SnackBar(content: Text(result)));
              },
              icon: const Icon(Icons.reply),
              label: Text('Reply to ${entry.sender}'),
            ),
          if (!mine) ...[
            const SizedBox(height: 16),
            ModerationActions(entry: entry, me: me),
          ],
        ],
      ),
    );
  }
}

enum MailDelivery { radio, both, internet }

/// A reply goes back the way the message arrived; a new message goes by radio.
MailDelivery replyDelivery(Channel? received) => switch (received) {
  Channel.internet => MailDelivery.internet,
  Channel.both => MailDelivery.both,
  _ => MailDelivery.radio,
};

class MailComposeScreen extends StatefulWidget {
  const MailComposeScreen({
    super.key,
    required this.session,
    this.target = '',
    this.text = '',
    this.replyTo,
  });
  final StationSession session;
  final String target, text;

  /// How the message being answered arrived; null for a new message.
  final Channel? replyTo;

  @override
  State<MailComposeScreen> createState() => _MailComposeScreenState();
}

class _MailComposeScreenState extends State<MailComposeScreen> {
  final _form = GlobalKey<FormState>();
  late final _target = TextEditingController(text: widget.target);
  late final _text = TextEditingController(text: widget.text);
  bool _busy = false;
  String? _error;
  MailDelivery? _lastDelivery;

  @override
  void initState() {
    super.initState();
    // A new message starts with the way the last one went. A reply starts with
    // the channel it arrived on.
    LastUsed.get('mail_delivery').then((last) {
      final saved = MailDelivery.values.where((v) => v.name == last);
      if (mounted && saved.isNotEmpty) {
        setState(() => _lastDelivery = saved.first);
      }
    });
    if (widget.target.isEmpty) {
      LastUsed.get('mail_target').then((last) {
        if (mounted && _target.text.isEmpty) {
          setState(() => _target.text = last);
        }
      });
    }
  }

  @override
  void dispose() {
    _target.dispose();
    _text.dispose();
    super.dispose();
  }

  Future<void> _send(MailDelivery delivery) async {
    if (_busy || !_form.currentState!.validate()) return;
    final session = widget.session;
    final sender = session.effectiveCallsign;
    final target = _target.text.trim().toUpperCase();
    unawaited(LastUsed.set('mail_target', target));
    unawaited(LastUsed.set('mail_delivery', delivery.name));
    final direct = !target.startsWith('@');
    final internetOnly = delivery == MailDelivery.internet;
    final radio = !internetOnly;
    // Radio traffic is upper case, as on the desktop.
    final text = radio ? _text.text.toUpperCase() : _text.text;
    final now = DateTime.now().toUtc();
    final id = StatRep.reportId(now);
    final body = mailBody(id, text, internet: internetOnly);
    final wire = '$sender: $target $body';
    final payload = '$target $body';

    TrafficEntry entry(Direction direction) => TrafficEntry(
      time: now,
      kind: TrafficKind.message,
      direction: direction,
      source: radio ? TrafficSource.js8 : TrafficSource.backbone,
      sender: sender,
      target: target,
      body: body,
      raw: wire,
    );

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(switch (delivery) {
          MailDelivery.radio => 'Send via radio?',
          MailDelivery.both => 'Send by radio and online?',
          MailDelivery.internet => 'Send online?',
        }),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (!radio || delivery == MailDelivery.both)
                const Padding(
                  padding: EdgeInsets.only(bottom: 12),
                  child: Text(
                    'Your callsign and message will be sent to commstat.app.',
                  ),
                ),
              SelectableText(radio ? payload : wire),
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
            child: const Text('Send'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() {
      _busy = true;
      _error = null;
    });
    int? pendingId;
    String? onlineFailure;
    try {
      if (internetOnly) {
        if (!session.operator.backbone || !isOperatorCallsign(sender)) {
          throw StateError(
            'Enable the backbone and set a valid operator callsign.',
          );
        }
        final pending = entry(Direction.uncertain);
        final id = pendingId = await session.add(pending);
        final int serverId;
        try {
          serverId = await session.publishToBackbone(pending, direct: direct);
        } on StateError {
          await session.remove(id);
          pendingId = null;
          rethrow;
        }
        await session.markPublished(
          id,
          serverId,
          stream: BackboneStream.messages,
        );
      } else {
        await session.client.submitReport(payload, sender, () async {
          pendingId = await session.add(entry(Direction.uncertain));
        });
        await session.markSubmitted(pendingId!);
        if (delivery == MailDelivery.both) {
          try {
            final serverId = await session.publishToBackbone(
              entry(Direction.uncertain),
              direct: direct,
            );
            await session.markPublished(
              pendingId!,
              serverId,
              stream: BackboneStream.messages,
            );
          } catch (error) {
            onlineFailure = error is StateError
                ? error.message.toString()
                : 'Check the connection and send again if needed.';
          }
        }
      }
      if (!mounted) return;
      Navigator.pop(context, switch (delivery) {
        MailDelivery.radio => 'Message submitted to JS8Call',
        MailDelivery.internet => 'Message sent online',
        MailDelivery.both =>
          onlineFailure == null
              ? 'Sent by radio and online'
              : 'Sent by radio. Online failed: $onlineFailure',
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error is StateError
            ? error.message.toString()
            : pendingId != null
            ? 'Submission unconfirmed. Check before trying again.'
            : 'Could not send. Check the connection.';
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.session,
    builder: (context, _) {
      final session = widget.session;
      final connected = session.client.state == LinkState.online;
      final haveCallsign = isOperatorCallsign(session.effectiveCallsign);
      final online = session.operator.backbone && haveCallsign;
      final available = {
        MailDelivery.radio: connected && haveCallsign,
        if (online) MailDelivery.both: connected,
        if (online) MailDelivery.internet: true,
      };
      final wanted = widget.replyTo != null
          ? replyDelivery(widget.replyTo)
          : _lastDelivery ?? MailDelivery.radio;
      final preferred = available.containsKey(wanted)
          ? wanted
          : MailDelivery.radio;
      Widget sendButton(MailDelivery delivery) {
        final onPressed = _busy || !available[delivery]!
            ? null
            : () => _send(delivery);
        final icon = Icon(switch (delivery) {
          MailDelivery.radio => Icons.cell_tower,
          MailDelivery.both => Icons.sync_alt,
          MailDelivery.internet => Icons.cloud_upload_outlined,
        });
        final label = Text(switch (delivery) {
          MailDelivery.radio => 'Review and send by radio',
          MailDelivery.both => 'Review and send radio + online',
          MailDelivery.internet => 'Review and send online',
        });
        return delivery == preferred
            ? FilledButton.icon(
                onPressed: onPressed,
                icon: icon,
                label: label,
              )
            : OutlinedButton.icon(
                onPressed: onPressed,
                icon: icon,
                label: label,
              );
      }
      return Scaffold(
        appBar: AppBar(title: const Text('New message')),
        body: Form(
          key: _form,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                DestinationField(
                  controller: _target,
                  label: 'To',
                  hint: 'N0CALL or @GROUP',
                  enabled: !_busy,
                  onChanged: (_) => setState(() {}),
                  validator: (value) => validateMailTarget(value ?? ''),
                ),
                const SizedBox(height: 10),
                TextFormField(
                  controller: _text,
                  enabled: !_busy,
                  minLines: 5,
                  maxLines: 10,
                  decoration: const InputDecoration(labelText: 'Message'),
                  validator: (value) => validateMailText(value ?? ''),
                ),
                const SizedBox(height: 16),
                if (_busy) const LinearProgressIndicator(),
                if (_error case final error?)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text(
                      error,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ),
                if (!haveCallsign)
                  const Padding(
                    padding: EdgeInsets.only(bottom: 8),
                    child: Text(
                      'Connect to JS8Call or set your callsign to send.',
                    ),
                  ),
                sendButton(preferred),
                for (final delivery in available.keys)
                  if (delivery != preferred) sendButton(delivery),
                if (!connected)
                  const Padding(
                    padding: EdgeInsets.only(top: 8),
                    child: Text(
                      'Connect to JS8Call to send by radio.',
                      textAlign: TextAlign.center,
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
    },
  );
}
