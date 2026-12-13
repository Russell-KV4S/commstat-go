import 'dart:async';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'app_theme.dart';
import 'background_mode.dart';
import 'condition_summary.dart';
import 'directed_follower.dart';
import 'directed_log_screen.dart';
import 'field_log.dart';
import 'js8_client.dart';
import 'mail_message.dart';
import 'mailbox_screen.dart';
import 'moderation.dart';
import 'about_screen.dart';
import 'advanced_options.dart';
import 'news_marquee.dart';
import 'operator_options.dart';
import 'operator_screen.dart';
import 'privacy_screen.dart';
import 'report_form.dart';
import 'station_map.dart';
import 'station_session.dart';
import 'sync_log.dart';
import 'statrep.dart';
import 'brevity_screen.dart';
import 'channel_badge.dart';
import 'saved_groups.dart';
import 'traffic.dart';

void main() => runApp(const CommStatGo());

class CommStatGo extends StatefulWidget {
  const CommStatGo({super.key});

  @override
  State<CommStatGo> createState() => _CommStatGoState();
}

class _CommStatGoState extends State<CommStatGo> {
  final _themes = ThemeController();

  @override
  void initState() {
    super.initState();
    unawaited(_themes.load());
    unawaited(DisplayPrefs.load());
    unawaited(BlockList.load());
  }

  @override
  void dispose() {
    _themes.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _themes,
    builder: (context, _) {
      final choice = _themes.choice;
      final follows = choice == AppThemeChoice.system;
      final colors = _themes.overridesFor(choice);
      final fixed = follows
          ? null
          : buildTheme(choice, Brightness.light, colors);
      return MaterialApp(
        title: 'CommStat Go',
        debugShowCheckedModeBanner: false,
        theme: follows ? buildTheme(choice, Brightness.light, colors) : fixed!,
        darkTheme: follows
            ? buildTheme(choice, Brightness.dark, colors)
            : fixed!,
        themeMode: follows ? ThemeMode.system : ThemeMode.light,
        home: FieldScreen(themes: _themes),
      );
    },
  );
}

enum _FieldAction {
  connection,
  directedLog,
  operator,
  groups,
  appearance,
  blocked,
  privacy,
  about,
  exit,
}

class FieldScreen extends StatefulWidget {
  const FieldScreen({super.key, required this.themes});
  final ThemeController themes;

  @override
  State<FieldScreen> createState() => _FieldScreenState();
}

class _FieldScreenState extends State<FieldScreen> {
  final _session = StationSession();
  late final _directed = DirectedFollower(_session);
  final _background = BackgroundMode();
  late final AppLifecycleListener _lifecycle;
  Timer? _heartbeat;
  bool _screenLogged = false;
  late final _headlines = NewsMarquee(_session.log);
  late final StreamSubscription<void> _updates;
  Timer? _refreshTimer;
  late Future<List<TrafficEntry>> _entries;
  TrafficKind? _filter;

  /// Saved groups whose traffic is shown; empty when not filtering.
  var _groups = <String>{};
  var _searching = false;
  var _query = '';
  final _searchField = TextEditingController();
  var _savedGroups = const <String>[];
  var _page = 0;
  var _limit = 50;
  bool _importing = false;
  bool _visible = true,
      _uiDirty = false,
      _mailVisited = false,
      _mapVisited = false;
  int _unreadMail = 0;
  String _lastCallsign = '';

  TrafficKind? get _activeFilter => _page == 1 ? TrafficKind.report : _filter;
  bool get _groupsOnly => _groups.isNotEmpty;

