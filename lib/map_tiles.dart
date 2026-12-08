import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const publicTileUrl = 'https://tile.openstreetmap.org/{z}/{x}/{y}.png';
const mapAttribution = '© OpenStreetMap contributors';
const _userAgent = 'CommStat Go (https://github.com/Russell-KV4S/commstat-go)';

bool isPublicTileUrl(String url) =>
    Uri.tryParse(url.replaceAll('{', '').replaceAll('}', ''))?.host ==
    'tile.openstreetmap.org';

String? validateTileUrl(String value) {
  final url = value.trim();
  if (!url.startsWith('https://')) return 'Use an https:// address';
  for (final part in const ['{z}', '{x}', '{y}']) {
    if (!url.contains(part)) return 'The address needs $part';
  }
  return Uri.tryParse(url.replaceAll('{', '0').replaceAll('}', '')) == null
      ? 'That is not a valid address'
      : null;
}

/// Street-map settings kept on the device.
class MapSettings extends ChangeNotifier {
  bool streets = true;
  String tileUrl = publicTileUrl;
  String myGrid = '';
  bool loaded = false;

  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    streets = prefs.getBool('map_streets') ?? true;
    tileUrl = prefs.getString('map_tile_url') ?? publicTileUrl;
    myGrid = prefs.getString('my_grid') ?? '';
    loaded = true;
    notifyListeners();
  }

  Future<void> setStreets(bool value) async {
    streets = value;
    notifyListeners();
    (await SharedPreferences.getInstance()).setBool('map_streets', value);
  }

  Future<void> setTileUrl(String value) async {
    tileUrl = value;
    notifyListeners();
    (await SharedPreferences.getInstance()).setString('map_tile_url', value);
  }

  Future<void> setMyGrid(String value) async {
    myGrid = value;
    notifyListeners();
    (await SharedPreferences.getInstance()).setString('my_grid', value);
  }
}

/// Deterministic folder name for [template] across Dart versions.
String tileFolderId(String template) {
  var hash = BigInt.parse('cbf29ce484222325', radix: 16);
  final prime = BigInt.parse('100000001b3', radix: 16);
  final mask = BigInt.parse('ffffffffffffffff', radix: 16);
  for (final unit in utf8.encode(template)) {
    hash = ((hash ^ BigInt.from(unit)) * prime) & mask;
  }
  return hash.toRadixString(16).padLeft(16, '0');
}

/// Tiles kept on disk, one folder per provider, so viewed or downloaded areas
/// work without a connection.
class TileCache {
  TileCache._(this.root);

  final Directory root;
  static TileCache? _instance;
  int _writeSeq = 0;
  bool _pruned = false;
  int _writesSincePrune = 0;

  static Future<TileCache> open() async => _instance ??= TileCache._(
    Directory('${(await getApplicationSupportDirectory()).path}/map_tiles'),
  );

  File fileFor(String template, int z, int x, int y) =>
      File('${root.path}/${tileFolderId(template)}/$z/${x}_$y.tile');

  Future<Uint8List?> read(String template, int z, int x, int y) async {
    final file = fileFor(template, z, x, y);
    try {
      return await file.exists() ? await file.readAsBytes() : null;
    } on FileSystemException {
      return null;
    }
  }

  Future<void> write(
    String template,
    int z,
    int x,
    int y,
    Uint8List bytes,
  ) async {
    final file = fileFor(template, z, x, y);
    await file.parent.create(recursive: true);
    final temp = File('${file.path}.${_writeSeq++}.part');
    try {
      await temp.writeAsBytes(bytes, flush: true);
      await temp.rename(file.path);
      _writesSincePrune++;
    } catch (_) {
      try {
        await temp.delete();
      } catch (_) {}
      rethrow;
    }
  }

  Future<void> pruneIfNeeded(int maxBytes) async {
    if (_pruned && _writesSincePrune < 200) return;
    _pruned = true;
    _writesSincePrune = 0;
    await prune(maxBytes);
  }

  Future<int> sizeBytes() async {
    var total = 0;
    if (!await root.exists()) return 0;
    await for (final entity in root.list(recursive: true)) {
      if (entity is File) total += await entity.length();
    }
    return total;
  }

  Future<void> clear() async {
    if (await root.exists()) await root.delete(recursive: true);
  }

  /// Removes the oldest tiles once the cache passes [maxBytes].
  Future<void> prune(int maxBytes) async {
    if (!await root.exists()) return;
    final files = <(File, int, DateTime)>[];
    var total = 0;
    await for (final entity in root.list(recursive: true)) {
      if (entity is! File) continue;
      final stat = await entity.stat();
      files.add((entity, stat.size, stat.modified));
      total += stat.size;
    }
    if (total <= maxBytes) return;
    files.sort((a, b) => a.$3.compareTo(b.$3));
    for (final (file, size, _) in files) {
      if (total <= maxBytes * 0.8) break;
      try {
        await file.delete();
        total -= size;
      } on FileSystemException {
        // Ignore a tile that is in use.
      }
    }
  }
}

