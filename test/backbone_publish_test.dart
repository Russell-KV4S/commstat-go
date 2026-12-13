import 'package:commstat_go/backbone.dart';
import 'package:flutter_test/flutter_test.dart';

String _why(String reply) {
  try {
    BackboneClient.publishedId(reply);
  } on StateError catch (error) {
    return error.message;
  }
  return '';
}

void main() {
  test('a number is the published id', () {
    expect(BackboneClient.publishedId('4807'), 4807);
  });

  test('warns only after a long quiet spell', () {
    final last = DateTime(2026, 12, 13, 8);
    expect(
      backboneQuietWarning(last, last.add(const Duration(hours: 11))),
      isNull,
    );
    expect(
      backboneQuietWarning(last, last.add(const Duration(hours: 13))),
      contains('13 hours'),
    );
  });

  test('a refusal carries what the server said', () {
    expect(_why('ERR::Too soon'), 'Too soon');
    expect(_why('ERR::${'x' * 300}'), '${'x' * 200}...');
    expect(_why('0'), contains('newer CommStat version'));
    expect(_why('1.5'), contains('It replied: 1.5'));
    expect(_why(''), contains('Its reply was empty.'));
    expect(_why('<b>Warning</b>\n4807'), contains('It replied: Warning 4807'));
  });
}
