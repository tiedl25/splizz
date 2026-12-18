import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:splizz/bloc/main_bloc.dart';
import 'package:splizz/bloc/settingsview_bloc.dart';
import 'package:splizz/bloc/settingsview_states.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late SharedPreferences prefs;
  late SettingsViewCubit settings;
  late ThemeCubit theme;

  setUp(() async {
    SharedPreferences.setMockInitialValues({
      'offline': true,
      'systemTheme': true,
      'darkMode': false,
    });
    PackageInfo.setMockInitialValues(
      appName: 'Splizz',
      packageName: 'test.splizz',
      version: '3.0.2',
      buildNumber: '51',
      buildSignature: '',
    );
    prefs = await SharedPreferences.getInstance();
    theme = ThemeCubit(prefs);
    settings = SettingsViewCubit(theme);
    addTearDown(theme.close);
    addTearDown(settings.close);
    await settings.stream.firstWhere((state) => state is SettingsViewLoaded);
  });

  test('loads version and preferences and updates both theme cubits', () async {
    final initial = settings.state as SettingsViewLoaded;
    expect(initial.version, '3.0.2');
    expect(initial.systemTheme, isTrue);
    expect(initial.darkMode, isFalse);

    final manualSettings = settings.stream.first;
    final manualTheme = theme.stream.first;
    settings.updateTheme(Brightness.dark);
    expect((await manualSettings as SettingsViewLoaded).systemTheme, isFalse);
    expect(await manualTheme, ThemeMode.light);

    final darkSettings = settings.stream.first;
    final darkTheme = theme.stream.first;
    settings.updateDarkMode(Brightness.light);
    expect((await darkSettings as SettingsViewLoaded).darkMode, isTrue);
    expect(await darkTheme, ThemeMode.dark);
    expect(prefs.getBool('systemTheme'), isFalse);
    expect(prefs.getBool('darkMode'), isTrue);
  });

  test(
    'opening and dismissing transient dialogs restores loaded settings',
    () async {
      final emitted = settings.stream.take(6).toList();
      settings.showLogoutDialog();
      settings.dismissLogout();
      settings.showPrivacyPolicy();
      settings.closePrivacyPolicy();

      expect(await emitted, [
        isA<SettingsViewShowLogoutDialog>(),
        isA<SettingsViewLogoutDialog>(),
        isA<SettingsViewLoaded>(),
        isA<SettingsViewShowPrivacyPolicy>(),
        isA<SettingsViewPrivacyPolicy>(),
        isA<SettingsViewLoaded>(),
      ]);
      expect((settings.state as SettingsViewLoaded).version, '3.0.2');
      expect(prefs.getBool('offline'), isTrue);
    },
  );

  test('login clears offline mode before signaling navigation', () async {
    final navigation = settings.stream.first;
    await settings.login();
    expect(prefs.getBool('offline'), isFalse);
    expect(await navigation, isA<SettingsViewLogin>());
  });
}
