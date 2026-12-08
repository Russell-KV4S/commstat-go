import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:commstat_go/moderation.dart';
import 'package:commstat_go/traffic.dart';

final _entry = TrafficEntry(
  time: DateTime.utc(2026, 12, 7, 15, 30),
  kind: TrafficKind.message,
  sender: 'k1abc/p',
  target: 'KV4S',
  body: 'MSG rude words',
  raw: 'K1ABC/P: KV4S MSG rude words',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await BlockList.load();
  });

  test('blocking uses the base callsign and is remembered', () async {
    await BlockList.block('k1abc/p');
    expect(BlockList.blocked.value, {'K1ABC'});
    expect(BlockList.isBlocked('K1ABC/M'), isTrue);
    expect(BlockList.isBlocked('K1ABD'), isFalse);

    BlockList.blocked.value = const {};
    await BlockList.load();
    expect(BlockList.blocked.value, {'K1ABC'});

    await BlockList.unblock('K1ABC/P');
    await BlockList.load();
    expect(BlockList.blocked.value, isEmpty);
  });

  test('the operator cannot block themself or a group', () {
    expect(canBlock('KV4S/P', 'kv4s'), isFalse);
    expect(canBlock('@AMRRON', 'KV4S'), isFalse);
    expect(canBlock('', 'KV4S'), isFalse);
    expect(canBlock('K1ABC', 'KV4S'), isTrue);
  });

  test('the report link carries the item and the reason', () {
    final link = reportLink(_entry, ReportReason.abuse);
    expect(link.scheme, 'mailto');
    expect(link.path, 'KV4S@outlook.com');
    expect(link.toString(), isNot(contains('+')));
    final body = link.queryParameters['body']!;
    expect(body, contains('Reason: Harassment or abuse'));
    expect(body, contains('From: k1abc/p'));
    expect(body, contains('K1ABC/P: KV4S MSG rude words'));
    expect(link.queryParameters['subject'], contains('abuse'));
  });

  testWidgets('Block asks first, then hides the station', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ModerationActions(entry: _entry, me: 'KV4S'),
        ),
      ),
    );
    expect(find.text('Report'), findsOneWidget);
    await tester.tap(find.text('Block K1ABC'));
    await tester.pumpAndSettle();
    expect(find.text('Block K1ABC?'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Block'));
    await tester.pumpAndSettle();
    expect(BlockList.isBlocked('K1ABC'), isTrue);
  });

  testWidgets('Report needs a reason and offers to block', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ModerationActions(entry: _entry, me: 'KV4S'),
        ),
      ),
    );
    await tester.tap(find.text('Report'));
    await tester.pumpAndSettle();
    expect(find.text('Report this item'), findsOneWidget);
    expect(find.text('Also block K1ABC'), findsOneWidget);
    final send = find.widgetWithText(FilledButton, 'Report');
    expect(tester.widget<FilledButton>(send).onPressed, isNull);
    await tester.tap(find.text('Harassment or abuse'));
    await tester.pump();
    expect(tester.widget<FilledButton>(send).onPressed, isNotNull);
  });

  testWidgets('nothing to report on the operator\'s own items', (tester) async {
    final sent = TrafficEntry(
      time: _entry.time,
      kind: TrafficKind.message,
      sender: 'KV4S',
      target: 'K1ABC',
      body: 'MSG hi',
      raw: 'KV4S: K1ABC MSG hi',
      direction: Direction.submitted,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ModerationActions(entry: sent, me: 'KV4S'),
        ),
      ),
    );
    expect(find.text('Report'), findsNothing);
  });

  testWidgets('blocked stations can be unblocked', (tester) async {
    await BlockList.block('K1ABC');
    await tester.pumpWidget(const MaterialApp(home: BlockedStationsScreen()));
    expect(find.text('K1ABC'), findsOneWidget);
    await tester.tap(find.text('Unblock'));
    await tester.pumpAndSettle();
    expect(find.textContaining('No blocked stations'), findsOneWidget);
  });
}
