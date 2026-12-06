import 'statrep.dart';
import 'traffic.dart';

const maxMailLength = 500;

enum MailFolder { inbox, groups, sent }

/// A message as shown in the mailbox, decoded from traffic.
class MailMessage {
  const MailMessage(this.rowId, this.entry, this.messageId, this.text);

  final int rowId;
  final TrafficEntry entry;

  /// The sender's short id (hour letter and minute); empty for plain JS8Call text.
  final String messageId;
  final String text;

  // CommStat format: MSG ,ID,text,{^%} (or {^%3} when it came from the Internet).
  static final _commstat = RegExp(
    r'^MSG\s+,([^,]*),(.*?)(?:\s*,\{\^%3?\}[+-]?)?$',
    caseSensitive: false,
    dotAll: true,
  );
  // What a JS8Call user types: MSG some text
  static final _plain = RegExp(
    r'^MSG\s+(.+)$',
    caseSensitive: false,
    dotAll: true,
  );

  static MailMessage? from(int rowId, TrafficEntry entry) {
    final body = entry.body.trim();
    final structured = _commstat.firstMatch(body);
    if (structured != null) {
      return MailMessage(
        rowId,
        entry,
        structured[1]!.trim(),
        decodeMailText(structured[2]!),
      );
    }
    final plain = _plain.firstMatch(body);
    if (plain == null) return null;
    return MailMessage(rowId, entry, '', decodeMailText(plain[1]!));
  }

  bool get toGroup => entry.target.startsWith('@');

  bool sentBy(String me) => me.isNotEmpty && _same(entry.sender, me);

  bool addressedTo(String me) =>
      me.isNotEmpty && !toGroup && _same(entry.target, me);

  MailFolder? folder(String me) {
    if (sentBy(me)) return MailFolder.sent;
    if (addressedTo(me)) return MailFolder.inbox;
    if (toGroup) return MailFolder.groups;
    return null;
  }

  static bool _same(String a, String b) =>
      a.split('/').first.toUpperCase() == b.split('/').first.toUpperCase();
}

/// Newlines travel as "||".
String decodeMailText(String wire) => wire.replaceAll('||', '\n').trim();

/// Newlines become "||" and anything outside printable ASCII becomes a space.
String encodeMailText(String text) => text
    .replaceAll('\r\n', '||')
    .replaceAll('\n', '||')
    .replaceAll('\r', '||')
    .replaceAll(RegExp(r'[^ -~]+'), ' ')
    .trim();

/// The message body as it goes on the wire. Radio carries the callsign of
/// JS8Call itself; [internet] marks a message that did not go by radio.
String mailBody(String id, String text, {required bool internet}) =>
    'MSG ,$id,${encodeMailText(text)},{^%${internet ? '3' : ''}}';

String? validateMailTarget(String value) {
  final target = value.trim().toUpperCase();
  if (target.isEmpty) return 'Enter a callsign or @GROUP';
  return targetPattern.hasMatch(target)
      ? null
      : 'Use a callsign or @GROUP (up to 8 letters or digits)';
}

String? validateMailText(String value) {
  final encoded = encodeMailText(value);
  if (encoded.isEmpty) return 'Enter a message';
  return encoded.length > maxMailLength
      ? 'At most $maxMailLength characters once encoded'
      : null;
}
