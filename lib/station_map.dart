import 'dart:async';
import 'dart:math';

import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

import 'field_log.dart';
import 'map_tiles.dart';
import 'moderation.dart';
import 'offline_map_screen.dart';
import 'station_grid.dart';

class StationMap extends StatefulWidget {
  const StationMap({
    super.key,
    required this.log,
    required this.changes,
    this.me = '',
    this.active = true,
    this.onMessage,
  });
  final FieldLog log;
  final Stream<void> changes;

  /// The operator's callsign, used to find their own position.
  final String me;
  final bool active;

  /// Starts a message to a station; offered when a station is pressed and held.
  final void Function(String callsign)? onMessage;

  @override
  State<StationMap> createState() => _StationMapState();
}

class _StationMapState extends State<StationMap> {
  final _controller = MapController();
  final _tiles = AssetTileProvider();
  final _settings = MapSettings();
  TileCache? _cache;
  CachedTileProvider? _cachedTileProvider;
  String? _cachedTileUrl;
  late Future<List<StationPin>> _stations;
  late final StreamSubscription<void> _subscription;
  Timer? _debounce;
  bool _dirty = false;

  @override
  void initState() {
    super.initState();
    _stations = widget.log.stations(blocked: BlockList.blocked.value);
    BlockList.blocked.addListener(_reload);
    unawaited(_settings.load());
    unawaited(_openCache());
    _subscription = widget.changes.listen((_) {
      if (!widget.active) {
        _dirty = true;
        return;
      }
      _debounce ??= Timer(const Duration(milliseconds: 300), () {
        _debounce = null;
        if (mounted) _reload();
      });
    });
  }

