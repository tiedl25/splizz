import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:splizz/bloc/main_bloc.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final (system, dark, expected) in [
    (null, null, ThemeMode.system),
    (true, true, ThemeMode.system),
    (false, null, ThemeMode.light),
    (false, true, ThemeMode.dark),
  ]) {
    test('restores theme with system=$system and dark=$dark', () async {
      SharedPreferences.setMockInitialValues({
        if (system != null) 'systemTheme': system,
        if (dark != null) 'darkMode': dark,
      });
      final cubit = ThemeCubit(await SharedPreferences.getInstance());
      addTearDown(cubit.close);
      expect(cubit.state, expected);
    });
  }

  testWidgets('persists theme changes and restores the manual preference', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final cubit = ThemeCubit(prefs);
    addTearDown(cubit.close);

    await cubit.toggleSystemTheme(false, Brightness.dark);
    expect(cubit.state, ThemeMode.light);
    expect(prefs.getBool('systemTheme'), isFalse);
    await cubit.toggleDarkMode(true, Brightness.light);
    expect(cubit.state, ThemeMode.dark);
    expect(prefs.getBool('darkMode'), isTrue);
    await cubit.toggleSystemTheme(true, Brightness.light);
    expect(cubit.state, ThemeMode.system);
    await cubit.toggleSystemTheme(false, Brightness.light);
    expect(cubit.state, ThemeMode.dark);
    await cubit.toggleDarkMode(false, Brightness.dark);
    expect(cubit.state, ThemeMode.light);
    expect(prefs.getBool('darkMode'), isFalse);
    await tester.pump();
  });

  testWidgets('system theme uses platform brightness for system icons', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final cubit = ThemeCubit(await SharedPreferences.getInstance());
    addTearDown(cubit.close);
    cubit.changeIconBrightness(Brightness.dark);
    await tester.pump();
    expect(SystemChrome.latestStyle?.statusBarIconBrightness, Brightness.dark);
    expect(
      SystemChrome.latestStyle?.systemNavigationBarIconBrightness,
      Brightness.dark,
    );

    cubit.changeIconBrightness(Brightness.light);
    await tester.pump();
    expect(SystemChrome.latestStyle?.statusBarIconBrightness, Brightness.light);
    expect(
      SystemChrome.latestStyle?.systemNavigationBarIconBrightness,
      Brightness.light,
    );
  });
}
