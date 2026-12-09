import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:commstat_go/rfi_watch_floor.dart';
import 'package:commstat_go/rfi_watch_floor_screen.dart';
import 'package:commstat_go/traffic.dart';

TrafficEntry _msg(
  String sender,
  String target,
  String body, {
  DateTime? time,
}) => TrafficEntry(
  time: time ?? DateTime.utc(2026, 11, 14, 12, 0),
  kind: TrafficKind.message,
  source: TrafficSource.backbone,
  sender: sender,
  target: target,
  body: body,
  raw: '$sender: $target $body',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('encodes and classifies RFI requests and replies', () {
    final reqBody = rfiRequestBody('W19', 'Is ORD ground stop active?');
    expect(reqBody, 'MSG ,W19,Is ORD ground stop active?,{^%3}+');
    expect(rfiKindOf(_msg('KD9DSS', '@AMRRON', reqBody)), RfiKind.request);

    final repBody = rfiReplyBody('Y54', 'RFI 3280', 'I got this');
    expect(repBody, 'MSG ,Y54,RFI 3280 Reply - I got this,{^%3}-');
    expect(rfiKindOf(_msg('KI6QDB', '@AMRRON', repBody)), RfiKind.reply);

    // Fallback prefix detection without trailing +/-
    final fallbackReq = _msg(
      'KD9DSS',
      '@AMRRON',
      'MSG ,W19,RFI 3280 - Ground stop?,{^%3}',
    );
    expect(rfiKindOf(fallbackReq), RfiKind.request);
    final fallbackRep = _msg(
      'KI6QDB',
      '@AMRRON',
      'MSG ,Y54,RFI 3280 Reply - Closed*,{^%3}',
    );
    expect(rfiKindOf(fallbackRep), RfiKind.reply);

    expect(validateRfiGroup('@AMRRON'), isNull);
    expect(validateRfiGroup('KV4S'), isNotNull);
    expect(validateRfiText('abc'), isNotNull);
    expect(validateRfiText('abcd'), isNull);
    expect(validateRfiText('x' * 1501), isNotNull);
  });

  test('threads RFIs and computes New, In Process, Answered, Closed, unclaimed', () {
    final t0 = DateTime.utc(2026, 11, 13, 21, 19);
    final root = RfiItem.from(
      1,
      3280,
      _msg(
        'KD9DSS',
        '@AMRRON',
        'MSG ,W19,RFI 3280 - Current OSINT says ground stop,{^%3}+',
        time: t0,
      ),
    )!;
    // New
    var threads = buildRfiThreads([root]);
    expect(threads, hasLength(1));
    expect(threads.single.status, RfiStatus.newRfi);
    expect(threads.single.unclaimed, isFalse);

    // In Process (claim only)
    final claim = RfiItem.from(
      2,
      3286,
      _msg(
        'KD9DSS',
        '@AMRRON',
        'MSG ,X10,RFI 3280 Reply - I got this,{^%3}-',
        time: t0.add(const Duration(minutes: 20)),
      ),
    )!;
    threads = buildRfiThreads([root, claim]);
    expect(threads.single.status, RfiStatus.inProcess);
    expect(threads.single.unclaimed, isFalse);

    // Answered (real answer)
    final answer = RfiItem.from(
      3,
      3312,
      _msg(
        'K8DDD',
        '@AMRRON',
        'MSG ,Y54,RFI 3280 Reply - Only ORD affected,{^%3}-',
        time: t0.add(const Duration(hours: 2)),
      ),
    )!;
    threads = buildRfiThreads([root, claim, answer]);
    expect(threads.single.status, RfiStatus.answered);
    expect(threads.single.unclaimed, isFalse);

    // Unclaimed when answered without a claim
    final unclaimedThreads = buildRfiThreads([root, answer]);
    expect(unclaimedThreads.single.status, RfiStatus.answered);
    expect(unclaimedThreads.single.unclaimed, isTrue);

    // Closed requires exact case-sensitive "Closed*"
    final wrongCaseClose = RfiItem.from(
      4,
      3317,
      _msg(
        'KD9DSS',
        '@AMRRON',
        'MSG ,A13,RFI 3280 Reply - closed*,{^%3}-',
        time: t0.add(const Duration(hours: 3)),
      ),
    )!;
    expect(
      buildRfiThreads([root, answer, wrongCaseClose]).single.status,
      RfiStatus.answered,
    );

    final close = RfiItem.from(
      5,
      3318,
      _msg(
        'KD9DSS',
        '@AMRRON',
        'MSG ,A14,RFI 3280 Reply - Closed*,{^%3}-',
        time: t0.add(const Duration(hours: 4)),
      ),
    )!;
    threads = buildRfiThreads([root, claim, answer, close]);
    expect(threads.single.status, RfiStatus.closed);

    // Thread-level UTC date filter pulls in the whole thread if reply is in range
    final filter = RfiFilter(fromDateUtc: DateTime.utc(2026, 11, 14));
    expect(filter.matchesDate(threads.single), isTrue);

    final counts = countRfiStatuses(threads);
    expect(counts.closedCount, 1);
    expect(counts.notClosedCount, 0);
  });

  test('presence tracks 8h On Watch, 7-8h reminder, and Signed Out', () {
    final now = DateTime.utc(2026, 11, 15, 20, 0);
    final messages = [
      (
        1,
        100,
        _msg(
          'KD9DSS',
          '@WATCHER',
          'MSG ,A01,WF CHECKIN,{^%3}',
          time: now.subtract(const Duration(minutes: 51)),
        ),
      ),
      (
        2,
        101,
        _msg(
          'KF0SOY',
          '@WATCHER',
          'MSG ,A02,WF CHECKIN,{^%3}',
          time: now.subtract(const Duration(hours: 7, minutes: 30)),
        ),
      ),
      (
        3,
        102,
        _msg(
          'W0OLD',
          '@WATCHER',
          'MSG ,A03,WF CHECKIN,{^%3}',
          time: now.subtract(const Duration(hours: 9)),
        ),
      ),
      (
        4,
        103,
        _msg(
          'KI6QDB',
          '@WATCHER',
          'MSG ,A04,CHECKING OUT*,{^%3}',
          time: now.subtract(const Duration(hours: 2)),
        ),
      ),
    ];

    final presence = computePresence(messages, now: now);
    expect(presence.onWatch.map((e) => e.callsign), ['KD9DSS', 'KF0SOY']);
    expect(presence.onWatch.first.formatElapsed(now), '00d 00h 51m');
    expect(presence.signedOut.map((e) => e.callsign), ['KI6QDB']);

    expect(needsCheckInReminder(presence.onWatch, 'KF0SOY', now), isTrue);
    expect(needsCheckInReminder(presence.onWatch, 'KD9DSS', now), isFalse);
  });

  test('extracts Watcher Notices and excludes them from RFI items', () {
    final now = DateTime.utc(2026, 11, 15, 20, 0);
    final entry = _msg(
      'W0IFM',
      '@WATCHER',
      'MSG ,B01,Notice* Shift handoff at 2100 UTC,{^%3}',
      time: now.subtract(const Duration(hours: 1)),
    );
    expect(RfiItem.from(1, 200, entry), isNull);
    final notices = extractWatcherNotices(
      [(1, 200, entry)],
      window: const Duration(hours: 24),
      now: now,
    );
    expect(notices, hasLength(1));
    expect(notices.single.sender, 'W0IFM');
    expect(notices.single.text, contains('Shift handoff'));
  });

  test('builds Activity Report with roster stars and Answered DESC sorting', () {
    final t = DateTime.utc(2026, 11, 15, 15, 0);
    final items = [
      RfiItem.from(
        1,
        1,
        _msg('KD9DSS', '@AMRRON', 'MSG ,A01,RFI 1 Reply - I got this,{^%3}-', time: t),
      )!,
      RfiItem.from(
        2,
        2,
        _msg('KD9DSS', '@AMRRON', 'MSG ,A02,RFI 1 Reply - Confirmed,{^%3}-', time: t),
      )!,
      RfiItem.from(
        3,
        3,
        _msg('K8DDD', '@AMRRON', 'MSG ,A03,RFI 2 Reply - Confirmed,{^%3}-', time: t),
      )!,
    ];
    final roster = const [
      WatcherMember(callsign: 'KD9DSS', name: 'Rich', group: '@WATCHER'),
      WatcherMember(callsign: 'KC1VXQ', name: 'Mark', group: '@WATCHER'),
    ];
    final report = buildActivityReport(items: items, roster: roster);
    expect(report.map((r) => r.callsign), ['KD9DSS', 'K8DDD', 'KC1VXQ']);
    expect(report[0].inRoster, isTrue);
    expect(report[0].claimed, 1);
    expect(report[0].answered, 1);
    expect(report[1].inRoster, isFalse);
    expect(report[1].name, '');
    expect(report[2].inRoster, isTrue);
    expect(report[2].answered, 0);
  });

  test('formats RFI thread for TX file and persists roster prefs', () async {
    SharedPreferences.setMockInitialValues({});
    await WatchFloorPrefs.saveRoster(const [
      WatcherMember(callsign: 'KD9DSS', name: 'Rich', group: '@WATCHER'),
    ]);
    final loaded = await WatchFloorPrefs.loadRoster();
    expect(loaded.single.name, 'Rich');

    final root = RfiItem.from(
      1,
      3280,
      _msg('KD9DSS', '@AMRRON', 'MSG ,W19,RFI 3280 - Ground stop?,{^%3}+'),
    )!;
    final answer = RfiItem.from(
      2,
      3312,
      _msg('K8DDD', '@AMRRON', 'MSG ,Y54,RFI 3280 Reply - Only ORD,{^%3}-'),
    )!;
    final formatted = formatThreadForTx(
      RfiThread(root: root, replies: [answer]),
    );
    expect(formatted, contains('RFI 3280'));
    expect(formatted, contains('Only ORD'));
  });

  testWidgets('RfiThreadDetailScreen renders actions and highlights', (
    tester,
  ) async {
    final root = RfiItem.from(
      1,
      3280,
      _msg('KD9DSS', '@AMRRON', 'MSG ,W19,RFI 3280 - Ground stop?,{^%3}+'),
    )!;
    final close = RfiItem.from(
      2,
      3318,
      _msg('KD9DSS', '@AMRRON', 'MSG ,A14,RFI 3280 Reply - Closed*,{^%3}-'),
    )!;
    final thread = RfiThread(root: root, replies: [close]);

    await tester.pumpWidget(
      MaterialApp(
        home: RfiThreadDetailScreen(
          thread: thread,
          myCallsign: 'KV4S',
          onClaim: () async {},
          onAnswer: () async {},
          onClose: () async {},
          onSaveToTx: () async {},
        ),
      ),
    );
    expect(find.text('RFI 3280 · Closed'), findsOneWidget);
    expect(find.text('I Got This'), findsOneWidget);
    expect(find.text('Answer'), findsOneWidget);
    expect(find.text('Close'), findsOneWidget);
    expect(find.text('Save to TX'), findsOneWidget);
  });
}
