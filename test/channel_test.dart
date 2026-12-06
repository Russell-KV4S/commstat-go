import 'package:commstat_go/channel_badge.dart';
import 'package:commstat_go/traffic.dart';
import 'package:flutter_test/flutter_test.dart';

TrafficEntry _e(TrafficSource s, [Direction d = Direction.received]) =>
    TrafficEntry(
      time: DateTime.utc(2026),
      kind: TrafficKind.message,
      direction: d,
      source: s,
      sender: 'KV4S',
      target: '@X',
      body: 'MSG ,A,hi,{^%}',
      raw: 'x',
    );

void main() {
  test('channels', () {
    expect(channelOf(_e(TrafficSource.js8)), Channel.radio);
    expect(channelOf(_e(TrafficSource.directedFile)), Channel.radio);
    expect(channelOf(_e(TrafficSource.backbone)), Channel.internet);
    expect(channelOf(_e(TrafficSource.local, Direction.saved)), Channel.local);
    expect(
      channelOf(_e(TrafficSource.js8, Direction.published)),
      Channel.both,
    );
  });
}