  @override
  void initState() {
    super.initState();
    _entries = _read();
    DisplayPrefs.hideSnr.addListener(_snrChanged);
    DisplayPrefs.hideHeartbeats.addListener(_snrChanged);
    DisplayPrefs.hideAcks.addListener(_snrChanged);
    BlockList.blocked.addListener(_blockedChanged);
    _session.onBackgroundWork = _background.pulseWakeLock;
    _directed.onBackgroundWork = _background.pulseWakeLock;
    _session.addListener(_sessionChanged);
    unawaited(_loadGroups());
    _updates = _session.changes.listen((_) {
      if (!_visible) {
        _uiDirty = true;
        return;
      }
      _refreshTimer ??= Timer(const Duration(milliseconds: 220), () {
        _refreshTimer = null;
        if (mounted) {
          if (_page < 2) _refresh();
          unawaited(_refreshMail());
        }
      });
    });
    unawaited(SyncLog.instance.add('App started').then((_) => logRecentExits()));
    // Only expected to run unbroken while background operation is on.
    _heartbeat = Timer.periodic(SyncLog.beat, (_) => _beat());
    _lifecycle = AppLifecycleListener(
      onStateChange: (state) {
        if (state == AppLifecycleState.resumed) {
          _beat();
          // A screen rejoining the running app can report resumed twice.
          if (!_screenLogged) {
            unawaited(SyncLog.instance.add('Screen opened'));
            _screenLogged = true;
          }
        } else if (state == AppLifecycleState.paused) {
          _beat();
          unawaited(SyncLog.instance.add('Screen left'));
          _screenLogged = false;
        } else if (state == AppLifecycleState.detached &&
            _background.enabled) {
          unawaited(SyncLog.instance.add('Screen closed, still running'));
        }
        _syncActive(state == AppLifecycleState.resumed);
        if (state == AppLifecycleState.resumed) {
          unawaited(_background.refresh());
        }
      },
    );
    _background.addListener(_backgroundChanged);
    final state = WidgetsBinding.instance.lifecycleState;
    _syncActive(state == null || state == AppLifecycleState.resumed);
    unawaited(_background.restore());
    unawaited(_session.initialize().then((_) => _refreshMail()));
    unawaited(_directed.initialize());
    unawaited(DirectedUnlock.load());
    unawaited(_headlines.initialize());
  }

  void _beat() => _background.enabled
      ? SyncLog.instance.tick()
      : SyncLog.instance.rest();

  void _backgroundChanged() => _syncActive(
    WidgetsBinding.instance.lifecycleState == null ||
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed,
  );

  void _sessionChanged() {
    final callsign = _session.effectiveCallsign;
    if (callsign != _lastCallsign) {
      _lastCallsign = callsign;
      if (_visible) {
        unawaited(_refreshMail());
      } else {
        _uiDirty = true;
      }
    }
  }

  /// The log follower runs while the app is visible, or always when
  /// background operation keeps the app alive.
  void _syncActive(bool visible) {
    final visibilityChanged = _visible != visible;
    _visible = visible;
    _directed.setMode(
      active: visible || _background.enabled,
      inBackground: !visible && _background.enabled,
    );
    _session.setLifecycle(
      visible: visible,
      backgroundEnabled: _background.enabled,
    );
    _headlines.setVisible(visible);
    if (visible && _uiDirty) {
      _uiDirty = false;
      if (_page < 2) _refresh();
      unawaited(_refreshMail());
    }
    if (visibilityChanged && mounted) setState(() {});
  }

  Future<void> _refreshMail() async {
    try {
      final count = await unreadMailCount(_session);
      if (mounted && count != _unreadMail) setState(() => _unreadMail = count);
    } catch (_) {
      // The badge is a convenience; the mailbox shows the real state.
    }
  }

