import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum AppThemeChoice {
  system('Follow system', 'Light or dark with your phone'),
  light('Light', 'Default light'),
  dark('Dark', 'Default dark'),
  solarizedDark('Solarized Dark', 'Low-contrast blue-green on dark teal'),
  solarizedLight('Solarized Light', 'Warm paper with blue accents'),
  dracula('Dracula', 'Purple accents on charcoal'),
  nord('Nord', 'Cool arctic blues'),
  gruvbox('Gruvbox', 'Warm retro browns and amber'),
  nightRed('Night red', 'Red on black to protect night vision'),
  tokyoNight('Tokyo Night', 'Deep indigo with soft blue'),
  monokai('Monokai', 'Dark olive with lime accents'),
  catppuccin('Catppuccin', 'Soft mauve on warm dark'),
  ocean('Ocean', 'Deep sea blue with aqua'),
  forest('Forest', 'Dark green with leaf accents'),
  paper('Paper', 'Cream page with brown ink'),
  highContrast('High contrast', 'White and yellow on black');

  const AppThemeChoice(this.label, this.description);
  final String label, description;
}

class _Palette {
  const _Palette(
    this.brightness,
    this.background,
    this.container,
    this.text,
    this.primary,
  );
  final Brightness brightness;
  final Color background, container, text, primary;
}

const _palettes = <AppThemeChoice, _Palette>{
  AppThemeChoice.solarizedDark: _Palette(
    Brightness.dark,
    Color(0xff002b36),
    Color(0xff073642),
    Color(0xff93a1a1),
    Color(0xff2aa198),
  ),
  AppThemeChoice.solarizedLight: _Palette(
    Brightness.light,
    Color(0xfffdf6e3),
    Color(0xffeee8d5),
    Color(0xff586e75),
    Color(0xff268bd2),
  ),
  AppThemeChoice.dracula: _Palette(
    Brightness.dark,
    Color(0xff282a36),
    Color(0xff343746),
    Color(0xfff8f8f2),
    Color(0xffbd93f9),
  ),
  AppThemeChoice.nord: _Palette(
    Brightness.dark,
    Color(0xff2e3440),
    Color(0xff3b4252),
    Color(0xffeceff4),
    Color(0xff88c0d0),
  ),
  AppThemeChoice.gruvbox: _Palette(
    Brightness.dark,
    Color(0xff282828),
    Color(0xff3c3836),
    Color(0xffebdbb2),
    Color(0xffd79921),
  ),
  AppThemeChoice.nightRed: _Palette(
    Brightness.dark,
    Color(0xff000000),
    Color(0xff1a0505),
    Color(0xffe8574a),
    Color(0xffff3b30),
  ),
  AppThemeChoice.tokyoNight: _Palette(
    Brightness.dark,
    Color(0xff1a1b26),
    Color(0xff24283b),
    Color(0xffc0caf5),
    Color(0xff7aa2f7),
  ),
  AppThemeChoice.monokai: _Palette(
    Brightness.dark,
    Color(0xff272822),
    Color(0xff3e3d32),
    Color(0xfff8f8f2),
    Color(0xffa6e22e),
  ),
  AppThemeChoice.catppuccin: _Palette(
    Brightness.dark,
    Color(0xff1e1e2e),
    Color(0xff313244),
    Color(0xffcdd6f4),
    Color(0xffcba6f7),
  ),
  AppThemeChoice.ocean: _Palette(
    Brightness.dark,
    Color(0xff0b1d2a),
    Color(0xff12304a),
    Color(0xffd6ecf5),
    Color(0xff35c9d9),
  ),
  AppThemeChoice.forest: _Palette(
    Brightness.dark,
    Color(0xff12201a),
    Color(0xff1d3328),
    Color(0xffdcebdc),
    Color(0xff7bc47f),
  ),
  AppThemeChoice.paper: _Palette(
    Brightness.light,
    Color(0xfff7f1e3),
    Color(0xffebe2cc),
    Color(0xff3b2f24),
    Color(0xff8a5a2b),
  ),
  AppThemeChoice.highContrast: _Palette(
    Brightness.dark,
    Color(0xff000000),
    Color(0xff1c1c1c),
    Color(0xffffffff),
    Color(0xffffee00),
  ),
};

