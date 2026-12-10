import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'mail_message.dart';
import 'statrep.dart';
import 'traffic.dart';

const minRfiLength = 4;
const maxRfiLength = 1500;
const wfCheckInText = 'WF CHECKING IN*';
const wfCheckOutText = 'WF CHECKING OUT*';
const watcherNoticePrefix = 'Notice*';
const rfiClaimText = 'I got this';
const rfiCloseText = 'Closed*';

enum RfiKind { none, request, reply }

enum RfiStatus {
  newRfi('New'),
  inProcess('In Process'),
  answered('Answered'),
  closed('Closed');

  const RfiStatus(this.label);
  final String label;
}

enum RfiStatusFilter {
  all('All'),
  newRfi('New'),
  inProcess('In Process'),
  notClosed('Not Closed'),
  closed('Closed');

  const RfiStatusFilter(this.label);
  final String label;
}

final _wireMarker = RegExp(r',\{\^%3?\}([+-])\s*$', caseSensitive: false);
final _rfiTag = RegExp(r'\bRFI\s+(\d+|[A-Y]\d{2})\b', caseSensitive: false);
final _rfiRequestPrefix = RegExp(
  r'^RFI\s+(\d+|[A-Y]\d{2})\s*-\s*',
  caseSensitive: false,
);
final _rfiReplyPrefix = RegExp(
  r'^RFI(?:\s+(\d+|[A-Y]\d{2}))?\s+Reply\s*-\s*',
  caseSensitive: false,
);
final _claimPhrase = RegExp(
  r'^(?:i\s+got\s+this|got\s+this|claiming(?:\s+this)?|claimed|i\x27?ll\s+take\s+this|taking\s+this)\b',
  caseSensitive: false,
);
final _checkInCmd = RegExp(
  r'^WF\s+CHECK(?:ING)?\s*IN\b',
  caseSensitive: false,
);
final _checkOutCmd = RegExp(
  r'^(?:WF\s+)?CHECK(?:ING)?\s*OUT\b',
  caseSensitive: false,
);
final _noticeCmd = RegExp(r'^Notice\*\s*', caseSensitive: false);

/// Classifies whether a traffic entry is an RFI request (`+`), RFI reply (`-`),
/// or neither, matching desktop CommStat (`rfi.py` / `little_gucci.py`).
RfiKind rfiKindOf(TrafficEntry entry) {
  final body = entry.body.trim();
  final marker = _wireMarker.firstMatch(body);
  if (marker != null) {
    return marker[1] == '+' ? RfiKind.request : RfiKind.reply;
  }
  final mail = MailMessage.from(0, entry);
  final text = (mail?.text ?? body).trim();
  if (_rfiReplyPrefix.hasMatch(text)) return RfiKind.reply;
  if (_rfiRequestPrefix.hasMatch(text)) return RfiKind.request;
  return RfiKind.none;
}

/// Wire body for a new RFI request (Internet-only `{^%3}+`).
String rfiRequestBody(String msgId, String text) =>
    'MSG ,$msgId,${encodeMailText(text)},{^%3}+';

/// Wire body for an RFI reply (Internet-only `{^%3}-`).
String rfiReplyBody(String msgId, String rfiTag, String text) {
  final prefix = rfiTag.trim().isEmpty ? 'RFI' : rfiTag.trim();
  return 'MSG ,$msgId,$prefix Reply - ${encodeMailText(text)},{^%3}-';
}

String? validateRfiGroup(String? value) {
  final target = (value ?? '').trim().toUpperCase();
  if (target.isEmpty) return 'Select a @GROUP';
  if (!target.startsWith('@') || !targetPattern.hasMatch(target)) {
    return 'Use a @GROUP (up to 8 letters or digits)';
  }
  return null;
}

String? validateRfiText(String? value) {
  final encoded = encodeMailText(value ?? '');
  if (encoded.length < minRfiLength) {
    return 'Enter at least $minRfiLength characters';
  }
  if (encoded.length > maxRfiLength) {
    return 'At most $maxRfiLength characters once encoded';
  }
  return null;
}

String _stripReplyPrefix(String text) =>
    text.trim().replaceFirst(_rfiReplyPrefix, '').trim();

/// True when a reply is a Watch Floor claim (e.g. "I got this").
bool isRfiClaim(String text) {
  final inner = _stripReplyPrefix(text);
  if (inner.isEmpty) return false;
  if (isRfiClose(text)) return false;
  return _claimPhrase.hasMatch(inner);
}