  Future<void> _messageTo(String callsign, [Channel? replyTo]) async {
    final result = await Navigator.push<String>(
      context,
      MaterialPageRoute(
        builder: (_) => MailComposeScreen(
          session: _session,
          target: callsign,
          replyTo: replyTo,
        ),
      ),
    );
    if (!mounted || result == null) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(result)));
    unawaited(_refreshMail());
  }

  Future<void> _loadGroups() async {
    final groups = await SavedGroups.load();
    if (!mounted) return;
    setState(() {
      _savedGroups = groups;
      _groups = _groups.intersection(groups.toSet());
    });
  }

  static const _moreKinds = [
    TrafficKind.command,
    TrafficKind.bulletin,
    TrafficKind.marquee,
    TrafficKind.checkIn,
    TrafficKind.heartbeat,
    TrafficKind.message,
  ];

  /// The less common traffic types, kept out of the chip row.
  Widget _moreFilter() {
    final active = !_groupsOnly && _moreKinds.contains(_filter);
    return PopupMenuButton<TrafficKind>(
      tooltip: 'More traffic types',
      onSelected: (kind) {
        _filter = kind;
        _groups = {};
        _refresh(reset: true);
      },
      itemBuilder: (_) => [
        for (final kind in _moreKinds)
          PopupMenuItem(value: kind, child: Text(kind.label)),
      ],
      child: Chip(
        label: Text(active ? _filter!.label : 'More'),
        avatar: active ? const Icon(Icons.check, size: 16) : null,
        deleteIcon: const Icon(Icons.arrow_drop_down),
        onDeleted: null,
        side: active ? BorderSide.none : null,
        color: active
            ? WidgetStatePropertyAll(
                Theme.of(context).colorScheme.secondaryContainer,
              )
            : null,
      ),
    );
  }

  String get _groupLabel => switch (_groups.length) {
    0 => 'Groups',
    1 => _groups.single,
    _ when _groups.length == _savedGroups.length => 'My groups',
    final n => '$n groups',
  };

  /// A chip that filters to the operator's saved groups. Each group in the
  /// menu toggles on or off, so several can be shown together.
  Widget _groupFilter() => PopupMenuButton<String>(
    tooltip: 'Group traffic',
    onOpened: _loadGroups,
    onSelected: (value) {
      if (value == '\u0000off') {
        _groups = {};
      } else if (value == '\u0000manage') {
        _fieldAction(_FieldAction.groups);
        return;
      } else if (value == '\u0000all') {
        _groups = _savedGroups.toSet();
      } else {
        _groups = _groups.contains(value)
            ? ({..._groups}..remove(value))
            : {..._groups, value};
      }
      _refresh(reset: true);
    },
    itemBuilder: (_) => [
      if (_savedGroups.length > 1)
        const PopupMenuItem(value: '\u0000all', child: Text('All my groups')),
      for (final group in _savedGroups)
        CheckedPopupMenuItem(
          value: group,
          checked: _groups.contains(group),
          child: Text(group),
        ),
      const PopupMenuDivider(),
      if (_groupsOnly)
        const PopupMenuItem(
          value: '\u0000off',
          child: Text('Show all traffic'),
        ),
      const PopupMenuItem(value: '\u0000manage', child: Text('Manage groups…')),
    ],
    child: Chip(
      label: Text(_groupLabel),
      avatar: _groupsOnly ? const Icon(Icons.check, size: 16) : null,
      deleteIcon: const Icon(Icons.arrow_drop_down),
      onDeleted: null,
      side: _groupsOnly ? BorderSide.none : null,
      color: _groupsOnly
          ? WidgetStatePropertyAll(
              Theme.of(context).colorScheme.secondaryContainer,
            )
          : null,
    ),
  );

  Future<List<TrafficEntry>> _read() => _session.log.entries(
    kind: _activeFilter,
    groups: _page == 0 ? _groups : const {},
    query: _page >= 2 ? '' : _query,
    hideSnr: DisplayPrefs.hideSnr.value,
    hideHeartbeats:
        DisplayPrefs.hideHeartbeats.value &&
        _activeFilter != TrafficKind.heartbeat,
    hideAcks: DisplayPrefs.hideAcks.value,
    blocked: BlockList.blocked.value,
    limit: _limit + 1,
  );

  void _refresh({bool reset = false}) => setState(() {
    if (reset) _limit = 50;
    _entries = _read();
  });

  void _snrChanged() {
    if (mounted) _refresh(reset: true);
  }

  void _blockedChanged() {
    if (!mounted) return;
    _refresh(reset: true);
    unawaited(_refreshMail());
  }

  @override
  void dispose() {
    DisplayPrefs.hideSnr.removeListener(_snrChanged);
    DisplayPrefs.hideHeartbeats.removeListener(_snrChanged);
    DisplayPrefs.hideAcks.removeListener(_snrChanged);
    BlockList.blocked.removeListener(_blockedChanged);
    _session.removeListener(_sessionChanged);
    _background.removeListener(_backgroundChanged);
    _refreshTimer?.cancel();
    unawaited(_updates.cancel());
    _searchField.dispose();
    _lifecycle.dispose();
    _heartbeat?.cancel();
    _background.dispose();
    _directed.dispose();
    _headlines.dispose();
    _session.dispose();
    super.dispose();
  }

  Future<void> _compose() async {
    final result = await Navigator.push<String>(
      context,
      MaterialPageRoute(builder: (_) => ReportForm(session: _session)),
    );
    if (!mounted || result == null) return;
    setState(() {
      _page = 1;
      _limit = 50;
      _entries = _read();
    });
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(result)));
  }

  Future<void> _importDirected() async {
    if (_importing) return;
    setState(() => _importing = true);
    try {
      final file = await openFile(
        acceptedTypeGroups: [
          const XTypeGroup(
            label: 'JS8Call text log',
            extensions: ['txt'],
            mimeTypes: ['text/plain'],
            uniformTypeIdentifiers: ['public.plain-text'],
          ),
        ],
      );
      if (file == null || !mounted) return;
      final result = await _session.importDirected(file.openRead());
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'DIRECTED.TXT · ${result.added} added, ${result.duplicates} already logged, ${result.skipped} skipped',
          ),
        ),
      );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Could not finish importing. Choose the file again to resume.',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  /// Closes the app. When it is set to keep running in the background, the
  /// service is stopped first so it does not outlive the app. The setting stays.
  Future<void> _exit() async {
    if (_background.enabled) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Exit CommStat Go?'),
          content: const Text(
            'Background operation is on. Exiting stops it, so new traffic is not received until you open the app again. The setting stays on.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Exit'),
            ),
          ],
        ),
      );
      if (confirmed != true) return;
      await _background.stop();
    }
    await SystemNavigator.pop();
  }

  void _fieldAction(_FieldAction action) {
    switch (action) {
      case _FieldAction.connection:
        _connection();
      case _FieldAction.directedLog:
        Navigator.push<void>(
          context,
          MaterialPageRoute(
            builder: (_) => DirectedLogScreen(
              follower: _directed,
              importCopy: _importDirected,
            ),
          ),
        );
      case _FieldAction.operator:
        Navigator.push<void>(
          context,
          MaterialPageRoute(
            builder: (_) =>
                OperatorScreen(session: _session, background: _background),
          ),
        );
      case _FieldAction.groups:
        Navigator.push<void>(
          context,
          MaterialPageRoute(builder: (_) => const GroupsScreen()),
        ).then((_) => _loadGroups());
      case _FieldAction.appearance:
        Navigator.push<void>(
          context,
          MaterialPageRoute(
            builder: (_) => AppearanceScreen(controller: widget.themes),
          ),
        );
      case _FieldAction.exit:
        _exit();
      case _FieldAction.blocked:
        Navigator.push<void>(
          context,
          MaterialPageRoute(builder: (_) => const BlockedStationsScreen()),
        );
      case _FieldAction.privacy:
        Navigator.push<void>(
          context,
          MaterialPageRoute(builder: (_) => const PrivacyScreen()),
        );
      case _FieldAction.about:
        Navigator.push<void>(
          context,
          MaterialPageRoute(builder: (_) => const AboutScreen()),
        );
    }
  }

  Future<void> _connection() async {
    await showDialog<void>(
      context: context,
      builder: (_) => _ConnectionDialog(session: _session),
    );
  }

  void _openNews() => Navigator.push<void>(
    context,
    MaterialPageRoute(builder: (_) => NewsScreen(news: _headlines)),
  );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _session,
    builder: (context, _) {
      final scheme = Theme.of(context).colorScheme;
      final state = _session.client.state;
      return Scaffold(
        appBar: AppBar(
          title: _searching
              ? TextField(
                  controller: _searchField,
                  autofocus: true,
                  autocorrect: false,
                  textInputAction: TextInputAction.search,
                  decoration: const InputDecoration(
                    hintText: 'Search callsign, group, grid or text',
                    border: InputBorder.none,
                  ),
                  onChanged: (value) {
                    _query = value;
                    _refresh(reset: true);
                  },
                )
              : const Text(
                  'CommStat Go',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
          actions: [
            if (_page < 2)
              IconButton(
                tooltip: _searching ? 'Close search' : 'Search traffic',
                onPressed: () {
                  _searching = !_searching;
                  if (!_searching) {
                    _searchField.clear();
                    _query = '';
                  }
                  _refresh(reset: true);
                },
                icon: Icon(_searching ? Icons.close : Icons.search),
              ),
            PopupMenuButton<_FieldAction>(
              tooltip: 'Field tools',
              enabled: _session.initialized,
              onSelected: _fieldAction,
              itemBuilder: (_) => [
                const PopupMenuItem(
                  enabled: false,
                  height: 32,
                  child: Text('Settings'),
                ),
                const PopupMenuItem(
                  value: _FieldAction.connection,
                  child: Text('JS8Call connection'),
                ),
                const PopupMenuItem(
                  value: _FieldAction.operator,
                  child: Text('Notifications and backbone'),
                ),
                const PopupMenuItem(
                  value: _FieldAction.groups,
                  child: Text('My groups'),
                ),
                const PopupMenuItem(
                  value: _FieldAction.appearance,
                  child: Text('Appearance'),
                ),
                const PopupMenuDivider(),
                // A file linked by an earlier version stays reachable.
                if (DirectedUnlock.unlocked.value || _directed.hasLink)
                  const PopupMenuItem(
                    value: _FieldAction.directedLog,
                    child: Text('DIRECTED.TXT'),
                  ),
                const PopupMenuItem(
                  value: _FieldAction.blocked,
                  child: Text('Blocked stations'),
                ),
                const PopupMenuItem(
                  value: _FieldAction.privacy,
                  child: Text('Privacy and data'),
                ),
                const PopupMenuItem(
                  value: _FieldAction.about,
                  child: Text('About'),
                ),
                const PopupMenuDivider(),
                const PopupMenuItem(
                  value: _FieldAction.exit,
                  child: Text('Exit'),
                ),
              ],
            ),
          ],
        ),
        body: SafeArea(
          top: false,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 740),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Material(
                    color: state == LinkState.online
                        ? scheme.primaryContainer
                        : scheme.surfaceContainerHigh,
                    child: InkWell(
                      onTap: _session.initialized ? _connection : null,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 10,
                        ),
                        child: Row(
                          children: [
                            Icon(
                              state == LinkState.online
                                  ? Icons.cell_tower
                                  : Icons.sensors_off,
                              size: 18,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                'JS8Call · ${state.label}'
                                '${_session.address == null ? ' · Tap to set up' : ' · ${_session.address}'}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.labelLarge,
                              ),
                            ),
                            const Icon(Icons.chevron_right, size: 18),
                          ],
                        ),
                      ),
                    ),
                  ),
                  if (_importing) const LinearProgressIndicator(),
                  if (_session.operator.backbone)
                    if (_session.backboneQuiet case final quiet?)
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 20,
                          vertical: 4,
                        ),
                        child: Text(
                          quiet,
                          style: TextStyle(color: scheme.error),
                        ),
                      ),
                  if (_session.storageError case final error?)
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 4,
                      ),
                      child: Text(error, style: TextStyle(color: scheme.error)),
                    ),
                  if (_page == 0) ...[
                    NewsBanner(
                      news: _headlines,
                      visible: _visible && _page == 0,
                      onTap: _openNews,
                    ),
                    SizedBox(
                      height: 52,
                      child: ListView(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 8,
                        ),
                        children: [
                          FilterChip(
                            label: const Text('All'),
                            selected: !_groupsOnly && _filter == null,
                            onSelected: (_) {
                              _filter = null;
                              _groups = {};
                              _refresh(reset: true);
                            },
                          ),
                          const SizedBox(width: 8),
                          FilterChip(
                            label: const Text('Directed'),
                            selected:
                                !_groupsOnly && _filter == TrafficKind.directed,
                            onSelected: (_) {
                              _filter = TrafficKind.directed;
                              _groups = {};
                              _refresh(reset: true);
                            },
                          ),
                          const SizedBox(width: 8),
                          _groupFilter(),
                          const SizedBox(width: 8),
                          _moreFilter(),
                        ],
                      ),
                    ),
                  ],
                  Expanded(
                    child: IndexedStack(
                      index: _page < 2 ? 0 : _page - 1,
                      children: [
                        _logView(),
                        if (_mailVisited)
                          MailboxScreen(
                            session: _session,
                            embedded: true,
                            active: _visible && _page == 2,
                            onRead: _refreshMail,
                          )
                        else
                          const SizedBox.shrink(),
                        if (_mapVisited)
                          StationMap(
                            log: _session.log,
                            changes: _session.changes,
                            me: _session.effectiveCallsign,
                            active: _visible && _page == 3,
                            onMessage: (callsign) => _messageTo(callsign),
                          )
                        else
                          const SizedBox.shrink(),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        floatingActionButton: _page == 3
            ? null
            : _page == 2
            ? FloatingActionButton.extended(
                onPressed: () => _messageTo(''),
                icon: const Icon(Icons.edit_outlined),
                label: const Text('New message'),
              )
            : FloatingActionButton.extended(
                onPressed: _compose,
                icon: const Icon(Icons.edit_note),
                label: const Text('New StatRep'),
              ),
        bottomNavigationBar: NavigationBar(
          selectedIndex: _page,
          onDestinationSelected: (page) {
            _page = page;
            if (page == 2) _mailVisited = true;
            if (page == 3) _mapVisited = true;
            if (page < 2) {
              _refresh(reset: true);
            } else {
              setState(() {});
            }
          },
          destinations: [
            const NavigationDestination(
              icon: Icon(Icons.monitor_heart_outlined),
              label: 'Traffic',
            ),
            const NavigationDestination(
              icon: Icon(Icons.assignment_outlined),
              label: 'StatReps',
            ),
            NavigationDestination(
              icon: Badge(
                isLabelVisible: _unreadMail > 0,
                label: Text('$_unreadMail'),
                child: const Icon(Icons.mail_outline),
              ),
              label: 'Messages',
            ),
            const NavigationDestination(
              icon: Icon(Icons.map_outlined),
              label: 'Map',
            ),
          ],
        ),
      );
    },
  );

  Widget _logView() => FutureBuilder(
    key: ValueKey((_activeFilter, _groups.join(','), _query)),
    future: _entries,
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return Center(
          child: TextButton.icon(
            onPressed: _refresh,
            icon: const Icon(Icons.refresh),
            label: const Text('Retry loading field log'),
          ),
        );
      }
      final entries = snapshot.data;
      if (entries == null) {
        return const Center(child: CircularProgressIndicator());
      }
      if (entries.isEmpty) {
        return Center(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 70),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  _page == 1 ? Icons.assignment_outlined : Icons.forum_outlined,
                  size: 44,
                  color: Theme.of(context).colorScheme.primary,
                ),
                const SizedBox(height: 12),
                Text(
                  _page == 1 ? 'No StatReps yet' : 'No matching traffic',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 4),
                Text(
                  _page == 1
                      ? 'Received and saved reports appear here.'
                      : 'Directed messages from JS8Call appear here.',
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          ),
        );
      }
      final hasMore = entries.length > _limit;
      return ListView.separated(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 88),
        itemCount: entries.length,
        separatorBuilder: (_, _) => const SizedBox(height: 8),
        itemBuilder: (context, index) {
          if (hasMore && index == _limit) {
            return TextButton(
              onPressed: () {
                _limit += 50;
                _refresh();
              },
              child: const Text('Load older entries'),
            );
          }
          final entry = entries[index];
          final report = entry.report;
          final metadata = [
            entry.kind.label,
            if (entry.direction != Direction.received) entry.direction.label,
            if (report != null) report.format.label,
            if (report?.grid case final grid? when grid.isNotEmpty) grid,
            _utc(entry.time),
          ].join(' · ');
          return Card(
            child: ListTile(
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 16,
                vertical: 6,
              ),
              title: Text(
                _route(entry),
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              subtitle: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      ChannelBadge(entry),
                      Text(
                        metadata,
                        style: Theme.of(context).textTheme.labelMedium,
                      ),
                    ],
                  ),
                  if (report != null) ...[
                    const SizedBox(height: 6),
                    ConditionSummary(report),
                  ],
                  const SizedBox(height: 4),
                  Text(
                    report?.remarks.isNotEmpty == true
                        ? report!.remarks
                        : report != null
                        ? reportScopes[report.scope] ?? 'Scope ${report.scope}'
                        : MailMessage.from(0, entry)?.text ?? entry.body,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.push<void>(
                context,
                MaterialPageRoute(
                  builder: (_) => _TrafficDetail(
                    entry: entry,
                    me: _session.effectiveCallsign,
                    onReply: _messageTo,
                  ),
                ),
              ),
            ),
          );
        },
      );
    },
  );
}

