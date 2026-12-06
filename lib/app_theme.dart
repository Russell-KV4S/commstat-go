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
  AppThemeChoice.highContrast: _Palette(
    Brightness.dark,
    Color(0xff000000),
    Color(0xff1c1c1c),
    Color(0xffffffff),
    Color(0xffffee00),
  ),
};

ThemeData buildTheme(AppThemeChoice choice, Brightness systemBrightness) {
  final palette = _palettes[choice];
  final ColorScheme scheme;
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

/// The saved appearance. Follows the system until the operator picks another.
class ThemeController extends ChangeNotifier {
  static const _key = 'theme';
  AppThemeChoice choice = AppThemeChoice.system;

  Future<void> load() async {
    try {
      final name = (await SharedPreferences.getInstance()).getString(_key);
      final saved = AppThemeChoice.values.where((value) => value.name == name);
      if (saved.isNotEmpty && saved.first != choice) {
        choice = saved.first;
        notifyListeners();
      }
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
      body: RadioGroup<AppThemeChoice>(
        groupValue: controller.choice,
        onChanged: (value) {
          if (value != null) controller.select(value);
        },
        child: ListView(
          children: [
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
