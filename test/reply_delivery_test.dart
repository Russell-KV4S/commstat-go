import 'package:commstat_go/channel_badge.dart';
import 'package:commstat_go/mailbox_screen.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a reply defaults to the way the message arrived', () {
    expect(replyDelivery(Channel.internet), MailDelivery.internet);
    expect(replyDelivery(Channel.radio), MailDelivery.radio);
    expect(replyDelivery(Channel.both), MailDelivery.both);
    expect(replyDelivery(null), MailDelivery.radio);
  });
}