String _route(TrafficEntry entry) =>
    entry.target.isEmpty ? entry.sender : '${entry.sender} → ${entry.target}';

String _utc(DateTime time) =>
    '${time.toUtc().toIso8601String().substring(0, 16).replaceFirst('T', ' ')} UTC';

class _TrafficDetail extends StatelessWidget {
  const _TrafficDetail({required this.entry, this.me = '', this.onReply});
  final TrafficEntry entry;
  final String me;

  /// Starts a message to the sender; null when messaging is unavailable.
  final Future<void> Function(String callsign, [Channel? replyTo])? onReply;

  @override
  Widget build(BuildContext context) {
    final report = entry.report;
    return Scaffold(
      appBar: AppBar(title: Text(entry.kind.label)),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
        children: [
          Text(_route(entry), style: Theme.of(context).textTheme.headlineSmall),
          const SizedBox(height: 6),
          Align(alignment: Alignment.centerLeft, child: ChannelBadge(entry)),
          const SizedBox(height: 6),
          Text(
            [
              _utc(entry.time),
              entry.direction.label,
              entry.source.label,
              if (entry.snr != null && !DisplayPrefs.hideSnr.value)
                '${entry.snr} dB',
            ].join(' · '),
          ),
          const SizedBox(height: 16),
          if (report != null) ...[
            Text(
              [
                report.format.label,
                if (report.grid.isNotEmpty) report.grid,
                reportScopes[report.scope] ?? 'Scope ${report.scope}',
                if (report.id.isNotEmpty) report.id,
              ].join(' · '),
            ),
            const SizedBox(height: 8),
            if (report.remarks.isNotEmpty) SelectableText(report.remarks),
            const SizedBox(height: 8),
            LayoutBuilder(
              builder: (context, box) {
                final width = (box.maxWidth - 12) / 2;
                return Wrap(
                  spacing: 12,
                  runSpacing: 6,
                  children: [
                    for (final (i, field) in report.format.fields.indexed)
                      SizedBox(
                        width: width,
                        child: _ConditionCell(
                          label: field,
                          value: _condition(report, i),
                        ),
                      ),
                  ],
                );
              },
            ),
            const Divider(),
            Text('Wire text', style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: 6),
            SelectableText(entry.raw),
            BrevityDecodedView(text: report.remarks),
            const SizedBox(height: 16),
          ],
          if (MailMessage.from(0, entry) case final message?) ...[
            SelectableText(
              message.text,
              style: Theme.of(context).textTheme.bodyLarge,
            ),
            BrevityDecodedView(text: message.text),
            const SizedBox(height: 16),
          ],
          if (onReply != null &&
              isOperatorCallsign(entry.sender) &&
              entry.sender.toUpperCase() != me.toUpperCase()) ...[
            FilledButton.icon(
              onPressed: () async {
                await onReply!(entry.sender, channelOf(entry));
              },
              icon: const Icon(Icons.reply),
              label: Text('Message ${entry.sender}'),
            ),
            const SizedBox(height: 16),
          ],
          if (report == null) ...[
            Text('Wire text', style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: 6),
            SelectableText(entry.raw),
            const SizedBox(height: 16),
          ],
          ModerationActions(entry: entry, me: me),
        ],
      ),
    );
  }

  String _condition(StatRep report, int index) {
    final code = report.codes[index];
    final options = report.format.choicesFor(index);
    final number = int.tryParse(code) ?? 0;
    if (number >= 1 && number <= options.length) return options[number - 1];
    return 'Code $code';
  }
}

