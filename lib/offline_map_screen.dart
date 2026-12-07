import 'dart:async';

import 'package:flutter_map/flutter_map.dart';
import 'package:material_ui/material_ui.dart';

import 'map_tiles.dart';

class OfflineMapScreen extends StatefulWidget {
  const OfflineMapScreen({
    super.key,
    required this.settings,
    required this.bounds,
  });

  final MapSettings settings;

  /// The area on screen when the screen was opened.
  final LatLngBounds bounds;

  @override
  State<OfflineMapScreen> createState() => _OfflineMapScreenState();
}

class _OfflineMapScreenState extends State<OfflineMapScreen> {
  final _url = TextEditingController();
  RangeValues _zoom = const RangeValues(8, 12);
  TileCache? _cache;
  int? _bytes;
  bool _running = false, _cancel = false;
  int _done = 0, _total = 0, _failed = 0;
  String? _message, _urlError;

  @override
  void initState() {
    super.initState();
    _url.text = widget.settings.tileUrl;
    unawaited(_load());
  }

  @override
  void dispose() {
    _cancel = true;
    _url.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final cache = await TileCache.open();
    final bytes = await cache.sizeBytes();
    if (mounted) {
      setState(() {
        _cache = cache;
        _bytes = bytes;
      });
    }
  }

  int get _count =>
      tileCount(widget.bounds, _zoom.start.round(), _zoom.end.round());

  bool get _publicServer => isPublicTileUrl(widget.settings.tileUrl);

  String _size(int bytes) => bytes < 1024 * 1024
      ? '${(bytes / 1024).round()} KB'
      : '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';

  Future<void> _saveUrl() async {
    final error = validateTileUrl(_url.text);
    setState(() => _urlError = error);
    if (error != null) return;
    await widget.settings.setTileUrl(_url.text.trim());
    if (mounted) setState(() => _message = 'Tile source saved.');
  }

  Future<void> _download() async {
    final cache = _cache;
    if (cache == null || _running) return;
    final template = widget.settings.tileUrl;
    final minZ = _zoom.start.round(), maxZ = _zoom.end.round();
    final queue = <(int, int, int)>[
      for (var z = minZ; z <= maxZ; z++)
        for (final (x, y) in tilesIn(widget.bounds, z)) (z, x, y),
    ];
    setState(() {
      _running = true;
      _cancel = false;
      _done = 0;
      _failed = 0;
      _total = queue.length;
      _message = null;
    });
    var next = 0;
    var lastUi = DateTime.fromMillisecondsSinceEpoch(0);
    Future<void> worker() async {
      while (!_cancel && mounted) {
        if (next >= queue.length) return;
        final (z, x, y) = queue[next++];
        try {
          if (await cache.read(template, z, x, y) == null) {
            await cache.write(
              template,
              z,
              x,
              y,
              await fetchTile(template, z, x, y),
            );
          }
        } catch (_) {
          _failed++;
        }
        _done++;
        final now = DateTime.now();
        if (mounted &&
            now.difference(lastUi) >= const Duration(milliseconds: 100)) {
          lastUi = now;
          setState(() {});
        }
      }
    }

    await Future.wait([for (var i = 0; i < 4; i++) worker()]);
    final bytes = await cache.sizeBytes();
    if (!mounted) return;
    setState(() {
      _running = false;
      _bytes = bytes;
      _message = _cancel
          ? 'Stopped after $_done of $_total tiles.'
          : _failed == 0
          ? 'Saved $_total tiles for offline use.'
          : 'Saved ${_total - _failed} tiles; $_failed could not be fetched.';
    });
  }

  Future<void> _clear() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete saved map tiles?'),
        content: const Text(
          'Street maps for places you viewed or downloaded will need the '
          'Internet again.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true || _cache == null) return;
    await _cache!.clear();
    await _load();
    if (mounted) setState(() => _message = 'Saved map tiles deleted.');
  }

  @override
  Widget build(BuildContext context) {
    final count = _count;
    final tooMany = count > maxDownloadTiles;
    final canDownload =
        !_running && !_publicServer && !tooMany && _cache != null;
    return Scaffold(
      appBar: AppBar(title: const Text('Offline map')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            'Street map tiles you view are kept on this phone and work '
            'without a connection. You can also save the area now showing on '
            'the map before you go out of range.',
          ),
          const SizedBox(height: 20),
          Text('Tile source', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          TextField(
            controller: _url,
            keyboardType: TextInputType.url,
            autocorrect: false,
            decoration: InputDecoration(
              border: const OutlineInputBorder(),
              labelText: 'Tile address',
              helperText: 'Use {z}, {x} and {y}',
              errorText: _urlError,
            ),
          ),
          Align(
            alignment: Alignment.centerRight,
            child: Wrap(
              children: [
                TextButton(
                  onPressed: () {
                    _url.text = publicTileUrl;
                    unawaited(_saveUrl());
                  },
                  child: const Text('Use OpenStreetMap'),
                ),
                TextButton(onPressed: _saveUrl, child: const Text('Save')),
              ],
            ),
          ),
          if (_publicServer)
            const Card(
              child: Padding(
                padding: EdgeInsets.all(12),
                child: Text(
                  'The public OpenStreetMap server does not allow bulk '
                  'downloads, so saving an area is off while it is the source. '
                  'Enter the address of a provider whose terms allow offline '
                  'use, such as your own tile account or server, then save an '
                  'area. Tiles you simply view are still kept.',
                ),
              ),
            ),
          const SizedBox(height: 20),
          Text(
            'Area on the map',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 4),
          Text(
            'Zoom ${_zoom.start.round()} to ${_zoom.end.round()}: '
            '$count tiles',
          ),
          RangeSlider(
            values: _zoom,
            min: 4,
            max: 15,
            divisions: 11,
            labels: RangeLabels(
              _zoom.start.round().toString(),
              _zoom.end.round().toString(),
            ),
            onChanged: _running
                ? null
                : (value) => setState(() => _zoom = value),
          ),
          if (tooMany)
            Text(
              'That is over $maxDownloadTiles tiles. Lower the highest zoom or '
              'zoom the map in on a smaller area first.',
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          const SizedBox(height: 8),
          if (_running) ...[
            LinearProgressIndicator(value: _total == 0 ? null : _done / _total),
            const SizedBox(height: 6),
            Text('$_done of $_total tiles'),
            TextButton(
              onPressed: () => setState(() => _cancel = true),
              child: const Text('Stop'),
            ),
          ] else
            FilledButton.icon(
              onPressed: canDownload ? _download : null,
              icon: const Icon(Icons.download),
              label: const Text('Save this area'),
            ),
          if (_message != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(_message!),
            ),
          const Divider(height: 36),
          Text('Saved tiles: ${_bytes == null ? '…' : _size(_bytes!)}'),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: _running || (_bytes ?? 0) == 0 ? null : _clear,
              icon: const Icon(Icons.delete_outline),
              label: const Text('Delete saved tiles'),
            ),
          ),
        ],
      ),
    );
  }
}