HttpClient? _tileHttpClient;
HttpClient get _tileClient => _tileHttpClient ??= HttpClient()
  ..connectionTimeout = const Duration(seconds: 8)
  ..idleTimeout = const Duration(seconds: 15)
  ..maxConnectionsPerHost = 4;

final _inFlightTiles = <String, Future<Uint8List>>{};

Future<Uint8List> fetchTile(String template, int z, int x, int y) {
  final url = template
      .replaceAll('{z}', '$z')
      .replaceAll('{x}', '$x')
      .replaceAll('{y}', '$y');
  return _inFlightTiles.putIfAbsent(url, () async {
    try {
      final request = await _tileClient.getUrl(Uri.parse(url));
      request.headers.set(HttpHeaders.userAgentHeader, _userAgent);
      final response = await request.close().timeout(
        const Duration(seconds: 15),
      );
      if (response.statusCode != HttpStatus.ok) {
        await response.drain<void>();
        throw HttpException('Tile server returned ${response.statusCode}.');
      }
      final bytes = BytesBuilder(copy: false);
      await for (final block in response.timeout(const Duration(seconds: 15))) {
        if (bytes.length + block.length > 2 * 1024 * 1024) {
          throw const HttpException('Tile too large.');
        }
        bytes.add(block);
      }
      return bytes.takeBytes();
    } finally {
      _inFlightTiles.remove(url);
    }
  });
}

class _TileKey {
  const _TileKey(this.template, this.z, this.x, this.y, this.online);
  final String template;
  final int z, x, y;
  final bool online;

  @override
  bool operator ==(Object other) =>
      other is _TileKey &&
      other.template == template &&
      other.z == z &&
      other.x == x &&
      other.y == y &&
      other.online == online;

  @override
  int get hashCode => Object.hash(template, z, x, y, online);
}

class _TileImage extends ImageProvider<_TileKey> {
  const _TileImage(this.key, this.cache);
  final _TileKey key;
  final TileCache cache;

  @override
  Future<_TileKey> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(key);

  @override
  ImageStreamCompleter loadImage(_TileKey key, ImageDecoderCallback decode) =>
      MultiFrameImageStreamCompleter(
        codec: _load(decode),
        scale: 1,
        debugLabel: 'tile ${key.z}/${key.x}/${key.y}',
      );

  Future<ui.Codec> _load(ImageDecoderCallback decode) async {
    var bytes = await cache.read(key.template, key.z, key.x, key.y);
    if (bytes == null) {
      if (!key.online) throw const HttpException('Tile not saved offline.');
      bytes = await fetchTile(key.template, key.z, key.x, key.y);
      unawaited(
        cache
            .write(key.template, key.z, key.x, key.y, bytes)
            .catchError((_) {}),
      );
    }
    return decode(await ui.ImmutableBuffer.fromUint8List(bytes));
  }
}

/// Reads tiles from the disk cache first and, when [online], from the server.
class CachedTileProvider extends TileProvider {
  CachedTileProvider({
    required this.template,
    required this.cache,
    required this.online,
  });

  final String template;
  final TileCache cache;
  final bool online;

  @override
  ImageProvider getImage(TileCoordinates coordinates, TileLayer options) =>
      _TileImage(
        _TileKey(template, coordinates.z, coordinates.x, coordinates.y, online),
        cache,
      );
}

// ---- Tile arithmetic for the offline download -------------------------------

int tileX(double lon, int z) =>
    ((lon + 180) / 360 * (1 << z)).floor().clamp(0, (1 << z) - 1);

int tileY(double lat, int z) {
  final clamped = lat.clamp(-85.0511, 85.0511);
  final r = clamped * pi / 180;
  final y = (1 - log(tan(r) + 1 / cos(r)) / pi) / 2 * (1 << z);
  return y.floor().clamp(0, (1 << z) - 1);
}

/// Tiles covering [bounds] at one zoom, as (x, y).
Iterable<(int, int)> tilesIn(LatLngBounds bounds, int z) sync* {
  final x0 = tileX(bounds.west, z), x1 = tileX(bounds.east, z);
  final y0 = tileY(bounds.north, z), y1 = tileY(bounds.south, z);
  final xs = x0 <= x1
      ? [for (var x = x0; x <= x1; x++) x]
      : [
          for (var x = x0; x < (1 << z); x++) x,
          for (var x = 0; x <= x1; x++) x,
        ];
  for (final x in xs) {
    for (var y = y0; y <= y1; y++) {
      yield (x, y);
    }
  }
}

int tileCount(LatLngBounds bounds, int minZoom, int maxZoom) {
  var total = 0;
  for (var z = minZoom; z <= maxZoom; z++) {
    final x0 = tileX(bounds.west, z), x1 = tileX(bounds.east, z);
    final xCount = x0 <= x1 ? x1 - x0 + 1 : ((1 << z) - x0) + (x1 + 1);
    final yCount = tileY(bounds.south, z) - tileY(bounds.north, z) + 1;
    total += xCount * yCount;
  }
  return total;
}

const maxDownloadTiles = 6000;
