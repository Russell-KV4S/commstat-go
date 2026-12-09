import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:commstat_go/app_theme.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('an override changes only its color', () {
    final plain = buildTheme(AppThemeChoice.nord, Brightness.dark).colorScheme;
    final changed = buildTheme(AppThemeChoice.nord, Brightness.dark, {
      ThemeColor.accent: const Color(0xffff0000),
    }).colorScheme;
    expect(changed.primary, const Color(0xffff0000));
    expect(changed.surface, plain.surface);
    expect(changed.onSurface, plain.onSurface);
  });

  test('a new accent also recolors chips, the app bar tint and containers', () {
    const red = Color(0xffff0000);
    final plain = buildTheme(
      AppThemeChoice.highContrast,
      Brightness.dark,
    ).colorScheme;
    final changed = buildTheme(AppThemeChoice.highContrast, Brightness.dark, {
      ThemeColor.accent: red,
    }).colorScheme;
    expect(changed.surfaceTint, red);
    expect(changed.secondaryContainer, isNot(plain.secondaryContainer));
    expect(changed.primaryContainer, isNot(plain.primaryContainer));
    // The tint leans toward red, not the old yellow.
    expect(
      changed.secondaryContainer.r,
      greaterThan(changed.secondaryContainer.g),
    );
  });

  test('every theme builds, with and without overrides', () {
    for (final choice in AppThemeChoice.values) {
      for (final brightness in Brightness.values) {
        buildTheme(choice, brightness);
        buildTheme(choice, brightness, {
          for (final color in ThemeColor.values) color: const Color(0xff123456),
        });
      }
    }
  });

  test(
    'colors are saved per theme and reset one at a time or all together',
    () async {
      SharedPreferences.setMockInitialValues({});
      final controller = ThemeController();
      await controller.setColor(
        AppThemeChoice.nord,
        ThemeColor.accent,
        const Color(0xff00ff00),
      );
      await controller.setColor(
        AppThemeChoice.nord,
        ThemeColor.text,
        const Color(0xffffffff),
      );
      expect(controller.overridesFor(AppThemeChoice.dracula), isEmpty);

      final reloaded = ThemeController();
      await reloaded.load();
      expect(
        reloaded.overridesFor(AppThemeChoice.nord)[ThemeColor.accent],
        const Color(0xff00ff00),
      );

      await controller.setColor(AppThemeChoice.nord, ThemeColor.accent, null);
      expect(controller.overridesFor(AppThemeChoice.nord).keys, [
        ThemeColor.text,
      ]);
      await controller.resetColors(AppThemeChoice.nord);
      expect(controller.overridesFor(AppThemeChoice.nord), isEmpty);
    },
  );

  test('Hide SNR is remembered', () async {
    SharedPreferences.setMockInitialValues({});
    await DisplayPrefs.setHideSnr(true);
    DisplayPrefs.hideSnr.value = false;
    await DisplayPrefs.load();
    expect(DisplayPrefs.hideSnr.value, isTrue);
    await DisplayPrefs.setHideSnr(false);
  });

  test('Hide ACKs is remembered', () async {
    SharedPreferences.setMockInitialValues({});
    await DisplayPrefs.setHideAcks(true);
    DisplayPrefs.hideAcks.value = false;
    await DisplayPrefs.load();
    expect(DisplayPrefs.hideAcks.value, isTrue);
    await DisplayPrefs.setHideAcks(false);
  });

  test(
    'ThemeController.load notifies once when choice and overrides load',
    () async {
      SharedPreferences.setMockInitialValues({});
      final setup = ThemeController();
      await setup.select(AppThemeChoice.nord);
      await setup.setColor(
        AppThemeChoice.nord,
        ThemeColor.accent,
        const Color(0xff00ff00),
      );

      final controller = ThemeController();
      var notifications = 0;
      controller.addListener(() => notifications++);
      await controller.load();
      expect(controller.choice, AppThemeChoice.nord);
      expect(notifications, 1);
    },
  );
}