/// True when a reply contains the exact string `Closed*` (case-sensitive).
bool isRfiClose(String text) => text.contains(rfiCloseText);

String baseCallsign(String call) => call.split('/').first.trim().toUpperCase();

/// One RFI request or reply extracted from the traffic log.
class RfiItem {
  const RfiItem({
    required this.rowId,
    required this.globalId,
    required this.entry,
    required this.msgId,
    required this.text,
    required this.kind,
    required this.refTag,
  });

  final int rowId;
  final int? globalId;
  final TrafficEntry entry;
  final String msgId;
  final String text;
  final RfiKind kind;

  /// Numeric global ID or short msg ID parsed from `RFI <tag>` if present.
  final String refTag;

  bool get isClaim => kind == RfiKind.reply && isRfiClaim(text);
  bool get isClose => kind == RfiKind.reply && isRfiClose(text);
  bool get isAnswer => kind == RfiKind.reply && !isClaim && !isClose;

  /// Tag to quote when replying to this RFI (`RFI 3280` or `RFI W19`).
  String get replyTag {
    if (globalId != null && globalId! > 0) return 'RFI $globalId';
    if (refTag.isNotEmpty) return 'RFI $refTag';
    if (msgId.isNotEmpty) return 'RFI $msgId';
    return 'RFI';
  }

  static RfiItem? from(int rowId, int? globalId, TrafficEntry entry) {
    final kind = rfiKindOf(entry);
    if (kind == RfiKind.none) return null;
    final mail = MailMessage.from(rowId, entry);
    final text = mail?.text ?? entry.body.trim();
    if (_noticeCmd.hasMatch(text) ||
        _checkInCmd.hasMatch(text) ||
        _checkOutCmd.hasMatch(text)) {
      return null;
    }
    final match = _rfiTag.firstMatch(text);
    final ref = match != null
        ? match[1]!.toUpperCase()
        : (kind == RfiKind.request && globalId != null && globalId > 0
              ? '$globalId'
              : '');
    return RfiItem(
      rowId: rowId,
      globalId: globalId,
      entry: entry,
      msgId: mail?.messageId.toUpperCase() ?? '',
      text: text,
      kind: kind,
      refTag: ref,
    );
  }
}

/// An RFI request grouped with all of its matching replies.
class RfiThread {
  RfiThread({required this.root, required List<RfiItem> replies})
    : replies = List.unmodifiable(replies);

  /// The originating RFI request, or null if only orphan replies exist.
  final RfiItem? root;
  final List<RfiItem> replies;

  List<RfiItem> get allItems => [?root, ...replies];

  String get target =>
      root?.entry.target ??
      (replies.isNotEmpty ? replies.first.entry.target : '');

  String get originator => root?.entry.sender ?? '';

  int? get globalId =>
      root?.globalId ??
      (root != null ? int.tryParse(root!.refTag) : null) ??
      (replies.isNotEmpty ? int.tryParse(replies.first.refTag) : null);

  String get origMsgId =>
      root?.msgId ?? (replies.isNotEmpty ? replies.first.refTag : '');

  String get replyTag {
    if (root != null) return root!.replyTag;
    final gid = globalId;
    if (gid != null && gid > 0) return 'RFI $gid';
    if (replies.isNotEmpty && replies.first.refTag.isNotEmpty) {
      return 'RFI ${replies.first.refTag}';
    }
    return 'RFI';
  }

  DateTime get latestTime {
    var latest = allItems.first.entry.time;
    for (final item in allItems.skip(1)) {
      if (item.entry.time.isAfter(latest)) latest = item.entry.time;
    }
    return latest;
  }

  RfiStatus get status {
    if (replies.any((r) => r.isClose)) return RfiStatus.closed;
    if (replies.isEmpty) return RfiStatus.newRfi;
    if (replies.every((r) => r.isClaim)) return RfiStatus.inProcess;
    return RfiStatus.answered;
  }

  /// True when answers exist without any prior claim (PDF §4.1).
  bool get unclaimed =>
      replies.any((r) => r.isAnswer) && !replies.any((r) => r.isClaim);

  String idLabelFor(RfiItem item) {
    if (item.kind == RfiKind.request) return item.msgId;
    final orig = origMsgId;
    if (orig.isNotEmpty && item.msgId.isNotEmpty) return '$orig / ${item.msgId}';
    return item.msgId.isNotEmpty ? item.msgId : orig;
  }
}

