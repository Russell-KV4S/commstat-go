import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import 'backbone.dart';
import 'js8_client.dart';
import 'mail_message.dart';
import 'operator_options.dart';
import 'rfi_watch_floor.dart';
import 'saved_groups.dart';
import 'station_session.dart';
import 'statrep.dart';
import 'traffic.dart';

String _utcFull(DateTime time) =>
    time.toUtc().toIso8601String().substring(0, 19).replaceFirst('T', ' ');

String _utcShort(DateTime time) =>
    time.toUtc().toIso8601String().substring(5, 16).replaceFirst('T', ' ');

String _utcDate(DateTime date) =>
    date.toUtc().toIso8601String().substring(0, 10);

Color _statusColor(RfiStatus status) => switch (status) {
  RfiStatus.newRfi => const Color(0xffc62828),
  RfiStatus.inProcess => const Color(0xffef6c00),
  RfiStatus.answered => const Color(0xff2e7d32),
  RfiStatus.closed => const Color(0xff607d8b),
};

class RfiWatchFloorScreen extends StatefulWidget {
  const RfiWatchFloorScreen({super.key, required this.session});
  final StationSession session;

  @override
  State<RfiWatchFloorScreen> createState() => _RfiWatchFloorScreenState();
}

class _RfiWatchFloorScreenState extends State<RfiWatchFloorScreen> {
  List<(int, int?, TrafficEntry)> _messages = const [];
  List<WatcherMember> _roster = const [];
  String _watcherGroup = '@WATCHER';
  DateTime? _fromDateUtc;
  DateTime? _toDateUtc;
  int _noticeWindowHours = 24;
  RfiStatusFilter _statusFilter = RfiStatusFilter.all;
  bool _showFilters = false;
  bool _loading = true;
  bool _sending = false;
  final _fromFilter = TextEditingController();
  final _targetFilter = TextEditingController();
  final _gidFilter = TextEditingController();
  final _rfiIdFilter = TextEditingController();
  final _msgFilter = TextEditingController();
  late final StreamSubscription<void> _updates;
  Timer? _debounce;

  @override
  void initState() {
    super.initState();
    unawaited(_init());
    _updates = widget.session.changes.listen((_) {
      _debounce ??= Timer(const Duration(milliseconds: 250), () {
        _debounce = null;
        if (mounted) unawaited(_reloadMessages());
      });
    });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    unawaited(_updates.cancel());
    _fromFilter.dispose();
    _targetFilter.dispose();
    _gidFilter.dispose();
    _rfiIdFilter.dispose();
    _msgFilter.dispose();
    super.dispose();
  }

  Future<void> _init() async {
    final roster = await WatchFloorPrefs.loadRoster();
    final group = await WatchFloorPrefs.loadWatcherGroup();
    final fromDate = await WatchFloorPrefs.loadFromDate();
    final noticeHours = await WatchFloorPrefs.loadNoticeWindowHours();
    final messages = await widget.session.log.messageTraffic(limit: 1000);
    if (!mounted) return;
    setState(() {
      _roster = roster;
      _watcherGroup = group;
      _fromDateUtc = fromDate;
      _noticeWindowHours = noticeHours;
      _messages = messages;
      _loading = false;
    });
  }

  Future<void> _reloadMessages() async {
    final messages = await widget.session.log.messageTraffic(limit: 1000);
    if (mounted) setState(() => _messages = messages);
  }

