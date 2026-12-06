import 'dart:async';

import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

import 'field_log.dart';
import 'station_grid.dart';

class StationMap extends StatefulWidget {
  const StationMap({super.key, required this.log, required this.changes});
  final FieldLog log;
  final Stream<void> changes;

  @override
  State<StationMap> createState() => _StationMapState();
}

class _StationMapState extends State<StationMap> {
  final _controller = MapController();
  final _tiles = AssetTileProvider();
  late Future<List<StationPin>> _stations;
  late final StreamSubscription<void> _subscription;
  Timer? _debounce;

  @override
  void initState() {
    super.initState();
    _stations = widget.log.stations();
    _subscription = widget.changes.listen((_) {
      _debounce ??= Timer(const Duration(milliseconds: 300), () {
        _debounce = null;
        if (mounted) _reload();
      });
    });
  }

  void _reload() => setState(() => _stations = widget.log.stations());

  @override
  void dispose() {
    _debounce?.cancel();
    unawaited(_subscription.cancel());
    _controller.dispose();
    super.dispose();
  }

  CameraFit _fit(Iterable<StationPin> pins) => CameraFit.coordinates(
    coordinates: pins.map((pin) => pin.mapPoint).toSet().toList(),
    padding: const EdgeInsets.all(60),
    maxZoom: 7,
    minZoom: 0,
  );

  Future<void> _showStations(List<StationPin> pins) async {
    final selected = await showModalBottomSheet<StationPin>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        child: FractionallySizedBox(
          heightFactor: 0.60,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
                child: Text(
                  'Stations',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
              Expanded(
                child: ListView.builder(
                  itemCount: pins.length,
                  itemBuilder: (context, i) {
                    final pin = pins[i];
                    final location = DateTime.fromMillisecondsSinceEpoch(
                      pin.positionTime,
                    ).toLocal();
                    final locale = MaterialLocalizations.of(context);
                    final position =
                        '${locale.formatShortDate(location)} '
                        '${locale.formatTimeOfDay(TimeOfDay.fromDateTime(location))}';
                    return ListTile(
                      leading: Icon(Icons.place, color: _pinColor(pin.status)),
                      title: Text(pin.callsign),
                      subtitle: Text(
                        [
                          '${pin.grid} · $position',
                          pin.status.label,
                          if (pin.reportGrid.isNotEmpty &&
                              pin.reportGrid != pin.grid)
                            'Report grid ${pin.reportGrid}',
                        ].join('\n'),
                      ),
                      isThreeLine: true,
                      trailing: const Icon(Icons.my_location),
                      onTap: () => Navigator.pop(context, pin),
                    );
                  },
                ),
              ),
              const Padding(
                padding: EdgeInsets.fromLTRB(20, 6, 20, 14),
                child: Text('Pins show the center of a Maidenhead grid cell.'),
              ),
            ],
          ),
        ),
      ),
    );
    if (selected != null && mounted) _controller.move(selected.mapPoint, 8);
  }

  Color _pinColor(StationStatus status) => switch (status) {
    StationStatus.green => const Color(0xff267650),
    StationStatus.yellow => const Color(0xff876004),
    StationStatus.red => const Color(0xffb62538),
    StationStatus.event => const Color(0xff285596),
    StationStatus.incident => const Color(0xff824297),
    StationStatus.unknown => const Color(0xff53616b),
    StationStatus.unreported => const Color(0xff3d4c54),
  };

  @override
  Widget build(BuildContext context) => FutureBuilder<List<StationPin>>(
    future: _stations,
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return Center(
          child: TextButton.icon(
            onPressed: _reload,
            icon: const Icon(Icons.refresh),
            label: const Text('Retry loading stations'),
          ),
        );
      }
      final pins = snapshot.data;
      if (pins == null) return const Center(child: CircularProgressIndicator());
      final cells = <LatLng, List<StationPin>>{};
      for (final pin in pins) {
        (cells[pin.mapPoint] ??= []).add(pin);
      }
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(16),
          child: Stack(
            fit: StackFit.expand,
            children: [
              FlutterMap(
                mapController: _controller,
                options: MapOptions(
                  initialCenter: cells.length == 1
                      ? cells.keys.single
                      : const LatLng(25, 0),
                  initialZoom: cells.length == 1 ? 6 : 1,
                  initialCameraFit: cells.length > 1 ? _fit(pins) : null,
                  minZoom: 0,
                  maxZoom: 12,
                  interactionOptions: const InteractionOptions(
                    flags: InteractiveFlag.all & ~InteractiveFlag.rotate,
                  ),
                  backgroundColor: const Color(0xff152e38),
                ),
                children: [
                  TileLayer(
                    urlTemplate: 'assets/basemap/{z}_{x}_{y}.webp',
                    tileProvider: _tiles,
                    maxNativeZoom: 3,
                    maxZoom: 12,
                    tileDisplay: const TileDisplay.instantaneous(),
                  ),
                  MarkerLayer(
                    markers: [
                      for (final cell in cells.entries)
                        Marker(
                          point: cell.key,
                          width: 48,
                          height: 48,
                          child: _marker(cell.value),
                        ),
                    ],
                  ),
                ],
              ),
              Positioned(
                top: 10,
                right: 10,
                child: SafeArea(
                  child: Material(
                    color: Theme.of(context).colorScheme.surface,
                    borderRadius: BorderRadius.circular(12),
                    child: Column(
                      children: [
                        IconButton(
                          onPressed: pins.isEmpty
                              ? null
                              : () => _showStations(pins),
                          icon: const Icon(Icons.list),
                          tooltip: 'Station list',
                        ),
                        IconButton(
                          onPressed: pins.isEmpty
                              ? null
                              : () {
                                  if (cells.length == 1) {
                                    _controller.move(cells.keys.single, 6);
                                  } else {
                                    _controller.fitCamera(_fit(pins));
                                  }
                                },
                          icon: const Icon(Icons.fit_screen),
                          tooltip: 'Fit all stations',
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              if (pins.isEmpty)
                const Positioned(
                  left: 12,
                  right: 62,
                  top: 12,
                  child: Card(
                    child: Padding(
                      padding: EdgeInsets.all(12),
                      child: Text(
                        'Stations appear when a logged message or StatRep includes a grid.',
                      ),
                    ),
                  ),
                ),
              Positioned(
                bottom: 8,
                left: 8,
                child: Material(
                  color: Theme.of(context).colorScheme.surface,
                  borderRadius: BorderRadius.circular(8),
                  child: const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    child: Text(
                      'Made with Natural Earth',
                      style: TextStyle(fontSize: 10),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    },
  );

  Widget _marker(List<StationPin> pins) {
    final multiple = pins.length > 1;
    final pin = pins.first;
    return Tooltip(
      message: multiple
          ? '${pins.length} stations at ${pin.grid}'
          : '${pin.callsign}, ${pin.grid}, ${pin.status.label}',
      child: Material(
        color: multiple ? const Color(0xff455a70) : _pinColor(pin.status),
        shape: const CircleBorder(
          side: BorderSide(color: Colors.white, width: 2),
        ),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: () => _showStations(pins),
          child: Center(
            child: multiple
                ? Text(
                    '${pins.length}',
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                    ),
                  )
                : const Icon(Icons.place, color: Colors.white, size: 24),
          ),
        ),
      ),
    );
  }
}
