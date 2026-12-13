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

  test('a refusal carries what the server said', () {
    expect(_why('ERR::Too soon'), 'Too soon');
    expect(_why('ERR::${'x' * 300}'), '${'x' * 200}...');
    expect(_why('0'), contains('It replied: 0'));
    expect(_why(''), contains('Its reply was empty.'));
    expect(_why('<b>Warning</b>\n4807'), contains('It replied: Warning 4807'));
  });
}
