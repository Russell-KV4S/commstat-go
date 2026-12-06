import 'package:material_ui/material_ui.dart';

import 'traffic.dart';

enum Channel {
  radio('Radio', Icons.cell_tower),
  internet('Internet', Icons.public),
  both('Radio + Internet', Icons.sync_alt),
  local('Local only', Icons.smartphone);

  const Channel(this.label, this.icon);
  final String label;
  final IconData icon;
}

/// How an item travelled: JS8Call and DIRECTED.TXT are radio, the CommStat
/// backbone is the Internet.
Channel channelOf(TrafficEntry entry) => switch (entry.source) {
  TrafficSource.js8 || TrafficSource.directedFile =>
    entry.direction == Direction.published ? Channel.both : Channel.radio,
  TrafficSource.backbone => Channel.internet,
  TrafficSource.local => Channel.local,
};

class ChannelBadge extends StatelessWidget {
  const ChannelBadge(this.entry, {super.key});

  final TrafficEntry entry;

  @override
  Widget build(BuildContext context) {
    final channel = channelOf(entry);
    final scheme = Theme.of(context).colorScheme;
    final (background, foreground) = switch (channel) {
      Channel.radio => (scheme.tertiaryContainer, scheme.onTertiaryContainer),
      Channel.internet => (scheme.primaryContainer, scheme.onPrimaryContainer),
      Channel.both => (scheme.secondaryContainer, scheme.onSecondaryContainer),
      Channel.local => (
        scheme.surfaceContainerHighest,
        scheme.onSurfaceVariant,
      ),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(channel.icon, size: 14, color: foreground),
          const SizedBox(width: 4),
          Text(
            channel.label,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: foreground,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}
