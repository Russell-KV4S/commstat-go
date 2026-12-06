import 'package:commstat_go/mail_message.dart';
import 'package:commstat_go/traffic.dart';
import 'package:flutter_test/flutter_test.dart';

TrafficEntry _entry(String sender, String target, String body) => TrafficEntry(
  time: DateTime.utc(2026, 12, 6, 3, 17),
  kind: TrafficKind.message,
  sender: sender,
  target: target,
  body: body,
  raw: '$sender: $target $body',
);

void main() {
  test('wire body marks radio and Internet origin and encodes newlines', () {
    expect(
      mailBody('D17', 'HELLO\nTHERE', internet: false),
      'MSG ,D17,HELLO||THERE,{^%}',
    );
    expect(mailBody('D17', 'HI', internet: true), 'MSG ,D17,HI,{^%3}');
    expect(encodeMailText('caf\u00e9 ok'), 'caf  ok');
  });

  test('decodes CommStat messages from radio and the Internet', () {
    for (final marker in ['{^%}', '{^%3}']) {
      final message = MailMessage.from(
        1,
        _entry('KV4S', 'N0CALL', 'MSG ,D17,LINE ONE||LINE TWO,$marker'),
      )!;
      expect(message.messageId, 'D17');
      expect(message.text, 'LINE ONE\nLINE TWO');
    }
  });

  test('decodes plain JS8Call messages and keeps commas in text', () {
    final plain = MailMessage.from(
      2,
      _entry('KV4S', '@NET', 'MSG CHECK IN, OK'),
    )!;
    expect(plain.messageId, '');
    expect(plain.text, 'CHECK IN, OK');
    final commas = MailMessage.from(
      3,
      _entry('KV4S', '@NET', 'MSG ,A01,ONE, TWO, THREE,{^%}'),
    )!;
    expect(commas.text, 'ONE, TWO, THREE');
  });

  test('files messages into folders for the operator', () {
    MailFolder? folder(String from, String to) =>
        MailMessage.from(1, _entry(from, to, 'MSG HI'))!.folder('KV4S');
    expect(folder('N0CALL', 'KV4S'), MailFolder.inbox);
    expect(folder('N0CALL', '@MAGNET'), MailFolder.groups);
    expect(folder('KV4S', 'N0CALL'), MailFolder.sent);
    expect(folder('KV4S/P', '@MAGNET'), MailFolder.sent);
    expect(folder('N0CALL', 'W1AW'), isNull);
  });

  test('validates recipient and text', () {
    expect(validateMailTarget('n0call'), isNull);
    expect(validateMailTarget('@magnet'), isNull);
    expect(validateMailTarget('@TOOLONGGROUP'), isNotNull);
    expect(validateMailTarget(''), isNotNull);
    expect(validateMailText('  '), isNotNull);
    expect(validateMailText('x' * 501), isNotNull);
    expect(validateMailText('hello'), isNull);
  });

  test('received message traffic is classified as a message', () {
    final entry = TrafficEntry.fromPacket({
      'type': 'RX.DIRECTED',
      'value': 'N0CALL: KV4S MSG ,D17,HELLO,{^%}',
      'params': {'FROM': 'N0CALL', 'TO': 'KV4S'},
    }, DateTime.utc(2026, 12, 6))!;
    expect(entry.kind, TrafficKind.message);
    expect(entry.target, 'KV4S');
  });
}