/// Colors the operator can change on any theme.
enum ThemeColor {
  accent('Accent', 'Buttons, selected items and highlights'),
  background('Background', 'The screen behind everything'),
  panel('Panels', 'Cards and input fields'),
  text('Text', 'Main text and icons');

  const ThemeColor(this.label, this.description);
  final String label, description;
}

typedef ColorOverrides = Map<ThemeColor, Color>;

Color _onColor(Color color) =>
    ThemeData.estimateBrightnessForColor(color) == Brightness.dark
    ? Colors.white
    : Colors.black;

ThemeData buildTheme(
  AppThemeChoice choice,
  Brightness systemBrightness, [
  ColorOverrides overrides = const {},
]) {
  final palette = _palettes[choice];
  ColorScheme scheme;
  if (palette == null) {
    final brightness = switch (choice) {
      AppThemeChoice.light => Brightness.light,
      AppThemeChoice.dark => Brightness.dark,
      _ => systemBrightness,
    };
    scheme = ColorScheme.fromSeed(
      seedColor: const Color(0xff247264),
      brightness: brightness,
    );
  } else {
    final dark = palette.brightness == Brightness.dark;
    Color mix(double amount) => Color.lerp(
      palette.container,
      dark ? Colors.white : Colors.black,
      amount,
    )!;
    scheme =
        ColorScheme.fromSeed(
          seedColor: palette.primary,
          brightness: palette.brightness,
        ).copyWith(
          primary: palette.primary,
          onPrimary:
              ThemeData.estimateBrightnessForColor(palette.primary) ==
                  Brightness.dark
              ? Colors.white
              : Colors.black,
          surface: palette.background,
          onSurface: palette.text,
          onSurfaceVariant: palette.text.withValues(alpha: 0.75),
          surfaceContainerLowest: palette.background,
          surfaceContainerLow: palette.container,
          surfaceContainer: mix(0.04),
          surfaceContainerHigh: mix(0.08),
          surfaceContainerHighest: mix(0.12),
          outlineVariant: palette.text.withValues(alpha: 0.3),
        );
  }
  if (overrides.isNotEmpty) {
    final dark = scheme.brightness == Brightness.dark;
    final panel = overrides[ThemeColor.panel];
    Color mix(double amount) => Color.lerp(
      panel ?? scheme.surfaceContainerLow,
      dark ? Colors.white : Colors.black,
      amount,
    )!;
    final accent = overrides[ThemeColor.accent];
    final background = overrides[ThemeColor.background];
    // Chips, the app bar and highlighted buttons use containers that were
    // derived from the original accent, so they follow the new one.
    Color? tint(Color? accent, double amount) => accent == null
        ? null
        : Color.lerp(background ?? scheme.surface, accent, amount);
    Color? tinted(Color? accent, double amount) {
      final fill = tint(accent, amount);
      return fill == null ? null : _onColor(fill);
    }

    final text = overrides[ThemeColor.text];
    scheme = scheme.copyWith(
      primary: accent,
      onPrimary: accent == null ? null : _onColor(accent),
      primaryContainer: tint(accent, 0.35),
      onPrimaryContainer: tinted(accent, 0.35),
      secondaryContainer: tint(accent, 0.28),
      onSecondaryContainer: tinted(accent, 0.28),
      surfaceTint: accent,
      inversePrimary: accent,
      surface: background,
      surfaceContainerLowest: background,
      onSurface: text,
      onSurfaceVariant: text?.withValues(alpha: 0.75),
      outlineVariant: text?.withValues(alpha: 0.3),
      surfaceContainerLow: panel,
      surfaceContainer: panel == null ? null : mix(0.04),
      surfaceContainerHigh: panel == null ? null : mix(0.08),
      surfaceContainerHighest: panel == null ? null : mix(0.12),
    );
  }
  return ThemeData(
    colorScheme: scheme,
    scaffoldBackgroundColor: scheme.surface,
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: scheme.surfaceContainerLow,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
    ),
    cardTheme: CardThemeData(
      color: scheme.surfaceContainerLow,
      elevation: 0,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      margin: EdgeInsets.zero,
    ),
  );
}

/// Display choices that are not colors.
class DisplayPrefs {
  DisplayPrefs._();
  static const _hideSnrKey = 'hide_snr';
  static const _hideHeartbeatsKey = 'hide_heartbeats';
  static const _hideAcksKey = 'hide_acks';

