import 'package:commstat_go/news_feed.dart';
import 'package:commstat_go/traffic.dart';
import 'package:flutter_test/flutter_test.dart';

TrafficEntry entry(
  TrafficKind kind,
  String body, {
  TrafficSource source = TrafficSource.js8,
}) => TrafficEntry(
  time: DateTime.utc(2026, 12, 17, 20),
  kind: kind,
  source: source,
  sender: 'N0TST',
  target: '@GRP',
  body: body,
  raw: body,
);

void main() {
  test('both copies of a split message carry one key', () {
    final radio = entry(TrafficKind.message, 'MSG ,U05,SHORT,{^%}');
    final internet = entry(TrafficKind.message, 'MSG ,U05,SHORT||MORE,{^%3}');
    expect(radio.splitKey, 'M:U05');
    expect(internet.splitKey, radio.splitKey);
  });

  test('both copies of a split report and incident carry one key', () {
    expect(
      entry(TrafficKind.report, ',EM63,1,U05,+,SHORT,{&%}').splitKey,
      entry(TrafficKind.report, ',EM63,1,U05,+,SHORT||MORE,{&%3}').splitKey,
    );
    expect(
      entry(TrafficKind.directed, ',EM63,6,U05,1,SHORT,{##}').splitKey,
      'I:U05',
    );
  });

  test('ordinary text has no key', () {
    expect(entry(TrafficKind.directed, 'HELLO THERE').splitKey, isNull);
    expect(entry(TrafficKind.message, 'MSG SEE YOU').splitKey, isNull);
  });

  test('alert words match whole words once', () {
    const headlines = [
      Headline('Flood warning for Ohio River', null),
      Headline('Floodlights installed', null),
      Headline('POWER   OUTAGE hits city', null),
    ];
    final seen = <String>{};
    expect(
      [
        for (final (headline, word) in keywordMatches(headlines, [
          'flood',
          'power outage',
        ], seen))
          '$word: ${headline.title}',
      ],
      [
        'flood: Flood warning for Ohio River',
        'power outage: POWER   OUTAGE hits city',
      ],
    );
    expect(keywordMatches(headlines, ['flood'], seen), isEmpty);
  });
}