/// Groups RFI requests and replies into threads, newest activity first.
List<RfiThread> buildRfiThreads(List<RfiItem> items) {
  final chronological = [...items]
    ..sort((a, b) {
      final cmp = a.entry.time.compareTo(b.entry.time);
      return cmp != 0 ? cmp : a.rowId.compareTo(b.rowId);
    });

  final roots = <RfiItem>[];
  final repliesByRoot = <int, List<RfiItem>>{};
  final byGlobalId = <String, int>{};
  final byGroupMsgId = <String, int>{};
  final byMsgId = <String, int>{};
  final orphanReplies = <String, List<RfiItem>>{};

  for (final item in chronological) {
    if (item.kind == RfiKind.request) {
      final idx = roots.length;
      roots.add(item);
      repliesByRoot[idx] = [];
      final gid = item.globalId?.toString() ??
          (int.tryParse(item.refTag) != null ? item.refTag : '');
      if (gid.isNotEmpty) byGlobalId[gid] = idx;
      if (item.msgId.isNotEmpty) {
        byGroupMsgId['${item.entry.target.toUpperCase()}|${item.msgId}'] = idx;
        byMsgId[item.msgId] = idx;
      }
    }
  }

  for (final item in chronological) {
    if (item.kind != RfiKind.reply) continue;
    int? rootIdx;
    final ref = item.refTag.toUpperCase();
    if (ref.isNotEmpty) {
      rootIdx = byGlobalId[ref];
      rootIdx ??= byGroupMsgId['${item.entry.target.toUpperCase()}|$ref'];
      rootIdx ??= byMsgId[ref];
    }
    if (rootIdx != null) {
      repliesByRoot[rootIdx]!.add(item);
    } else {
      final key =
          '${item.entry.target.toUpperCase()}|${ref.isNotEmpty ? ref : 'row:${item.rowId}'}';
      (orphanReplies[key] ??= []).add(item);
    }
  }

  final threads = <RfiThread>[
    for (var i = 0; i < roots.length; i++)
      RfiThread(root: roots[i], replies: repliesByRoot[i]!),
    for (final group in orphanReplies.values)
      RfiThread(root: null, replies: group),
  ];
  threads.sort((a, b) => b.latestTime.compareTo(a.latestTime));
  return threads;
}

class RfiFilter {
  const RfiFilter({
    this.status = RfiStatusFilter.all,
    this.fromDateUtc,
    this.toDateUtc,
    this.from = '',
    this.target = '',
    this.gid = '',
    this.rfiId = '',
    this.message = '',
  });

  final RfiStatusFilter status;
  final DateTime? fromDateUtc;
  final DateTime? toDateUtc;
  final String from, target, gid, rfiId, message;

  bool matchesDate(RfiThread thread) {
    if (fromDateUtc == null && toDateUtc == null) return true;
    final start = fromDateUtc == null
        ? null
        : DateTime.utc(fromDateUtc!.year, fromDateUtc!.month, fromDateUtc!.day);
    final end = toDateUtc == null
        ? null
        : DateTime.utc(
            toDateUtc!.year,
            toDateUtc!.month,
            toDateUtc!.day,
            23,
            59,
            59,
            999,
          );
    // Thread-level date filter (PDF §3.1): if any message in the thread falls
    // in the range, the whole thread is shown.
    return thread.allItems.any((item) {
      final t = item.entry.time.toUtc();
      if (start != null && t.isBefore(start)) return false;
      if (end != null && t.isAfter(end)) return false;
      return true;
    });
  }

  bool matchesColumns(RfiThread thread) {
    final f = from.trim().toUpperCase();
    final t = target.trim().toUpperCase();
    final g = gid.trim();
    final r = rfiId.trim().toUpperCase();
    final m = message.trim().toUpperCase();
    if (f.isEmpty && t.isEmpty && g.isEmpty && r.isEmpty && m.isEmpty) {
      return true;
    }
    return thread.allItems.any((item) {
      if (f.isNotEmpty && !item.entry.sender.toUpperCase().contains(f)) {
        return false;
      }
      if (t.isNotEmpty && !item.entry.target.toUpperCase().contains(t)) {
        return false;
      }
      if (g.isNotEmpty) {
        final itemGid =
            item.globalId?.toString() ?? thread.globalId?.toString() ?? '';
        if (!itemGid.contains(g)) return false;
      }
      if (r.isNotEmpty) {
        final idLabel = thread.idLabelFor(item).toUpperCase();
        if (!idLabel.contains(r) && !item.refTag.toUpperCase().contains(r)) {
          return false;
        }
      }
      if (m.isNotEmpty && !item.text.toUpperCase().contains(m)) {
        return false;
      }
      return true;
    });
  }