  Future<void> _refreshDb() async {
    setState(() => _loading = true);
    try {
      if (widget.session.operator.backbone) {
        await widget.session.syncBackbone();
      }
      await _reloadMessages();
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Map<String, WatcherMember> get _rosterMap => {
    for (final m in _roster) baseCallsign(m.callsign): m,
  };

  List<RfiItem> get _allRfiItems => [
    for (final (rowId, gid, entry) in _messages)
      ?RfiItem.from(rowId, gid, entry),
  ];

  RfiFilter get _activeFilter => RfiFilter(
    status: _statusFilter,
    fromDateUtc: _fromDateUtc,
    toDateUtc: _toDateUtc,
    from: _fromFilter.text,
    target: _targetFilter.text,
    gid: _gidFilter.text,
    rfiId: _rfiIdFilter.text,
    message: _msgFilter.text,
  );

  Future<void> _pickDate({required bool isFrom}) async {
    final initial =
        (isFrom ? _fromDateUtc : _toDateUtc) ?? DateTime.now().toUtc();
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime.utc(2020),
      lastDate: DateTime.utc(2035),
      helpText: isFrom ? 'From UTC date' : 'To UTC date',
    );
    if (picked == null || !mounted) return;
    final utc = DateTime.utc(picked.year, picked.month, picked.day);
    setState(() {
      if (isFrom) {
        _fromDateUtc = utc;
      } else {
        _toDateUtc = utc;
      }
    });
    if (isFrom) unawaited(WatchFloorPrefs.saveFromDate(utc));
  }

  void _clearDates() {
    setState(() {
      _fromDateUtc = null;
      _toDateUtc = null;
    });
    unawaited(WatchFloorPrefs.saveFromDate(null));
  }

  Future<void> _sendRfi({
    required String group,
    required String text,
    String? replyTag,
  }) async {
    final session = widget.session;
    final sender = session.effectiveCallsign;
    if (!session.operator.backbone || !isOperatorCallsign(sender)) {
      _snack(
        'Enable CommStat backbone and set your callsign in Notifications and backbone.',
      );
      return;
    }
    final isReply = replyTag != null;
    final now = DateTime.now().toUtc();
    final msgId = StatRep.reportId(now);
    final body = isReply
        ? rfiReplyBody(msgId, replyTag, text)
        : rfiRequestBody(msgId, text);
    final wire = '$sender: $group $body';

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(isReply ? 'Send RFI Reply?' : 'Create RFI?'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Padding(
                padding: EdgeInsets.only(bottom: 10),
                child: Text(
                  'RFIs are sent via the CommStat Internet backbone (commstat.app).',
                ),
              ),
              SelectableText(wire),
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
            child: const Text('Transmit'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _sending = true);
    int? pendingId;
    try {
      final pending = TrafficEntry(
        time: now,
        kind: TrafficKind.message,
        direction: Direction.uncertain,
        source: TrafficSource.backbone,
        sender: sender,
        target: group,
        body: body,
        raw: wire,
      );
      pendingId = await session.add(pending);
      final int serverId;
      try {
        serverId = await session.publishToBackbone(pending, direct: false);
      } on StateError {
        await session.remove(pendingId);
        pendingId = null;
        rethrow;
      }
      // For a new RFI request, prefix with the server-assigned Global ID
      // matching desktop CommStat (`rfi.py`).
      if (!isReply) {
        final taggedBody = rfiRequestBody(msgId, 'RFI $serverId - $text');
        final taggedWire = '$sender: $group $taggedBody';
        await session.remove(pendingId);
        pendingId = await session.add(
          TrafficEntry(
            time: now,
            kind: TrafficKind.message,
            direction: Direction.published,
            source: TrafficSource.backbone,
            sender: sender,
            target: group,
            body: taggedBody,
            raw: taggedWire,
          ),
        );
      }
      await session.markPublished(
        pendingId,
        serverId,
        stream: BackboneStream.messages,
      );
      await _reloadMessages();
      _snack(isReply ? 'RFI reply sent (GID $serverId)' : 'RFI created (GID $serverId)');
    } catch (error) {
      _snack(
        error is StateError
            ? error.message.toString()
            : 'Could not send to the CommStat backbone.',
      );
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _sendWatcherMessage({
    required String text,
    required String title,
  }) async {
    final session = widget.session;
    final sender = session.effectiveCallsign;
    final group = _watcherGroup.trim().toUpperCase();
    if (!isOperatorCallsign(sender)) {
      _snack('Connect to JS8Call or set your callsign first.');
      return;
    }
    if (validateRfiGroup(group) != null) {
      _snack('Set a valid Watcher @GROUP in Roster & Settings first.');
      return;
    }
    final useInternet = session.operator.backbone;
    final useRadio = !useInternet && session.client.state == LinkState.online;
    if (!useInternet && !useRadio) {
      _snack('Enable CommStat backbone or connect to JS8Call to send.');
      return;
    }

    final now = DateTime.now().toUtc();
    final msgId = StatRep.reportId(now);
    final body = mailBody(
      msgId,
      useRadio ? text.toUpperCase() : text,
      internet: useInternet,
    );
    final wire = '$sender: $group $body';
    final payload = '$group $body';

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                useInternet
                    ? 'Send to $group via CommStat backbone:'
                    : 'Send to $group via JS8Call radio:',
              ),
              const SizedBox(height: 8),
              SelectableText(useInternet ? wire : payload),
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

    setState(() => _sending = true);
    try {
      final entry = TrafficEntry(
        time: now,
        kind: TrafficKind.message,
        direction: Direction.uncertain,
        source: useInternet ? TrafficSource.backbone : TrafficSource.js8,
        sender: sender,
        target: group,
        body: body,
        raw: wire,
      );
      if (useInternet) {
        final id = await session.add(entry);
        try {
          final serverId = await session.publishToBackbone(entry);
          await session.markPublished(
            id,
            serverId,
            stream: BackboneStream.messages,
          );
        } on StateError {
          await session.remove(id);
          rethrow;
        }
      } else {
        late int pendingId;
        await session.client.submitReport(payload, sender, () async {
          pendingId = await session.add(entry);
        });
        await session.markSubmitted(pendingId);
      }
      await _reloadMessages();
      _snack('$title sent to $group');
    } catch (error) {
      _snack(
        error is StateError
            ? error.message.toString()
            : 'Could not send message.',
      );
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _openCreateRfi() async {
    final result = await showDialog<({String group, String text})>(
      context: context,
      builder: (_) => const _RfiComposeDialog(title: 'Create RFI'),
    );
    if (result == null || !mounted) return;
    await _sendRfi(group: result.group, text: result.text);
  }

  Future<void> _openWatcherNotice() async {
    final text = await showDialog<String>(
      context: context,
      builder: (_) => _NoticeComposeDialog(group: _watcherGroup),
    );
    if (text == null || !mounted) return;
    await _sendWatcherMessage(text: text, title: 'Watcher Notice');
  }

  Future<void> _openThread(RfiThread thread) async {
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => RfiThreadDetailScreen(
          thread: thread,
          myCallsign: widget.session.effectiveCallsign,
          onClaim: () => _sendRfi(
            group: thread.target,
            text: rfiClaimText,
            replyTag: thread.replyTag,
          ),
          onAnswer: () async {
            final reply = await showDialog<({String group, String text})>(
              context: context,
              builder: (_) => _RfiComposeDialog(
                title: 'Answer ${thread.replyTag}',
                lockedGroup: thread.target,
                quotedText: thread.root?.text,
              ),
            );
            if (reply != null && mounted) {
              await _sendRfi(
                group: thread.target,
                text: reply.text,
                replyTag: thread.replyTag,
              );
            }
          },
          onClose: () => _sendRfi(
            group: thread.target,
            text: rfiCloseText,
            replyTag: thread.replyTag,
          ),
          onSaveToTx: () async {
            await RfiTxFile.appendThread(thread);
            _snack('Added ${thread.replyTag} to TX file');
          },
        ),
      ),
    );
    if (mounted) unawaited(_reloadMessages());
  }

  Future<void> _openRoster() async {
    final updated = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => _RosterScreen(
          initialRoster: _roster,
          initialGroup: _watcherGroup,
          myCallsign: widget.session.effectiveCallsign,
        ),
      ),
    );
    if (updated == true && mounted) {
      final roster = await WatchFloorPrefs.loadRoster();
      final group = await WatchFloorPrefs.loadWatcherGroup();
      if (mounted) {
        setState(() {
          _roster = roster;
          _watcherGroup = group;
        });
      }
    }
  }

  void _openActivityReport() {
    Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => _ActivityReportScreen(
          loadItems: () async {
            final msgs = await widget.session.log.messageTraffic(limit: 1500);
            return [
              for (final (rowId, gid, entry) in msgs)
                ?RfiItem.from(rowId, gid, entry),
            ];
          },
          roster: _roster,
          initialFrom: _fromDateUtc,
          initialTo: _toDateUtc,
        ),
      ),
    );
  }

  void _openTxFile() {
    Navigator.push<void>(
      context,
      MaterialPageRoute(builder: (_) => const _TxFileScreen()),
    );
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final allThreads = buildRfiThreads(_allRfiItems);
    final filter = _activeFilter;
    final dateThreads = [
      for (final t in allThreads)
        if (filter.matchesDate(t)) t,
    ];
    final counts = countRfiStatuses(dateThreads);
    final shownThreads = [
      for (final t in dateThreads)
        if (filter.matchesStatus(t) && filter.matchesColumns(t)) t,
    ];

    final now = DateTime.now().toUtc();
    final presence = computePresence(_messages, now: now);
    final reminder = needsCheckInReminder(
      presence.onWatch,
      widget.session.effectiveCallsign,
      now,
    );
    final notices = extractWatcherNotices(
      _messages,
      window: _noticeWindowHours == 0
          ? null
          : Duration(hours: _noticeWindowHours),
      now: now,
    );

    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('RFI Watch Floor'),
          actions: [
            IconButton(
              tooltip: 'Refresh DB & sync',
              onPressed: _loading || _sending ? null : _refreshDb,
              icon: const Icon(Icons.refresh),
            ),
            IconButton(
              tooltip: 'Activity Report',
              onPressed: _openActivityReport,
              icon: const Icon(Icons.assessment_outlined),
            ),
            IconButton(
              tooltip: 'TX File',
              onPressed: _openTxFile,
              icon: const Icon(Icons.description_outlined),
            ),
            IconButton(
              tooltip: 'Roster & settings',
              onPressed: _openRoster,
              icon: const Icon(Icons.people_outline),
            ),
          ],
          bottom: TabBar(
            tabs: [
              Tab(text: 'RFIs (${counts.notClosedCount})'),
              Tab(text: 'Presence (${presence.onWatch.length})'),
            ],
          ),
        ),
        body: Column(
          children: [
            if (_loading || _sending) const LinearProgressIndicator(),
            Expanded(
              child: TabBarView(
                children: [
                  _buildRfiTab(shownThreads, counts),
                  _buildPresenceTab(presence, reminder, notices, now),
                ],
              ),
            ),
          ],
        ),
        floatingActionButton: FloatingActionButton.extended(
          onPressed: _sending ? null : _openCreateRfi,
          icon: const Icon(Icons.add_comment_outlined),
          label: const Text('Create RFI'),
        ),
      ),
    );
  }

  Widget _buildRfiTab(
    List<RfiThread> threads,
    ({int newCount, int inProcessCount, int notClosedCount, int closedCount})
    counts,
  ) {
    Widget statusChip(
      RfiStatusFilter target,
      String label,
      int count,
      Color tone,
    ) {
      final selected = _statusFilter == target;
      return FilterChip(
        label: Text('$label ($count)'),
        selected: selected,
        selectedColor: tone.withValues(alpha: 0.25),
        side: BorderSide(color: tone),
        onSelected: (_) => setState(
          () => _statusFilter = selected ? RfiStatusFilter.all : target,
        ),
      );
    }

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
          child: Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              statusChip(
                RfiStatusFilter.newRfi,
                'New',
                counts.newCount,
                _statusColor(RfiStatus.newRfi),
              ),
              statusChip(
                RfiStatusFilter.inProcess,
                'In Process',
                counts.inProcessCount,
                _statusColor(RfiStatus.inProcess),
              ),
              statusChip(
                RfiStatusFilter.notClosed,
                'Not Closed',
                counts.notClosedCount,
                _statusColor(RfiStatus.answered),
              ),
              statusChip(
                RfiStatusFilter.closed,
                'Closed',
                counts.closedCount,
                _statusColor(RfiStatus.closed),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
          child: Row(
            children: [
              ActionChip(
                avatar: const Icon(Icons.date_range, size: 16),
                label: Text(
                  _fromDateUtc == null ? 'From UTC' : _utcDate(_fromDateUtc!),
                ),
                onPressed: () => _pickDate(isFrom: true),
              ),
              const SizedBox(width: 6),
              ActionChip(
                avatar: const Icon(Icons.event, size: 16),
                label: Text(
                  _toDateUtc == null ? 'To UTC' : _utcDate(_toDateUtc!),
                ),
                onPressed: () => _pickDate(isFrom: false),
              ),
              if (_fromDateUtc != null || _toDateUtc != null)
                IconButton(
                  tooltip: 'Clear dates',
                  icon: const Icon(Icons.clear, size: 18),
                  onPressed: _clearDates,
                ),
              const Spacer(),
              TextButton.icon(
                onPressed: () => setState(() => _showFilters = !_showFilters),
                icon: Icon(
                  _showFilters ? Icons.filter_list_off : Icons.filter_list,
                  size: 18,
                ),
                label: const Text('Filters'),
              ),
            ],
          ),
        ),
        if (_showFilters)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
            child: Column(
              children: [
                Row(
                  children: [
                    Expanded(child: _filterField(_fromFilter, 'From')),
                    const SizedBox(width: 8),
                    Expanded(child: _filterField(_targetFilter, 'Target')),
                    const SizedBox(width: 8),
                    Expanded(child: _filterField(_gidFilter, 'GID')),
                  ],
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    Expanded(child: _filterField(_rfiIdFilter, 'RFI / Reply')),
                    const SizedBox(width: 8),
                    Expanded(
                      flex: 2,
                      child: _filterField(
                        _msgFilter,
                        'Message (max 25)',
                        maxLength: 25,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        Expanded(
          child: threads.isEmpty
              ? const Center(
                  child: Padding(
                    padding: EdgeInsets.all(24),
                    child: Text(
                      'No matching RFIs. Pull from the CommStat backbone or tap Create RFI.',
                      textAlign: TextAlign.center,
                    ),
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(12, 4, 12, 88),
                  itemCount: threads.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (context, index) => _threadCard(threads[index]),
                ),
        ),
      ],
    );
  }

  Widget _filterField(
    TextEditingController controller,
    String label, {
    int? maxLength,
  }) => TextField(
    controller: controller,
    maxLength: maxLength,
    decoration: InputDecoration(
      labelText: label,
      isDense: true,
      counterText: '',
    ),
    onChanged: (_) => setState(() {}),
  );

  Widget _threadCard(RfiThread thread) {
    final tone = _statusColor(thread.status);
    final theme = Theme.of(context);
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _openThread(thread),
        child: Container(
          decoration: BoxDecoration(
            border: Border(left: BorderSide(color: tone, width: 5)),
          ),
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: tone.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      thread.status.label,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: tone,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      [
                        thread.replyTag,
                        if (thread.target.isNotEmpty) thread.target,
                        if (thread.originator.isNotEmpty) thread.originator,
                      ].join(' · '),
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  Text(
                    _utcShort(thread.latestTime),
                    style: theme.textTheme.labelSmall,
                  ),
                ],
              ),
              if (thread.root != null) ...[
                const SizedBox(height: 6),
                Text(
                  thread.root!.text,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
              if (thread.unclaimed)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    'RFI not Claimed',
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontStyle: FontStyle.italic,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              for (final reply in thread.replies.take(3)) ...[
                const SizedBox(height: 4),
                Text(
                  '**Reply ${reply.entry.sender} (${thread.idLabelFor(reply)}): ${reply.text}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: reply.isClose
                        ? const Color(0xff2e7d32)
                        : reply.isClaim
                        ? const Color(0xffef6c00)
                        : theme.colorScheme.onSurfaceVariant,
                    fontWeight: reply.isClose || reply.isClaim
                        ? FontWeight.w600
                        : null,
                  ),
                ),
              ],
              if (thread.replies.length > 3)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(
                    '+ ${thread.replies.length - 3} more replies',
                    style: theme.textTheme.labelSmall,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildPresenceTab(
    ({List<PresenceEntry> onWatch, List<PresenceEntry> signedOut}) presence,
    bool reminder,
    List<WatcherNotice> notices,
    DateTime now,
  ) {
    final roster = _rosterMap;
    final theme = Theme.of(context);

    Widget presenceTile(PresenceEntry entry) {
      final member = roster[baseCallsign(entry.callsign)];
      return ListTile(
        dense: true,
        leading: Icon(
          member != null ? Icons.star : Icons.person_outline,
          size: 18,
          color: member != null ? theme.colorScheme.primary : null,
        ),
        title: Text(
          member != null && member.name.isNotEmpty
              ? '${entry.callsign} · ${member.name}'
              : entry.callsign,
        ),
        trailing: Text(
          entry.formatElapsed(now),
          style: theme.textTheme.labelMedium?.copyWith(fontFamily: 'monospace'),
        ),
      );
    }

    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 88),
      children: [
        if (reminder)
          Card(
            color: theme.colorScheme.errorContainer,
            child: ListTile(
              leading: Icon(
                Icons.timer_outlined,
                color: theme.colorScheme.onErrorContainer,
              ),
              title: Text(
                'On Watch expiring soon',
                style: TextStyle(
                  color: theme.colorScheme.onErrorContainer,
                  fontWeight: FontWeight.bold,
                ),
              ),
              subtitle: Text(
                'You are between 7 and 8 hours since your last Check In.',
                style: TextStyle(color: theme.colorScheme.onErrorContainer),
              ),
              trailing: FilledButton(
                onPressed: _sending
                    ? null
                    : () => _sendWatcherMessage(
                        text: wfCheckInText,
                        title: 'Check In',
                      ),
                child: const Text('Check In'),
              ),
            ),
          ),
        Row(
          children: [
            Expanded(
              child: FilledButton.icon(
                onPressed: _sending
                    ? null
                    : () => _sendWatcherMessage(
                        text: wfCheckInText,
                        title: 'Check In',
                      ),
                icon: const Icon(Icons.login),
                label: const Text('Check In'),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _sending
                    ? null
                    : () => _sendWatcherMessage(
                        text: wfCheckOutText,
                        title: 'Check Out',
                      ),
                icon: const Icon(Icons.logout),
                label: const Text('Check Out'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text('Watcher Notices', style: theme.textTheme.titleMedium),
                    const Spacer(),
                    DropdownButton<int>(
                      value: _noticeWindowHours,
                      isDense: true,
                      underline: const SizedBox.shrink(),
                      items: const [
                        DropdownMenuItem(value: 24, child: Text('Last 24h')),
                        DropdownMenuItem(value: 48, child: Text('Last 48h')),
                        DropdownMenuItem(value: 168, child: Text('Last 7d')),
                        DropdownMenuItem(value: 0, child: Text('All')),
                      ],
                      onChanged: (value) {
                        if (value == null) return;
                        setState(() => _noticeWindowHours = value);
                        unawaited(WatchFloorPrefs.saveNoticeWindowHours(value));
                      },
                    ),
                    const SizedBox(width: 8),
                    FilledButton.tonal(
                      onPressed: _sending ? null : _openWatcherNotice,
                      child: const Text('New'),
                    ),
                  ],
                ),
                if (notices.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 8),
                    child: Text('No Watcher Notices in this window.'),
                  )
                else
                  for (final notice in notices)
                    ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        '${notice.sender} · ${_utcShort(notice.time)}',
                        style: theme.textTheme.labelMedium,
                      ),
                      subtitle: Text(
                        notice.text,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      onTap: () => showDialog<void>(
                        context: context,
                        builder: (context) => AlertDialog(
                          title: Text('Notice from ${notice.sender}'),
                          content: SingleChildScrollView(
                            child: SelectableText(
                              '${_utcFull(notice.time)} UTC · ${notice.target}\n\n${notice.text}',
                            ),
                          ),
                          actions: [
                            TextButton(
                              onPressed: () => Navigator.pop(context),
                              child: const Text('Close'),
                            ),
                          ],
                        ),
                      ),
                    ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                child: Text(
                  'On Watch (${presence.onWatch.length})',
                  style: theme.textTheme.titleMedium,
                ),
              ),
              if (presence.onWatch.isEmpty)
                const Padding(
                  padding: EdgeInsets.fromLTRB(16, 4, 16, 12),
                  child: Text('No Watchers currently On Watch (8-hour window).'),
                )
              else
                for (final entry in presence.onWatch) presenceTile(entry),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                child: Text(
                  'Signed Out (${presence.signedOut.length})',
                  style: theme.textTheme.titleMedium,
                ),
              ),
              if (presence.signedOut.isEmpty)
                const Padding(
                  padding: EdgeInsets.fromLTRB(16, 4, 16, 12),
                  child: Text('No recent sign-outs.'),
                )
              else
                for (final entry in presence.signedOut) presenceTile(entry),
            ],
          ),
        ),
      ],
    );
  }
}