  /// Hides signal reports: the dB figure on items, and "SNR?" queries and
  /// "SNR -12" replies in the traffic list.
  static final hideSnr = ValueNotifier<bool>(false);

  /// Leaves heartbeats out of the traffic list, unless that type is picked.
  static final hideHeartbeats = ValueNotifier<bool>(false);

  /// Leaves bare acknowledgements, such as "ACK N0CALL ACK ◊", out of the
  /// traffic list.
  static final hideAcks = ValueNotifier<bool>(false);

  static Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      hideSnr.value = prefs.getBool(_hideSnrKey) ?? false;
      hideHeartbeats.value = prefs.getBool(_hideHeartbeatsKey) ?? false;
      hideAcks.value = prefs.getBool(_hideAcksKey) ?? false;
    } catch (_) {
      // Signal reports stay visible.
    }
  }

  static Future<void> setHideSnr(bool value) async {
    hideSnr.value = value;
    try {
      await (await SharedPreferences.getInstance()).setBool(_hideSnrKey, value);
    } catch (_) {
      // The choice still applies for this session.
    }
  }

  static Future<void> setHideHeartbeats(bool value) async {
    hideHeartbeats.value = value;
    try {
      await (await SharedPreferences.getInstance()).setBool(
        _hideHeartbeatsKey,
        value,
      );
    } catch (_) {
      // The choice still applies for this session.
    }
  }

  static Future<void> setHideAcks(bool value) async {
    hideAcks.value = value;
    try {
      await (await SharedPreferences.getInstance()).setBool(_hideAcksKey, value);
    } catch (_) {
      // The choice still applies for this session.
    }
  }
}

/// The saved appearance. Follows the system until the operator picks another.
class ThemeController extends ChangeNotifier {
  static const _key = 'theme';
  static const _colorsKey = 'theme_colors';
  AppThemeChoice choice = AppThemeChoice.system;
  final Map<String, Map<String, int>> _overrides = {};

  /// The operator's changes to [theme], empty when it is untouched.
  ColorOverrides overridesFor(AppThemeChoice theme) => {
    for (final entry
        in (_overrides[theme.name] ?? const <String, int>{}).entries)
      for (final color in ThemeColor.values)
        if (color.name == entry.key) color: Color(entry.value),
  };

  Future<void> setColor(AppThemeChoice theme, ThemeColor color, Color? value) {
    final map = _overrides.putIfAbsent(theme.name, () => {});
    if (value == null) {
      map.remove(color.name);
    } else {
      map[color.name] = value.toARGB32();
    }
    if (map.isEmpty) _overrides.remove(theme.name);
    notifyListeners();
    return _saveColors();
  }

  Future<void> resetColors(AppThemeChoice theme) {
    _overrides.remove(theme.name);
    notifyListeners();
    return _saveColors();
  }

  Future<void> _saveColors() async {
    try {
      await (await SharedPreferences.getInstance()).setString(
        _colorsKey,
        jsonEncode(_overrides),
      );
    } catch (_) {
      // The colors still apply for this session.
    }
  }

  Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final name = prefs.getString(_key);
      final stored = prefs.getString(_colorsKey);
      var changed = false;
      if (stored != null) {
        final decoded = jsonDecode(stored) as Map<String, Object?>;
        _overrides.clear();
        for (final entry in decoded.entries) {
          _overrides[entry.key] = {
            for (final item in (entry.value as Map<String, Object?>).entries)
              item.key: item.value as int,
          };
        }
        changed = true;
      }
      final saved = AppThemeChoice.values.where((value) => value.name == name);
      if (saved.isNotEmpty && saved.first != choice) {
        choice = saved.first;
        changed = true;
      }
      if (changed) notifyListeners();
    } catch (_) {
      // Keep following the system.
    }
  }

  Future<void> select(AppThemeChoice next) async {
    if (next == choice) return;
    choice = next;
    notifyListeners();
    try {
      await (await SharedPreferences.getInstance()).setString(_key, next.name);
    } catch (_) {
      // The choice still applies for this session.
    }
  }
}