  @override
  void didUpdateWidget(StationMap oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active && !oldWidget.active && _dirty) {
      _dirty = false;
      _reload();
    }
  }

  Future<void> _openCache() async {
    try {
      final cache = await TileCache.open();
      unawaited(cache.pruneIfNeeded(300 * 1024 * 1024));
      if (mounted) setState(() => _cache = cache);
    } catch (_) {
      // Street maps stay off if the device has no usable storage.
    }
  }

  LatLng? _mine(List<StationPin> pins) {
    final grid = maidenheadCenter(_settings.myGrid);
    if (grid != null) {
      return LatLng(max(-85.051, min(85.051, grid.latitude)), grid.longitude);
    }
    String base(String call) => call.split('/').first.toUpperCase();
    if (widget.me.isEmpty) return null;
    for (final pin in pins) {
      if (base(pin.callsign) == base(widget.me) && pin.grid.isNotEmpty) {
        return pin.mapPoint;
      }
    }
    return null;
  }

  Future<void> _setMyGrid() async {
    final saved = await showDialog<String>(
      context: context,
      builder: (_) => _MyGridDialog(initial: _settings.myGrid),
    );
    if (saved != null) await _settings.setMyGrid(saved);
  }

  CachedTileProvider _providerFor(String url) {
    if (_cachedTileProvider != null && _cachedTileUrl == url) {
      return _cachedTileProvider!;
    }
    _cachedTileUrl = url;
    return _cachedTileProvider = CachedTileProvider(
      template: url,
      cache: _cache!,
      online: true,
    );
  }

  Future<void> _openOffline() async {
    final bounds = _controller.camera.visibleBounds;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => OfflineMapScreen(settings: _settings, bounds: bounds),
      ),
    );
  }

  void _reload() => setState(
    () => _stations = widget.log.stations(blocked: BlockList.blocked.value),
  );

  @override
  void dispose() {
    BlockList.blocked.removeListener(_reload);
    _debounce?.cancel();
    unawaited(_subscription.cancel());
    _controller.dispose();
    _settings.dispose();
    super.dispose();
  }

  CameraFit _fit(Iterable<StationPin> pins) => CameraFit.coordinates(
    coordinates: pins.map((pin) => pin.mapPoint).toSet().toList(),
    padding: const EdgeInsets.all(60),
    maxZoom: 7,
    minZoom: 0,
  );

  Future<void> _showStations(List<StationPin> pins) async {
    final mine = _mine(pins);
    final selected = await showModalBottomSheet<(StationPin, bool)>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => _StationList(
        pins: pins,
        mine: mine,
        color: _pinColor,
        canMessage: widget.onMessage != null,
      ),
    );
    if (selected == null || !mounted) return;
    final (pin, message) = selected;
    if (message) {
      widget.onMessage?.call(pin.callsign);
    } else {
      _controller.move(pin.mapPoint, _settings.streets ? 11 : 8);
    }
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
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _settings,
    builder: (context, _) => _buildMap(context),
  );

  Widget _buildMap(BuildContext context) => FutureBuilder<List<StationPin>>(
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
      final mine = _mine(pins);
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
                    maxZoom: 18,
                    tileDisplay: const TileDisplay.instantaneous(),
                  ),
                  if (_settings.streets && _cache != null)
                    TileLayer(
                      key: ValueKey(_settings.tileUrl),
                      urlTemplate: _settings.tileUrl,
                      tileProvider: _providerFor(_settings.tileUrl),
                      maxNativeZoom: 19,
                      maxZoom: 18,
                      userAgentPackageName: 'com.kv4s.commstatgo',
                      errorTileCallback: (tile, error, stackTrace) {},
                    ),
                  MarkerLayer(
                    markers: [
                      if (mine != null)
                        Marker(
                          point: mine,
                          width: 36,
                          height: 36,
                          child: const Tooltip(
                            message: 'You',
                            child: Icon(
                              Icons.home,
                              color: Colors.white,
                              size: 30,
                              shadows: [Shadow(blurRadius: 4)],
                            ),
                          ),
                        ),
                      for (final cell in cells.entries)
                        Marker(
                          point: cell.key,
                          width: 48,
                          height: 48,
                          child: _marker(cell.value, mine),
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
                        IconButton(
                          onPressed: () =>
                              _settings.setStreets(!_settings.streets),
                          icon: Icon(
                            _settings.streets
                                ? Icons.layers
                                : Icons.layers_outlined,
                          ),
                          tooltip: _settings.streets
                              ? 'Hide street map'
                              : 'Show street map',
                        ),
                        IconButton(
                          onPressed: _openOffline,
                          icon: const Icon(Icons.download_for_offline_outlined),
                          tooltip: 'Offline map',
                        ),
                        IconButton(
                          onPressed: _setMyGrid,
                          icon: const Icon(Icons.home_outlined),
                          tooltip: 'My grid square',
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
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    child: Text(
                      _settings.streets
                          ? (isPublicTileUrl(_settings.tileUrl)
                                ? '$mapAttribution · Natural Earth'
                                : 'Street map: ${Uri.tryParse(_settings.tileUrl.replaceAll('{', '').replaceAll('}', ''))?.host ?? 'custom'} · Natural Earth')
                          : 'Made with Natural Earth',
                      style: const TextStyle(fontSize: 10),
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

  Widget _marker(List<StationPin> pins, LatLng? mine) {
    final multiple = pins.length > 1;
    final pin = pins.first;
    return Tooltip(
      message: multiple
          ? '${pins.length} stations at ${pin.grid}'
          : '${pin.callsign}, ${pin.grid}, ${pin.status.label}'
                '${mine == null ? '' : '\n${describeRoute(mine, pin.mapPoint)}'}',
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

class _StationList extends StatefulWidget {
  const _StationList({
    required this.pins,
    required this.mine,
    required this.color,
    this.canMessage = false,
  });

  final bool canMessage;
  final List<StationPin> pins;
  final LatLng? mine;
  final Color Function(StationStatus) color;

  @override
  State<_StationList> createState() => _StationListState();
}

class _StationListState extends State<_StationList> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final query = _query.trim().toUpperCase();
    final shown = [
      for (final pin in widget.pins)
        if (query.isEmpty ||
            pin.callsign.toUpperCase().contains(query) ||
            pin.grid.toUpperCase().startsWith(query))
          pin,
    ];
    final locale = MaterialLocalizations.of(context);
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.of(context).viewInsets.bottom,
        ),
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
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: TextField(
                  textCapitalization: TextCapitalization.characters,
                  decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.search),
                    hintText: 'Find a callsign or grid',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  onChanged: (value) => setState(() => _query = value),
                ),
              ),
              Expanded(
                child: shown.isEmpty
                    ? const Center(child: Text('No matching stations'))
                    : ListView.builder(
                        itemCount: shown.length,
                        itemBuilder: (context, i) {
                          final pin = shown[i];
                          final location = DateTime.fromMillisecondsSinceEpoch(
                            pin.positionTime,
                          ).toLocal();
                          final position =
                              '${locale.formatShortDate(location)} '
                              '${locale.formatTimeOfDay(TimeOfDay.fromDateTime(location))}';
                          return ListTile(
                            leading: Icon(
                              Icons.place,
                              color: widget.color(pin.status),
                            ),
                            title: Text(pin.callsign),
                            subtitle: Text(
                              [
                                '${pin.grid} · $position',
                                pin.status.label,
                                if (widget.mine != null)
                                  describeRoute(widget.mine!, pin.mapPoint),
                                if (pin.reportGrid.isNotEmpty &&
                                    pin.reportGrid != pin.grid)
                                  'Report grid ${pin.reportGrid}',
                              ].join('\n'),
                            ),
                            isThreeLine: true,
                            trailing: const Icon(Icons.my_location),
                            onTap: () => Navigator.pop(context, (pin, false)),
                            onLongPress: widget.canMessage
                                ? () => Navigator.pop(context, (pin, true))
                                : null,
                          );
                        },
                      ),
              ),
              const Padding(
                padding: EdgeInsets.fromLTRB(20, 6, 20, 14),
                child: Text(
                  'Pins show the center of a Maidenhead grid cell, so distances are approximate. Press and hold a station to message it.',
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MyGridDialog extends StatefulWidget {
  const _MyGridDialog({required this.initial});
  final String initial;

  @override
  State<_MyGridDialog> createState() => _MyGridDialogState();
}

class _MyGridDialogState extends State<_MyGridDialog> {
  late final _field = TextEditingController(text: widget.initial);
  String? _error;

  @override
  void dispose() {
    _field.dispose();
    super.dispose();
  }

  void _submit() {
    final value = _field.text.trim().toUpperCase();
    if (value.isEmpty || maidenheadCenter(value) != null) {
      Navigator.pop(context, value);
    } else {
      setState(() => _error = 'Enter a valid 4, 6, or 8 character grid');
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('My grid square'),
    content: TextField(
      controller: _field,
      autofocus: true,
      textCapitalization: TextCapitalization.characters,
      onSubmitted: (_) => _submit(),
      decoration: InputDecoration(
        labelText: 'Maidenhead grid',
        helperMaxLines: 3,
        helperText: 'For example EM63 or EM63ab. Leave empty to use your last reported grid.',
        errorText: _error,
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(onPressed: _submit, child: const Text('Save')),
    ],
  );
}
