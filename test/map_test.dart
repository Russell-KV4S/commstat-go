import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';

import 'package:commstat_go/map_tiles.dart';
import 'package:commstat_go/station_grid.dart';

void main() {
  test('distance and bearing between known points', () {
    const london = LatLng(51.5074, -0.1278), paris = LatLng(48.8566, 2.3522);
    expect(distanceKm(london, paris), closeTo(344, 3));
    expect(bearingDegrees(london, paris), inInclusiveRange(148, 158));
    expect(bearingDegrees(paris, london), inInclusiveRange(328, 338));
    expect(bearingDegrees(const LatLng(0, 0), const LatLng(10, 0)), 0);
    expect(bearingDegrees(const LatLng(0, 0), const LatLng(0, 10)), 90);
    expect(bearingDegrees(const LatLng(0, 0), const LatLng(0, -10)), 270);
  });

  test('route text shows km, miles and a padded bearing', () {
    expect(
      describeRoute(const LatLng(0, 0), const LatLng(0, 1)),
      '111 km / 69 mi, 090°',
    );
  });

  test('tile numbers match the standard scheme', () {
    expect(tileX(-180, 3), 0);
    expect(tileX(179.99, 3), 7);
    expect(tileY(0, 1), 1);
    expect(tileX(0, 0), 0);
    // Greenwich at zoom 10.
    expect(tileX(0, 10), 512);
    expect(tileY(51.4779, 10), inInclusiveRange(339, 341));
  });

  test('tile counts grow with zoom and match the walk', () {
    final bounds = LatLngBounds(const LatLng(30, -100), const LatLng(40, -90));
    for (final z in [4, 6]) {
      expect(tileCount(bounds, z, z), tilesIn(bounds, z).length);
    }
    expect(tileCount(bounds, 4, 8), greaterThan(tileCount(bounds, 4, 6)));
  });

  test('tile urls are validated and the public server is recognised', () {
    expect(validateTileUrl(publicTileUrl), isNull);
    expect(validateTileUrl('http://x.test/{z}/{x}/{y}.png'), isNotNull);
    expect(validateTileUrl('https://x.test/{z}/{x}.png'), isNotNull);
    expect(isPublicTileUrl(publicTileUrl), isTrue);
    expect(
      isPublicTileUrl('https://tiles.example.org/{z}/{x}/{y}.png'),
      isFalse,
    );
  });

  test('tileFolderId is deterministic across calls', () {
    expect(tileFolderId(publicTileUrl), tileFolderId(publicTileUrl));
    expect(tileFolderId(publicTileUrl), hasLength(16));
    expect(
      tileFolderId(publicTileUrl),
      isNot(tileFolderId('https://tiles.example.org/{z}/{x}/{y}.png')),
    );
  });

  test('antimeridian bounds wrap across 180 degrees', () {
    final bounds = LatLngBounds(const LatLng(10, 170), const LatLng(20, -170));
    expect(tileCount(bounds, 3, 3), tilesIn(bounds, 3).length);
    expect(tileCount(bounds, 3, 3), greaterThan(0));
  });
}