class AppearanceScreen extends StatelessWidget {
  const AppearanceScreen({super.key, required this.controller});
  final ThemeController controller;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) => Scaffold(
      appBar: AppBar(title: const Text('Appearance')),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: FilledButton.tonalIcon(
            onPressed: () => Navigator.push<void>(
              context,
              MaterialPageRoute(
                builder: (_) => ColorAdjustScreen(controller: controller),
              ),
            ),
            icon: const Icon(Icons.palette_outlined),
            label: Text(
              controller.overridesFor(controller.choice).isEmpty
                  ? 'Adjust colors of ${controller.choice.label}'
                  : 'Adjust colors (changed)',
            ),
          ),
        ),
      ),
      body: RadioGroup<AppThemeChoice>(
        groupValue: controller.choice,
        onChanged: (value) {
          if (value != null) controller.select(value);
        },
        child: ListView(
          children: [
            ValueListenableBuilder<bool>(
              valueListenable: DisplayPrefs.hideSnr,
              builder: (context, hide, _) => SwitchListTile(
                title: const Text('Hide SNR'),
                subtitle: const Text(
                  'Hide signal reports: the dB figure on items and '
                  'SNR queries and replies in the traffic list',
                ),
                value: hide,
                onChanged: DisplayPrefs.setHideSnr,
              ),
            ),
            ValueListenableBuilder<bool>(
              valueListenable: DisplayPrefs.hideHeartbeats,
              builder: (context, hide, _) => SwitchListTile(
                title: const Text('Hide heartbeats'),
                subtitle: const Text(
                  'Leave heartbeats out of the traffic list. Pick Heartbeat '
                  'under More to see them',
                ),
                value: hide,
                onChanged: DisplayPrefs.setHideHeartbeats,
              ),
            ),
            ValueListenableBuilder<bool>(
              valueListenable: DisplayPrefs.hideAcks,
              builder: (context, hide, _) => SwitchListTile(
                title: const Text('Hide ACKs'),
                subtitle: const Text(
                  'Leave bare acknowledgements, such as "ACK N0CALL ACK", '
                  'out of the traffic list',
                ),
                value: hide,
                onChanged: DisplayPrefs.setHideAcks,
              ),
            ),
            const Divider(),
            for (final choice in AppThemeChoice.values)
              RadioListTile<AppThemeChoice>(
                value: choice,
                title: Text(choice.label),
                subtitle: Text(choice.description),
                secondary: _Swatch(choice),
              ),
          ],
        ),
      ),
    ),
  );
}

class _Swatch extends StatelessWidget {
  const _Swatch(this.choice);
  final AppThemeChoice choice;

  @override
  Widget build(BuildContext context) {
    final palette = _palettes[choice];
    final (back, accent) = palette != null
        ? (palette.background, palette.primary)
        : switch (choice) {
            AppThemeChoice.light => (
              const Color(0xfff6fbf8),
              const Color(0xff247264),
            ),
            AppThemeChoice.dark => (
              const Color(0xff101414),
              const Color(0xff7fd4c0),
            ),
            _ => (const Color(0xff7a8a85), const Color(0xff247264)),
          };
    return Container(
      width: 40,
      height: 28,
      decoration: BoxDecoration(
        color: back,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
      ),
      alignment: Alignment.bottomRight,
      padding: const EdgeInsets.all(4),
      child: Container(
        width: 12,
        height: 8,
        decoration: BoxDecoration(
          color: accent,
          borderRadius: BorderRadius.circular(2),
        ),
      ),
    );
  }
}

/// Change individual colors of the selected theme, with a reset for each color
/// and one for the whole theme.
class ColorAdjustScreen extends StatelessWidget {
  const ColorAdjustScreen({super.key, required this.controller});
  final ThemeController controller;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      final choice = controller.choice;
      final overrides = controller.overridesFor(choice);
      final base = buildTheme(
        choice,
        MediaQuery.platformBrightnessOf(context),
      ).colorScheme;
      Color current(ThemeColor color) =>
          overrides[color] ??
          switch (color) {
            ThemeColor.accent => base.primary,
            ThemeColor.background => base.surface,
            ThemeColor.panel => base.surfaceContainerLow,
            ThemeColor.text => base.onSurface,
          };
      return Scaffold(
        appBar: AppBar(
          title: Text('Colors: ${choice.label}'),
          actions: [
            TextButton(
              onPressed: overrides.isEmpty
                  ? null
                  : () => controller.resetColors(choice),
              child: const Text('Reset all'),
            ),
          ],
        ),
        body: ListView(
          children: [
            for (final color in ThemeColor.values)
              ListTile(
                leading: _ColorDot(current(color)),
                title: Text(color.label),
                subtitle: Text(
                  overrides.containsKey(color)
                      ? '${color.description} (changed)'
                      : color.description,
                ),
                trailing: overrides.containsKey(color)
                    ? IconButton(
                        tooltip: 'Reset ${color.label}',
                        icon: const Icon(Icons.restart_alt),
                        onPressed: () =>
                            controller.setColor(choice, color, null),
                      )
                    : null,
                onTap: () async {
                  final picked = await showDialog<Color>(
                    context: context,
                    builder: (_) => _ColorDialog(
                      title: color.label,
                      initial: current(color),
                    ),
                  );
                  if (picked != null) {
                    await controller.setColor(choice, color, picked);
                  }
                },
              ),
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text(
                'Changes apply to this theme only. Each color has its own '
                'reset, and Reset all puts the whole theme back.',
              ),
            ),
          ],
        ),
      );
    },
  );
}