  bool matchesStatus(RfiThread thread) => switch (status) {
    RfiStatusFilter.all => true,
    RfiStatusFilter.newRfi => thread.status == RfiStatus.newRfi,
    RfiStatusFilter.inProcess => thread.status == RfiStatus.inProcess,
    RfiStatusFilter.notClosed => thread.status != RfiStatus.closed,
    RfiStatusFilter.closed => thread.status == RfiStatus.closed,
  };
}

({int newCount, int inProcessCount, int notClosedCount, int closedCount})
countRfiStatuses(Iterable<RfiThread> threads) {
  var newCount = 0, inProcessCount = 0, notClosedCount = 0, closedCount = 0;
  for (final thread in threads) {
    switch (thread.status) {
      case RfiStatus.newRfi:
        newCount++;
        notClosedCount++;
      case RfiStatus.inProcess:
        inProcessCount++;
        notClosedCount++;
      case RfiStatus.answered:
        notClosedCount++;
      case RfiStatus.closed:
        closedCount++;
    }
  }
  return (
    newCount: newCount,
    inProcessCount: inProcessCount,
    notClosedCount: notClosedCount,
    closedCount: closedCount,
  );
}

// ---- Watch Floor Presence & Notices -----------------------------------------

class PresenceEntry {
  const PresenceEntry({
    required this.callsign,
    required this.lastSeen,
    required this.onWatch,
  });

  final String callsign;
  final DateTime lastSeen;
  final bool onWatch;

  Duration elapsed(DateTime now) {
    final diff = now.toUtc().difference(lastSeen.toUtc());
    return diff.isNegative ? Duration.zero : diff;
  }

  String formatElapsed(DateTime now) {
    final d = elapsed(now);
    final days = d.inDays.toString().padLeft(2, '0');
    final hours = (d.inHours % 24).toString().padLeft(2, '0');
    final mins = (d.inMinutes % 60).toString().padLeft(2, '0');
    return '${days}d ${hours}h ${mins}m';
  }
}

/// Computes On Watch (checked in within 8 hours) and Signed Out lists.
({List<PresenceEntry> onWatch, List<PresenceEntry> signedOut}) computePresence(
  List<(int, int?, TrafficEntry)> messages, {
  DateTime? now,
  Duration? signedOutWindow = const Duration(hours: 48),
}) {
  final current = (now ?? DateTime.now()).toUtc();
  final latest = <String, ({DateTime time, bool checkIn, String call})>{};

  for (final (id, _, entry) in messages) {
    final text = (MailMessage.from(id, entry)?.text ?? entry.body).trim();
    final isIn = _checkInCmd.hasMatch(text);
    final isOut = !isIn && _checkOutCmd.hasMatch(text);
    if (!isIn && !isOut) continue;
    final base = baseCallsign(entry.sender);
    if (base.isEmpty) continue;
    final prev = latest[base];
    if (prev == null || entry.time.isAfter(prev.time)) {
      latest[base] = (time: entry.time.toUtc(), checkIn: isIn, call: base);
    }
  }

  final onWatch = <PresenceEntry>[];
  final signedOut = <PresenceEntry>[];
  for (final event in latest.values) {
    final age = current.difference(event.time);
    if (event.checkIn) {
      if (age <= const Duration(hours: 8)) {
        onWatch.add(
          PresenceEntry(
            callsign: event.call,
            lastSeen: event.time,
            onWatch: true,
          ),
        );
      }
    } else if (signedOutWindow == null || age <= signedOutWindow) {
      signedOut.add(
        PresenceEntry(
          callsign: event.call,
          lastSeen: event.time,
          onWatch: false,
        ),
      );
    }
  }
  onWatch.sort((a, b) => b.lastSeen.compareTo(a.lastSeen));
  signedOut.sort((a, b) => b.lastSeen.compareTo(a.lastSeen));
  return (onWatch: onWatch, signedOut: signedOut);
}