// ---- Full RFI Thread Detail Screen ------------------------------------------

class RfiThreadDetailScreen extends StatelessWidget {
  const RfiThreadDetailScreen({
    super.key,
    required this.thread,
    required this.myCallsign,
    required this.onClaim,
    required this.onAnswer,
    required this.onClose,
    required this.onSaveToTx,
  });

  final RfiThread thread;
  final String myCallsign;
  final Future<void> Function() onClaim, onAnswer, onClose, onSaveToTx;

  static final _urlPattern = RegExp(r'https?://[^\s<>"]+');

  TextSpan _highlightText(BuildContext context, String text) {
    final baseStyle = Theme.of(context).textTheme.bodyMedium;
    final spans = <InlineSpan>[];
    final combined = RegExp(
      r'(Closed\*|https?://[^\s<>"]+|\b(?:i\s+got\s+this|got\s+this|claiming(?:\s+this)?|claimed)\b)',
      caseSensitive: false,
    );
    var cursor = 0;
    for (final match in combined.allMatches(text)) {
      if (match.start > cursor) {
        spans.add(
          TextSpan(
            text: text.substring(cursor, match.start),
            style: baseStyle,
          ),
        );
      }
      final token = match[0]!;
      if (token == rfiCloseText) {
        spans.add(
          TextSpan(
            text: token,
            style: baseStyle?.copyWith(
              color: const Color(0xff2e7d32),
              fontWeight: FontWeight.bold,
            ),
          ),
        );
      } else if (_urlPattern.hasMatch(token)) {
        spans.add(
          TextSpan(
            text: token,
            style: baseStyle?.copyWith(
              color: Theme.of(context).colorScheme.primary,
              decoration: TextDecoration.underline,
            ),
            recognizer: TapGestureRecognizer()
              ..onTap = () {
                final uri = Uri.tryParse(token);
                if (uri != null) {
                  unawaited(
                    launchUrl(uri, mode: LaunchMode.externalApplication),
                  );
                }
              },
          ),
        );
      } else {
        spans.add(
          TextSpan(
            text: token,
            style: baseStyle?.copyWith(
              color: const Color(0xffef6c00),
              fontWeight: FontWeight.bold,
            ),
          ),
        );
      }
      cursor = match.end;
    }
    if (cursor < text.length) {
      spans.add(TextSpan(text: text.substring(cursor), style: baseStyle));
    }
    return TextSpan(children: spans);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final items = thread.allItems;
    final copyText = [
      for (final item in items)
        '${item.entry.sender} | ${item.entry.target} | ${_utcFull(item.entry.time)} UTC\n${item.text}',
    ].join('\n\n---\n\n');

    return Scaffold(
      appBar: AppBar(
        title: Text('${thread.replyTag} · ${thread.status.label}'),
        actions: [
          IconButton(
            tooltip: 'Copy thread',
            icon: const Icon(Icons.copy),
            onPressed: () {
              unawaited(Clipboard.setData(ClipboardData(text: copyText)));
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('Copied RFI thread to clipboard')),
              );
            },
          ),
        ],
      ),
      body: ListView.separated(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        itemCount: items.length,
        separatorBuilder: (_, _) => const Divider(height: 20),
        itemBuilder: (context, index) {
          final item = items[index];
          final header = [
            item.entry.sender,
            item.entry.target,
            '${_utcFull(item.entry.time)} UTC',
            if (item.msgId.isNotEmpty)
              item.kind == RfiKind.request
                  ? 'Orig ID: ${item.msgId}'
                  : 'Reply ID: ${item.msgId}',
            if (item.globalId != null) 'GID: ${item.globalId}',
          ].join(' | ');
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                header,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 6),
              SelectableText.rich(_highlightText(context, item.text)),
            ],
          );
        },
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 6, 12, 10),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            alignment: WrapAlignment.center,
            children: [
              FilledButton.tonal(
                onPressed: () async {
                  await onClaim();
                  if (context.mounted) Navigator.pop(context);
                },
                child: const Text('I Got This'),
              ),
              FilledButton(
                onPressed: () async {
                  await onAnswer();
                  if (context.mounted) Navigator.pop(context);
                },
                child: const Text('Answer'),
              ),
              OutlinedButton(
                onPressed: () async {
                  await onClose();
                  if (context.mounted) Navigator.pop(context);
                },
                child: const Text('Close'),
              ),
              OutlinedButton.icon(
                onPressed: onSaveToTx,
                icon: const Icon(Icons.playlist_add, size: 18),
                label: const Text('Save to TX'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ---- Dialogs & Sub-screens --------------------------------------------------

class _RfiComposeDialog extends StatefulWidget {
  const _RfiComposeDialog({
    required this.title,
    this.lockedGroup,
    this.quotedText,
  });

  final String title;
  final String? lockedGroup;
  final String? quotedText;

  @override
  State<_RfiComposeDialog> createState() => _RfiComposeDialogState();
}

class _RfiComposeDialogState extends State<_RfiComposeDialog> {
  final _form = GlobalKey<FormState>();
  late final _group = TextEditingController(text: widget.lockedGroup ?? '');
  final _text = TextEditingController();

  @override
  void dispose() {
    _group.dispose();
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final encodedLen = encodeMailText(_text.text).length;
    return AlertDialog(
      title: Text(widget.title),
      content: SingleChildScrollView(
        child: Form(
          key: _form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              DestinationField(
                controller: _group,
                label: 'Group',
                hint: '@AMRRON',
                enabled: widget.lockedGroup == null,
                validator: validateRfiGroup,
              ),
              if (widget.quotedText != null) ...[
                const SizedBox(height: 8),
                Text(
                  'Original: ${widget.quotedText}',
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
              const SizedBox(height: 8),
              TextFormField(
                controller: _text,
                minLines: 4,
                maxLines: 8,
                decoration: InputDecoration(
                  labelText: 'Message',
                  helperText: '$encodedLen of $maxRfiLength characters',
                ),
                onChanged: (_) => setState(() {}),
                validator: validateRfiText,
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () {
            if (!_form.currentState!.validate()) return;
            Navigator.pop(context, (
              group: _group.text.trim().toUpperCase(),
              text: _text.text.trim(),
            ));
          },
          child: const Text('Continue'),
        ),
      ],
    );
  }
}

class _NoticeComposeDialog extends StatefulWidget {
  const _NoticeComposeDialog({required this.group});
  final String group;

  @override
  State<_NoticeComposeDialog> createState() => _NoticeComposeDialogState();
}

class _NoticeComposeDialogState extends State<_NoticeComposeDialog> {
  final _text = TextEditingController(text: '$watcherNoticePrefix ');
  String? _error;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text('Watcher Notice (${widget.group})'),
    content: TextField(
      controller: _text,
      minLines: 3,
      maxLines: 6,
      autofocus: true,
      decoration: InputDecoration(
        labelText: 'Notice text',
        helperText: 'Keep prefix Notice* so it appears in Watcher Notices.',
        errorText: _error,
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: () {
          final value = _text.text.trim();
          if (value.length <= watcherNoticePrefix.length) {
            setState(() => _error = 'Enter a short notice after Notice*');
            return;
          }
          Navigator.pop(context, value);
        },
        child: const Text('Continue'),
      ),
    ],
  );
}

class _RosterScreen extends StatefulWidget {
  const _RosterScreen({
    required this.initialRoster,
    required this.initialGroup,
    required this.myCallsign,
  });

  final List<WatcherMember> initialRoster;
  final String initialGroup;
  final String myCallsign;

  @override
  State<_RosterScreen> createState() => _RosterScreenState();
}

class _RosterScreenState extends State<_RosterScreen> {
  late final _groupField = TextEditingController(text: widget.initialGroup);
  final _callField = TextEditingController();
  final _nameField = TextEditingController();
  final _memberGroupField = TextEditingController();
  late final List<WatcherMember> _roster = [...widget.initialRoster];
  String? _error;
  bool _changed = false;

  @override
  void dispose() {
    _groupField.dispose();
    _callField.dispose();
    _nameField.dispose();
    _memberGroupField.dispose();
    super.dispose();
  }

  Future<void> _saveGroup() async {
    final normalized = SavedGroups.normalize(_groupField.text);
    if (normalized == null) {
      setState(() => _error = 'Use a valid @GROUP such as @WATCHER');
      return;
    }
    _groupField.text = normalized;
    setState(() => _error = null);
    await WatchFloorPrefs.saveWatcherGroup(normalized);
    _changed = true;
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Watcher group saved: $normalized')),
      );
    }
  }

  Future<void> _addMember() async {
    final call = _callField.text.trim().toUpperCase();
    final name = _nameField.text.trim();
    final group = _memberGroupField.text.trim().toUpperCase();
    if (!isOperatorCallsign(call)) {
      setState(() => _error = 'Enter a valid callsign');
      return;
    }
    setState(() {
      _error = null;
      _roster.removeWhere((m) => baseCallsign(m.callsign) == baseCallsign(call));
      _roster.add(WatcherMember(callsign: call, name: name, group: group));
      _roster.sort((a, b) => a.callsign.compareTo(b.callsign));
      _callField.clear();
      _nameField.clear();
      _memberGroupField.clear();
      _changed = true;
    });
    await WatchFloorPrefs.saveRoster(_roster);
  }

  Future<void> _removeMember(WatcherMember member) async {
    setState(() {
      _roster.remove(member);
      _changed = true;
    });
    await WatchFloorPrefs.saveRoster(_roster);
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: false,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop) Navigator.pop(context, _changed);
    },
    child: Scaffold(
      appBar: AppBar(title: const Text('Roster & Watch Floor settings')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            widget.myCallsign.isEmpty
                ? 'My Callsign: not set (configure in Notifications and backbone or connect to JS8Call).'
                : 'My Callsign: ${widget.myCallsign} (used for Check In expiry reminders).',
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _groupField,
                  textCapitalization: TextCapitalization.characters,
                  decoration: const InputDecoration(
                    labelText: 'Watcher group',
                    hintText: '@WATCHER',
                  ),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton(onPressed: _saveGroup, child: const Text('Save')),
            ],
          ),
          const Divider(height: 28),
          Text('Add Watcher to Roster', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _callField,
                  textCapitalization: TextCapitalization.characters,
                  decoration: const InputDecoration(labelText: 'Callsign'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  controller: _nameField,
                  decoration: const InputDecoration(labelText: 'First name'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _memberGroupField,
                  textCapitalization: TextCapitalization.characters,
                  decoration: const InputDecoration(
                    labelText: 'Group (optional)',
                  ),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton.icon(
                onPressed: _addMember,
                icon: const Icon(Icons.person_add_outlined),
                label: const Text('Add'),
              ),
            ],
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          const SizedBox(height: 12),
          if (_roster.isEmpty)
            const Padding(
              padding: EdgeInsets.all(12),
              child: Text('No Watchers in Roster yet.'),
            )
          else
            for (final m in _roster)
              ListTile(
                leading: const Icon(Icons.star),
                title: Text(
                  m.name.isEmpty ? m.callsign : '${m.callsign} · ${m.name}',
                ),
                subtitle: m.group.isEmpty ? null : Text(m.group),
                trailing: IconButton(
                  tooltip: 'Remove ${m.callsign}',
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () => _removeMember(m),
                ),
              ),
        ],
      ),
    ),
  );
}