class _ColorDot extends StatelessWidget {
  const _ColorDot(this.color);
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    width: 36,
    height: 36,
    decoration: BoxDecoration(
      color: color,
      shape: BoxShape.circle,
      border: Border.all(color: Theme.of(context).colorScheme.outline),
    ),
  );
}

String _hex(Color color) =>
    (color.toARGB32() & 0xffffff).toRadixString(16).padLeft(6, '0');

Color? _parseHex(String text) {
  final clean = text.trim().replaceFirst('#', '');
  if (!RegExp(r'^[0-9a-fA-F]{6}$').hasMatch(clean)) return null;
  return Color(0xff000000 | int.parse(clean, radix: 16));
}

class _ColorDialog extends StatefulWidget {
  const _ColorDialog({required this.title, required this.initial});
  final String title;
  final Color initial;

  @override
  State<_ColorDialog> createState() => _ColorDialogState();
}

class _ColorDialogState extends State<_ColorDialog> {
  late var _color = widget.initial;
  late final _hexField = TextEditingController(text: _hex(widget.initial));

  static const _presets = [
    0xff247264,
    0xff2aa198,
    0xff268bd2,
    0xff7aa2f7,
    0xffbd93f9,
    0xffcba6f7,
    0xffff3b30,
    0xffff9500,
    0xffd79921,
    0xffffee00,
    0xffa6e22e,
    0xff7bc47f,
    0xff000000,
    0xff1a1b26,
    0xff282a36,
    0xff2e3440,
    0xfff7f1e3,
    0xffffffff,
  ];

  @override
  void dispose() {
    _hexField.dispose();
    super.dispose();
  }

  void _set(Color color) => setState(() {
    _color = color;
    _hexField.text = _hex(color);
  });

  Widget _slider(String label, double value, ValueChanged<double> change) =>
      Row(
        children: [
          SizedBox(width: 16, child: Text(label)),
          Expanded(
            child: Slider(value: value, max: 255, onChanged: change),
          ),
        ],
      );

  @override
  Widget build(BuildContext context) {
    final r = (_color.r * 255).round().toDouble();
    final g = (_color.g * 255).round().toDouble();
    final b = (_color.b * 255).round().toDouble();
    Color rgb(double r, double g, double b) =>
        Color.fromARGB(255, r.round(), g.round(), b.round());
    return AlertDialog(
      title: Text(widget.title),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              height: 48,
              decoration: BoxDecoration(
                color: _color,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: Theme.of(context).colorScheme.outline,
                ),
              ),
            ),
            const SizedBox(height: 8),
            _slider('R', r, (v) => _set(rgb(v, g, b))),
            _slider('G', g, (v) => _set(rgb(r, v, b))),
            _slider('B', b, (v) => _set(rgb(r, g, v))),
            TextField(
              controller: _hexField,
              decoration: const InputDecoration(
                labelText: 'Hex color',
                prefixText: '#',
              ),
              maxLength: 7,
              onChanged: (text) {
                final parsed = _parseHex(text);
                if (parsed != null) setState(() => _color = parsed);
              },
            ),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final value in _presets)
                  InkWell(
                    onTap: () => _set(Color(value)),
                    child: _ColorDot(Color(value)),
                  ),
              ],
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, _color),
          child: const Text('Use'),
        ),
      ],
    );
  }
}
