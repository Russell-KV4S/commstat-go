import 'package:commstat_go/smb_log.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('parses a Windows network path', () {
    final location = SmbLocation.parse(
      r'\SHACK-PC\JS8Call\logs\DIRECTED.TXT',
      username: ' kv4s ',
      password: 'secret',
    )!;
    expect(location.host, 'SHACK-PC');
    expect(location.path, '/JS8Call/logs/DIRECTED.TXT');
    expect(location.username, 'kv4s');
    expect(location.fileName, 'DIRECTED.TXT');
    expect(location.token, 'smb://SHACK-PC/JS8Call/logs/DIRECTED.TXT');
    expect(location.token, isNot(contains('secret')));
  });

  test('parses an smb address and an IP host', () {
    final location = SmbLocation.parse(
      'smb://192.168.1.20/share/DIRECTED.TXT',
    )!;
    expect(location.host, '192.168.1.20');
    expect(location.path, '/share/DIRECTED.TXT');
  });

  test('rejects paths without a share and file', () {
    expect(SmbLocation.parse(r'\SERVER\JS8Call'), isNull);
    expect(SmbLocation.parse('DIRECTED.TXT'), isNull);
    expect(SmbLocation.parse(''), isNull);
    expect(SmbLocation.parse(r'\user@host\share\file.txt'), isNull);
  });

  test('round trips through JSON for secure storage', () {
    final location = SmbLocation.parse(
      r'\SERVER\JS8Call\DIRECTED.TXT',
      username: 'u',
      password: 'p',
      domain: 'WORK',
    )!;
    final again = SmbLocation.fromJson(location.toJson());
    expect(again.token, location.token);
    expect(again.password, 'p');
    expect(again.domain, 'WORK');
  });
}