class _ActivityReportScreen extends StatefulWidget {
  const _ActivityReportScreen({
    required this.loadItems,
    required this.roster,
    this.initialFrom,
    this.initialTo,
  });

  final Future<List<RfiItem>> Function() loadItems;
  final List<WatcherMember> roster;
  final DateTime? initialFrom, initialTo;

  @override
  State<_ActivityReportScreen> createState() => _ActivityReportScreenState();
}

class _ActivityReportScreenState extends State<_ActivityReportScreen> {
  late DateTime? _from = widget.initialFrom;
  late DateTime? _to = widget.initialTo;
  List<RfiItem> _items = const [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    unawaited(_refresh());
  }

  Future<void> _refresh() async {
    setState(() => _loading = true);
    final items = await widget.loadItems();
    if (mounted) {
      setState(() {
        _items = items;
        _loading = false;
      });
    }
  }

  Future<void> _pick(bool isFrom) async {
    final picked = await showDatePicker(
      context: context,
      initialDate: (isFrom ? _from : _to) ?? DateTime.now().toUtc(),
      firstDate: DateTime.utc(2020),
      lastDate: DateTime.utc(2035),
    );
    if (picked == null || !mounted) return;
    setState(() {
      final utc = DateTime.utc(picked.year, picked.month, picked.day);
      if (isFrom) {
        _from = utc;
      } else {
        _to = utc;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final rows = buildActivityReport(
      items: _items,
      roster: widget.roster,
      fromDateUtc: _from,
      toDateUtc: _to,
    );
    return Scaffold(
      appBar: AppBar(
        title: const Text('Activity Report'),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            icon: const Icon(Icons.refresh),
            onPressed: _loading ? null : _refresh,
          ),
        ],
      ),
      body: Column(
        children: [
          if (_loading) const LinearProgressIndicator(),
          Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                ActionChip(
                  label: Text(_from == null ? 'From UTC' : _utcDate(_from!)),
                  onPressed: () => _pick(true),
                ),
                const SizedBox(width: 8),
                ActionChip(
                  label: Text(_to == null ? 'To UTC' : _utcDate(_to!)),
                  onPressed: () => _pick(false),
                ),
                if (_from != null || _to != null)
                  IconButton(
                    tooltip: 'Clear dates',
                    icon: const Icon(Icons.clear, size: 18),
                    onPressed: () => setState(() {
                      _from = null;
                      _to = null;
                    }),
                  ),
              ],
            ),
          ),
          Expanded(
            child: rows.isEmpty
                ? const Center(child: Text('No activity in selected range.'))
                : SingleChildScrollView(
                    scrollDirection: Axis.vertical,
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: DataTable(
                        columns: const [
                          DataColumn(label: Text('Callsign')),
                          DataColumn(label: Text('Name')),
                          DataColumn(label: Text('Claimed'), numeric: true),
                          DataColumn(label: Text('Answered'), numeric: true),
                          DataColumn(label: Text('Last Heard (UTC)')),
                        ],
                        rows: [
                          for (final row in rows)
                            DataRow(
                              cells: [
                                DataCell(Text(row.callsign)),
                                DataCell(
                                  Text(
                                    row.inRoster
                                        ? '★ ${row.name}'
                                        : '',
                                  ),
                                ),
                                DataCell(Text('${row.claimed}')),
                                DataCell(Text('${row.answered}')),
                                DataCell(
                                  Text(
                                    row.lastHeard == null
                                        ? ''
                                        : _utcFull(row.lastHeard!),
                                  ),
                                ),
                              ],
                            ),
                        ],
                      ),
                    ),
                  ),
          ),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(10),
              child: Text(
                '${rows.length} participants | sorted by Answered',
                style: Theme.of(context).textTheme.labelMedium,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _TxFileScreen extends StatefulWidget {
  const _TxFileScreen();

  @override
  State<_TxFileScreen> createState() => _TxFileScreenState();
}

class _TxFileScreenState extends State<_TxFileScreen> {
  final _text = TextEditingController();
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final content = await RfiTxFile.read();
    if (mounted) {
      setState(() {
        _text.text = content;
        _loading = false;
      });
    }
  }

  Future<void> _save() async {
    await RfiTxFile.write(_text.text);
    if (mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Saved rfi_tx.txt')));
    }
  }

  Future<void> _clear() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Clear TX file?'),
        content: const Text('This clears all saved RFIs from rfi_tx.txt.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Clear'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await RfiTxFile.clear();
    if (mounted) {
      setState(() => _text.clear());
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('TX file cleared')));
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('TX File (rfi_tx.txt)'),
      actions: [
        IconButton(
          tooltip: 'Copy all',
          icon: const Icon(Icons.copy),
          onPressed: _text.text.isEmpty
              ? null
              : () {
                  unawaited(
                    Clipboard.setData(ClipboardData(text: _text.text)),
                  );
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Copied TX file to clipboard')),
                  );
                },
        ),
        IconButton(
          tooltip: 'Save edits',
          icon: const Icon(Icons.save_outlined),
          onPressed: _save,
        ),
        IconButton(
          tooltip: 'Clear TX file',
          icon: const Icon(Icons.delete_outline),
          onPressed: _clear,
        ),
      ],
    ),
    body: _loading
        ? const Center(child: CircularProgressIndicator())
        : Padding(
            padding: const EdgeInsets.all(16),
            child: TextField(
              controller: _text,
              expands: true,
              maxLines: null,
              minLines: null,
              textAlignVertical: TextAlignVertical.top,
              style: const TextStyle(fontFamily: 'monospace'),
              decoration: const InputDecoration(
                hintText:
                    'Use "Save to TX" on any RFI thread to build an RF / FLMsg transmit message.',
              ),
              onChanged: (_) => setState(() {}),
            ),
          ),
  );
}