/// True when the operator is On Watch and between 7 and 8 hours since Check In.
bool needsCheckInReminder(
  List<PresenceEntry> onWatch,
  String myCallsign,
  DateTime now,
) {
  final me = baseCallsign(myCallsign);
  if (me.isEmpty) return false;
  for (final entry in onWatch) {
    if (baseCallsign(entry.callsign) == me) {
      final age = entry.elapsed(now);
      return age >= const Duration(hours: 7) && age <= const Duration(hours: 8);
    }
  }
  return false;
}

class WatcherNotice {
  const WatcherNotice({
    required this.rowId,
    required this.sender,
    required this.target,
    required this.time,
    required this.text,
  });

  final int rowId;
  final String sender, target, text;
  final DateTime time;
}

List<WatcherNotice> extractWatcherNotices(
  List<(int, int?, TrafficEntry)> messages, {
  String? watcherGroup,
  Duration? window,
  DateTime? now,
}) {
  final current = (now ?? DateTime.now()).toUtc();
  final groupFilter = (watcherGroup ?? '').trim().toUpperCase();
  final notices = <WatcherNotice>[];
  for (final (id, _, entry) in messages) {
    final text = (MailMessage.from(id, entry)?.text ?? entry.body).trim();
    if (!_noticeCmd.hasMatch(text)) continue;
    if (groupFilter.isNotEmpty &&
        entry.target.trim().toUpperCase() != groupFilter) {
      continue;
    }
    if (window != null && current.difference(entry.time.toUtc()) > window) {
      continue;
    }
    notices.add(
      WatcherNotice(
        rowId: id,
        sender: entry.sender,
        target: entry.target,
        time: entry.time.toUtc(),
        text: text,
      ),
    );
  }
  notices.sort((a, b) => b.time.compareTo(a.time));
  return notices;
}

// ---- Roster & Preferences ---------------------------------------------------

class WatcherMember {
  const WatcherMember({
    required this.callsign,
    required this.name,
    this.group = '',
  });

  final String callsign, name, group;

  Map<String, Object?> toJson() => {
    'callsign': callsign,
    'name': name,
    'group': group,
  };

  factory WatcherMember.fromJson(Map<String, Object?> json) => WatcherMember(
    callsign: (json['callsign'] as String? ?? '').trim().toUpperCase(),
    name: (json['name'] as String? ?? '').trim(),
    group: (json['group'] as String? ?? '').trim().toUpperCase(),
  );
}

class WatchFloorPrefs {
  static const _rosterKey = 'watch_floor_roster';
  static const _groupKey = 'watch_floor_group';
  static const _fromDateKey = 'watch_floor_from_date';
  static const _noticeHoursKey = 'watch_floor_notice_hours';

  static Future<List<WatcherMember>> loadRoster() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_rosterKey);
    if (raw == null || raw.isEmpty) return const [];
    try {
      final list = jsonDecode(raw) as List<dynamic>;
      return [
        for (final item in list)
          if (item is Map<String, Object?>) WatcherMember.fromJson(item),
      ]..sort((a, b) => a.callsign.compareTo(b.callsign));
    } catch (_) {
      return const [];
    }
  }

  static Future<void> saveRoster(List<WatcherMember> members) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _rosterKey,
      jsonEncode(members.map((m) => m.toJson()).toList()),
    );
  }

  static Future<String> loadWatcherGroup() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_groupKey) ?? '@WATCHER';
  }

  static Future<void> saveWatcherGroup(String group) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_groupKey, group.trim().toUpperCase());
  }

  static Future<DateTime?> loadFromDate() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_fromDateKey);
    if (raw == null || raw.isEmpty) return null;
    return DateTime.tryParse('${raw}T00:00:00Z');
  }

  static Future<void> saveFromDate(DateTime? date) async {
    final prefs = await SharedPreferences.getInstance();
    if (date == null) {
      await prefs.remove(_fromDateKey);
    } else {
      await prefs.setString(
        _fromDateKey,
        date.toUtc().toIso8601String().substring(0, 10),
      );
    }
  }

  static Future<int> loadNoticeWindowHours() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getInt(_noticeHoursKey) ?? 24;
  }

  static Future<void> saveNoticeWindowHours(int hours) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_noticeHoursKey, hours);
  }
}

// ---- Activity Report --------------------------------------------------------

class ActivityRow {
  const ActivityRow({
    required this.callsign,
    required this.name,
    required this.inRoster,
    required this.claimed,
    required this.answered,
    required this.lastHeard,
  });

