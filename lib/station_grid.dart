import 'dart:math';

import 'package:latlong2/latlong.dart';

import 'statrep.dart';
import 'traffic.dart';

/// The center of a Maidenhead cell. The map's Mercator projection clips the poles.
LatLng? maidenheadCenter(String input) {
  final grid = input.trim().toUpperCase();
  if (!gridPattern.hasMatch(grid)) return null;
  int char(int index, int base) => grid.codeUnitAt(index) - base;
  var lon = -180.0 + char(0, 65) * 20 + char(2, 48) * 2;
  var lat = -90.0 + char(1, 65) * 10 + char(3, 48);
  var width = 2.0;
  var height = 1.0;
  if (grid.length >= 6) {
    width /= 24;
    height /= 24;
    lon += char(4, 65) * width;
    lat += char(5, 65) * height;
  }
  if (grid.length == 8) {
    width /= 10;
    height /= 10;
    lon += char(6, 48) * width;
    lat += char(7, 48) * height;
  }
  return LatLng(lat + height / 2, lon + width / 2);
}

enum StationStatus {
  green('Green'),
  yellow('Yellow'),
  red('Red'),
  unknown('Unknown'),
  event('Event'),
  incident('Incident'),
  unreported('No StatRep');

  const StationStatus(this.label);
  final String label;

  static StationStatus fromReport(StatRep report) {
    if (report.format == ReportFormat.current) {
      return switch (report.codes[0]) {
        '1' => green,
        '2' => yellow,
        '3' => red,
        '6' => event,
        '7' => incident,
        _ => unknown,
      };
    }
    // The legacy wire format carries condition scores without an overall code.
    if (!RegExp(r'^[1-4]{8}$').hasMatch(report.codes)) return unknown;
    final score = report.codes.codeUnits.fold(
      0,
      (sum, code) => sum + (code == 52 ? 1 : code - 48),
    );
    return score > 12
        ? red
        : score > 10
        ? yellow
        : green;
  }
}

class StationPin {
  const StationPin(
    this.callsign,
    this.grid,
    this.positionTime,
    this.status,
    this.reportTime,
    this.reportGrid,
  );

  final String callsign, grid, reportGrid;
  final int positionTime, reportTime;
  final StationStatus status;

  LatLng get mapPoint {
    final center = maidenheadCenter(grid)!;
    return LatLng(max(-85.051, min(85.051, center.latitude)), center.longitude);
  }

  factory StationPin.fromRow(Map<String, Object?> row) => StationPin(
    row['callsign'] as String,
    row['grid'] as String,
    row['position_time'] as int,
    StationStatus.values.byName(row['status'] as String),
    row['report_time'] as int,
    row['report_grid'] as String,
  );

  Map<String, Object?> toRow() => {
    'callsign': callsign,
    'grid': grid,
    'position_time': positionTime,
    'status': status.name,
    'report_time': reportTime,
    'report_grid': reportGrid,
  };

  static bool tracks(TrafficEntry entry) =>
      (entry.direction == Direction.received ||
          entry.direction == Direction.submitted ||
          entry.direction == Direction.published) &&
      (entry.kind == TrafficKind.report || entry.grid.isNotEmpty) &&
      stationPattern.hasMatch(entry.sender);

  static StationPin? observe(StationPin? previous, TrafficEntry entry) {
    if (!tracks(entry)) return previous;
    final report = entry.report;
    final grid = report?.grid ?? entry.grid;
    final validGrid = gridPattern.hasMatch(grid);
    final time = entry.time.millisecondsSinceEpoch;
    final usePosition = validGrid && time >= (previous?.positionTime ?? -1);
    final useReport = report != null && time >= (previous?.reportTime ?? -1);
    if (!usePosition && !useReport) return previous;
    // Use the higher precision when an RX grid and a report arrive at the same time.
    final keepPrecision =
        usePosition &&
        previous != null &&
        time == previous.positionTime &&
        previous.grid.startsWith(grid);
    return StationPin(
      entry.sender,
      usePosition && !keepPrecision ? grid : previous?.grid ?? '',
      usePosition ? time : previous?.positionTime ?? -1,
      useReport
          ? StationStatus.fromReport(report)
          : previous?.status ?? StationStatus.unreported,
      useReport ? time : previous?.reportTime ?? -1,
      useReport ? (validGrid ? grid : '') : previous?.reportGrid ?? '',
    );
  }
}

/// Great-circle distance in kilometers.
double distanceKm(LatLng a, LatLng b) {
  const radius = 6371.0088;
  double rad(double degrees) => degrees * pi / 180;
  final dLat = rad(b.latitude - a.latitude);
  final dLon = rad(b.longitude - a.longitude);
  final h =
      pow(sin(dLat / 2), 2) +
      cos(rad(a.latitude)) * cos(rad(b.latitude)) * pow(sin(dLon / 2), 2);
  return 2 * radius * asin(min(1.0, sqrt(h)));
}

/// Initial compass bearing from [a] to [b], 0 to 359 degrees.
int bearingDegrees(LatLng a, LatLng b) {
  double rad(double degrees) => degrees * pi / 180;
  final dLon = rad(b.longitude - a.longitude);
  final y = sin(dLon) * cos(rad(b.latitude));
  final x =
      cos(rad(a.latitude)) * sin(rad(b.latitude)) -
      sin(rad(a.latitude)) * cos(rad(b.latitude)) * cos(dLon);
  return ((atan2(y, x) * 180 / pi) + 360).round() % 360;
}

/// "152 km / 94 mi, 045°" from [from] to [to].
String describeRoute(LatLng from, LatLng to) {
  final km = distanceKm(from, to);
  final bearing = bearingDegrees(from, to).toString().padLeft(3, '0');
  return '${km.round()} km / ${(km * 0.621371).round()} mi, $bearing°';
}