class _ConditionCell extends StatelessWidget {
  const _ConditionCell({required this.label, required this.value});
  final String label, value;

  Color? _tone() => switch (value.toLowerCase()) {
    'green' => conditionGreen,
    'yellow' => conditionYellow,
    'red' => conditionRed,
    _ => null,
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tone = _tone();
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.4),
        borderRadius: BorderRadius.circular(8),
        border: Border(
          left: BorderSide(
            color: tone ?? theme.colorScheme.outlineVariant,
            width: 4,
          ),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: theme.textTheme.labelSmall),
          Text(value, style: theme.textTheme.bodyMedium),
        ],
      ),
    );
  }
}

class _ConnectionDialog extends StatefulWidget {
  const _ConnectionDialog({required this.session});
  final StationSession session;

  @override
  State<_ConnectionDialog> createState() => _ConnectionDialogState();
}

class _ConnectionDialogState extends State<_ConnectionDialog> {
  final _form = GlobalKey<FormState>();
  late final _host = TextEditingController(text: widget.session.address?.host);
  late final _port = TextEditingController(
    text: '${widget.session.address?.port ?? 2442}',
  );
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _host.dispose();
    _port.dispose();
    super.dispose();
  }

  Future<void> _apply({required bool connect}) async {
    if (connect && !_form.currentState!.validate()) return;
    setState(() => _saving = true);
    try {
      if (connect) {
        final host = _host.text.trim();
        final addressHost = host.startsWith('[') && host.endsWith(']')
            ? host.substring(1, host.length - 1)
            : host;
        final address = RigAddress(addressHost, int.parse(_port.text.trim()));
        await widget.session.setConnection(address);
      } else {
        await widget.session.disconnect();
      }
      if (mounted) Navigator.pop(context);
    } catch (_) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = 'Could not save the connection setting.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.session,
    builder: (context, _) => AlertDialog(
      title: const Text('JS8Call connection'),
      content: SingleChildScrollView(
        child: Form(
          key: _form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Enter the address of the computer running JS8Call.'),
              const SizedBox(height: 12),
              TextFormField(
                controller: _host,
                enabled: !_saving,
                autocorrect: false,
                keyboardType: TextInputType.url,
                decoration: const InputDecoration(
                  labelText: 'Host or IP address',
                ),
                validator: (value) {
                  final host = value?.trim() ?? '';
                  return host.isEmpty || RegExp(r'[\s/]').hasMatch(host)
                      ? 'Enter a host name or IP address'
                      : null;
                },
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _port,
                enabled: !_saving,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'TCP port'),
                validator: (value) {
                  final port = int.tryParse(value?.trim() ?? '');
                  return port == null || port < 1 || port > 65535
                      ? 'Use a port from 1 to 65535'
                      : null;
                },
              ),
              if ((_error ?? widget.session.client.error)
                  case final error?) ...[
                const SizedBox(height: 12),
                Text(
                  error,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context),
          child: const Text('Close'),
        ),
        if (widget.session.client.state != LinkState.offline)
          TextButton(
            onPressed: _saving ? null : () => _apply(connect: false),
            child: const Text('Disconnect'),
          ),
        FilledButton(
          onPressed: _saving ? null : () => _apply(connect: true),
          child: const Text('Connect'),
        ),
      ],
    ),
  );
}