  final String callsign, name;
  final bool inRoster;
  final int claimed, answered;
  final DateTime? lastHeard;
}

/// Builds the Watcher Activity Report for the given UTC date range (PDF §5.4).
List<ActivityRow> buildActivityReport({
  required List<RfiItem> items,
  required List<WatcherMember> roster,
  DateTime? fromDateUtc,
  DateTime? toDateUtc,
}) {
  final start = fromDateUtc == null
      ? null
      : DateTime.utc(fromDateUtc.year, fromDateUtc.month, fromDateUtc.day);
  final end = toDateUtc == null
      ? null
      : DateTime.utc(
          toDateUtc.year,
          toDateUtc.month,
          toDateUtc.day,
          23,
          59,
          59,
          999,
        );

  final rosterMap = <String, WatcherMember>{
    for (final m in roster) baseCallsign(m.callsign): m,
  };
  final claimed = <String, int>{};
  final answered = <String, int>{};
  final lastHeard = <String, DateTime>{};

  for (final item in items) {
    final t = item.entry.time.toUtc();
    if (start != null && t.isBefore(start)) continue;
    if (end != null && t.isAfter(end)) continue;
    final call = baseCallsign(item.entry.sender);
    if (call.isEmpty) continue;
    final prev = lastHeard[call];
    if (prev == null || t.isAfter(prev)) lastHeard[call] = t;
    if (item.isClaim) {
      claimed[call] = (claimed[call] ?? 0) + 1;
    } else if (item.isAnswer) {
      answered[call] = (answered[call] ?? 0) + 1;
    }
  }

  final allCalls = <String>{
    ...rosterMap.keys,
    ...claimed.keys,
    ...answered.keys,
  };
  final rows = <ActivityRow>[];
  for (final call in allCalls) {
    final member = rosterMap[call];
    final c = claimed[call] ?? 0;
    final a = answered[call] ?? 0;
    if (member == null && c == 0 && a == 0) continue;
    rows.add(
      ActivityRow(
        callsign: call,
        name: member?.name ?? '',
        inRoster: member != null,
        claimed: c,
        answered: a,
        lastHeard: lastHeard[call],
      ),
    );
  }
  rows.sort((a, b) {
    final byAns = b.answered.compareTo(a.answered);
    if (byAns != 0) return byAns;
    final byClaim = b.claimed.compareTo(a.claimed);
    if (byClaim != 0) return byClaim;
    return a.callsign.compareTo(b.callsign);
  });
  return rows;
}

// ---- TX File Builder --------------------------------------------------------

String formatThreadForTx(RfiThread thread) {
  final buf = StringBuffer();
  final header = [
    thread.replyTag,
    if (thread.target.isNotEmpty) thread.target,
    if (thread.originator.isNotEmpty) 'FROM ${thread.originator}',
  ].join(' | ');
  buf.writeln('=== $header ===');
  if (thread.root != null) {
    buf.writeln(thread.root!.text.trim());
  }
  final answers = thread.replies.where((r) => r.isAnswer).toList();
  if (answers.isNotEmpty) {
    buf.writeln('--- ANSWERS ---');
    for (final reply in answers) {
      final stamp = reply.entry.time
          .toUtc()
          .toIso8601String()
          .substring(0, 16)
          .replaceFirst('T', ' ');
      buf.writeln('${reply.entry.sender} ($stamp UTC): ${_stripReplyPrefix(reply.text)}');
    }
  }
  buf.writeln();
  return buf.toString();
}

class RfiTxFile {
  static Future<File> _file() async =>
      File('${(await getApplicationSupportDirectory()).path}/rfi_tx.txt');

  static Future<String> read() async {
    final file = await _file();
    if (!await file.exists()) return '';
    return file.readAsString();
  }

  static Future<void> write(String content) async {
    final file = await _file();
    await file.writeAsString(content, flush: true);
  }

  static Future<void> appendThread(RfiThread thread) async {
    final file = await _file();
    final existing = await file.exists() ? await file.readAsString() : '';
    final sep = existing.isNotEmpty && !existing.endsWith('\n') ? '\n' : '';
    await file.writeAsString(
      '$existing$sep${formatThreadForTx(thread)}',
      flush: true,
    );
  }

  static Future<void> clear() async {
    final file = await _file();
    if (await file.exists()) await file.writeAsString('', flush: true);
  }
}
