import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:smb_connect/smb_connect.dart';

/// A DIRECTED.TXT on a network share, reached with SMB 1 or 2.
class SmbLocation {
  const SmbLocation({
    required this.host,
    required this.path,
    this.username = '',
    this.password = '',
    this.domain = '',
  });

  /// Server name or address.
  final String host;

  /// Share and file path with forward slashes, such as `/JS8Call/DIRECTED.TXT`.
  final String path;
  final String username, password, domain;

  static const tokenPrefix = 'smb://';

  /// Identifies the file. The password is never part of it.
  String get token => '$tokenPrefix$host$path';

  String get fileName => path.split('/').last;

  /// Accepts `\\server\share\folder\DIRECTED.TXT` or `smb://server/share/...`.
  static SmbLocation? parse(
    String input, {
    String username = '',
    String password = '',
    String domain = '',
  }) {
    var text = input.trim().replaceAll('\\', '/');
    if (text.toLowerCase().startsWith(tokenPrefix)) {
      text = text.substring(tokenPrefix.length);
    } else {
      text = text.replaceFirst(RegExp(r'^/+'), '');
    }
    final parts = text.split('/').where((part) => part.isNotEmpty).toList();
    // A host, a share, and at least a file name.
    if (parts.length < 3) return null;
    final host = parts.first;
    if (host.contains(RegExp(r'[\s@:]'))) return null;
    return SmbLocation(
      host: host,
      path: '/${parts.skip(1).join('/')}',
      username: username.trim(),
      password: password,
      domain: domain.trim(),
    );
  }

  Map<String, Object?> toJson() => {
    'host': host,
    'path': path,
    'username': username,
    'password': password,
    'domain': domain,
  };

  static SmbLocation fromJson(Map<String, Object?> json) => SmbLocation(
    host: json['host'] as String,
    path: json['path'] as String,
    username: json['username'] as String? ?? '',
    password: json['password'] as String? ?? '',
    domain: json['domain'] as String? ?? '',
  );
}

class SmbLogException implements Exception {
  const SmbLogException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Keeps the share login in the Android Keystore or iOS Keychain, never in
/// the log database.
class SmbCredentials {
  SmbCredentials([FlutterSecureStorage? storage])
    : _storage = storage ?? const FlutterSecureStorage();

  static const _key = 'smb_directed_location';
  final FlutterSecureStorage _storage;

  Future<void> save(SmbLocation location) =>
      _storage.write(key: _key, value: jsonEncode(location.toJson()));

  Future<SmbLocation?> load(String token) async {
    final value = await _storage.read(key: _key);
    if (value == null) return null;
    final location = SmbLocation.fromJson(
      jsonDecode(value) as Map<String, Object?>,
    );
    return location.token == token ? location : null;
  }

  Future<void> clear() => _storage.delete(key: _key);
}

/// Reads byte ranges from one file on an SMB share. The connection is reused
/// and rebuilt after any failure.
class SmbLogReader {
  SmbLogReader(this.location, {this.connector = _connect});

  final SmbLocation location;
  final Future<SmbConnect> Function(SmbLocation) connector;
  SmbConnect? _connection;

  static Future<SmbConnect> _connect(SmbLocation location) =>
      SmbConnect.connectAuth(
        host: location.host,
        domain: location.domain,
        username: location.username.isEmpty ? 'guest' : location.username,
        password: location.password,
      );

  /// Returns metadata for the file, or null if the file does not exist.
  Future<({int size, int? modified})?> stat({
    Duration timeout = const Duration(seconds: 15),
  }) async {
    try {
      return await (() async {
        final connection = _connection ??= await connector(location);
        final file = await connection.file(location.path);
        if (!file.isExists) return null;
        return (
          size: file.size,
          modified: file.lastModified == 0 ? null : file.lastModified,
        );
      })().timeout(timeout);
    } catch (error) {
      await close();
      throw SmbLogException(_describe(error, location.host));
    }
  }

  /// Returns up to [limit] bytes starting at [offset]. Empty at or past the end.
  Future<Uint8List> read(
    int offset,
    int limit, {
    Duration timeout = const Duration(seconds: 20),
  }) async {
    try {
      return await (() async {
        final connection = _connection ??= await connector(location);
        final file = await connection.file(location.path);
        if (!file.isExists) {
          throw const SmbLogException('The file was not found on the share.');
        }
        if (offset >= file.size) return Uint8List(0);
        final end = offset + limit < file.size ? offset + limit : file.size;
        final builder = BytesBuilder(copy: false);
        await for (final chunk in await connection.openRead(
          file,
          offset,
          end,
        )) {
          builder.add(chunk);
        }
        return builder.takeBytes();
      })().timeout(timeout);
    } on SmbLogException {
      rethrow;
    } catch (error) {
      await close();
      throw SmbLogException(_describe(error, location.host));
    }
  }

  Future<void> close() async {
    final connection = _connection;
    _connection = null;
    try {
      await connection?.close();
    } catch (_) {}
  }

  static String _describe(Object error, String host) =>
      describeSmbError(error, host);
}

bool _isIpAddress(String host) =>
    RegExp(r'^\d{1,3}(\.\d{1,3}){3}$').hasMatch(host) || host.contains(':');

/// Turns a connection failure into advice. A computer name that this phone
/// cannot resolve is the common case, so it gets its own message.
String describeSmbError(Object error, String host) {
  final text = error.toString().toLowerCase();
  if (text.contains('logon') ||
      text.contains('password') ||
      text.contains('denied') ||
      text.contains('access is')) {
    return 'The share refused the login. Check the username, password, and domain.';
  }
  final lookup =
      text.contains('failed host lookup') ||
      text.contains('no address associated') ||
      text.contains('unknownhost') ||
      text.contains('nodename') ||
      text.contains('name or service');
  if (lookup || (!_isIpAddress(host) && _reachFailure(text))) {
    return "Could not find $host. Phones often cannot look up Windows computer names, so use the computer's IP address instead, such as \\\\192.168.1.50\\JS8Call\\DIRECTED.TXT.";
  }
  if (_reachFailure(text)) {
    return 'Could not connect to $host. Check that the computer is on, the phone is on the same Wi-Fi, and file sharing is allowed in the Windows firewall.';
  }
  return 'The network share is unavailable. The app will retry automatically.';
}

bool _reachFailure(String text) =>
    text.contains('socket') ||
    text.contains('connect') ||
    text.contains('timed out') ||
    text.contains('timeout') ||
    text.contains('host') ||
    text.contains('unreachable');
