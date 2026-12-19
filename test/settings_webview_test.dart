import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:splizz/bloc/main_bloc.dart';
import 'package:splizz/bloc/settingsview_bloc.dart';
import 'package:splizz/bloc/settingsview_states.dart';
import 'package:splizz/resources/strings.dart';
import 'package:splizz/ui/views/settingsview.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
// ignore: depend_on_referenced_packages
import 'package:url_launcher_platform_interface/link.dart';
// ignore: depend_on_referenced_packages
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';
import 'package:webview_flutter/webview_flutter.dart' show WebViewWidget;
// ignore: depend_on_referenced_packages
import 'package:webview_flutter_platform_interface/webview_flutter_platform_interface.dart';

class _RecordingLauncher extends UrlLauncherPlatform {
  final requests = <(String, String?)>[];

  @override
  LinkDelegate? get linkDelegate => null;

  @override
  Future<bool> launchUrl(String url, LaunchOptions options) async {
    requests.add((url, options.webOnlyWindowName));
    return true;
  }
}

class _RecordingWebView extends WebViewPlatform {
  final requests = <Uri>[];
  final modes = <JavaScriptMode>[];

  @override
  PlatformWebViewController createPlatformWebViewController(
    PlatformWebViewControllerCreationParams params,
  ) => _RecordingController(params, this);

  @override
  PlatformWebViewWidget createPlatformWebViewWidget(
    PlatformWebViewWidgetCreationParams params,
  ) => _PlaceholderWebView(params);
}

class _RecordingController extends PlatformWebViewController {
  _RecordingController(super.params, this.webView) : super.implementation();

  final _RecordingWebView webView;

  @override
  Future<void> loadRequest(LoadRequestParams params) async {
    webView.requests.add(params.uri);
  }

  @override
  Future<void> setJavaScriptMode(JavaScriptMode mode) async {
    webView.modes.add(mode);
  }
}

class _PlaceholderWebView extends PlatformWebViewWidget {
  _PlaceholderWebView(super.params) : super.implementation();

  @override
  Widget build(BuildContext context) => const SizedBox.expand();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    PackageInfo.setMockInitialValues(
      appName: 'Splizz',
      packageName: 'test.splizz',
      version: '3.0.2',
      buildNumber: '51',
      buildSignature: '',
    );
    final supabase = await Supabase.initialize(
      url: 'https://splizz.invalid',
      publishableKey: 'offline-test-key',
      authOptions: const FlutterAuthClientOptions(
        autoRefreshToken: false,
        detectSessionInUri: false,
        localStorage: EmptyLocalStorage(),
      ),
    );
    addTearDown(supabase.dispose);
  });

  testWidgets('settings opens each external page and retains the list', (
    tester,
  ) async {
    final webView = _RecordingWebView();
    final launcher = _RecordingLauncher();
    if (kIsWeb) {
      final original = UrlLauncherPlatform.instance;
      UrlLauncherPlatform.instance = launcher;
      addTearDown(() => UrlLauncherPlatform.instance = original);
    } else {
      WebViewPlatform.instance = webView;
    }
    final prefs = await SharedPreferences.getInstance();
    final theme = ThemeCubit(prefs);
    final settings = SettingsViewCubit(theme);
    addTearDown(theme.close);
    addTearDown(settings.close);
    await tester.pumpWidget(
      MaterialApp(
        home: BlocProvider.value(value: settings, child: SettingsView()),
      ),
    );
    await tester.pumpAndSettle();

    for (final label in [useSystemTheme, privacyPolicy, buyMeACoffee, login]) {
      final tile = find.widgetWithText(ListTile, label);
      final ink = tester.widget<InkWell>(
        find.descendant(of: tile, matching: find.byType(InkWell)).first,
      );
      expect(
        ink.customBorder,
        const RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(15)),
        ),
      );
    }

    for (final (label, pageTitle, url) in [
      (privacyPolicy, privacyPolicy, 'https://tmc.tiedl.rocks/splizz/dsgvo'),
      (buyMeACoffee, buyMeACoffee, 'https://buymeacoffee.com/tiedl'),
      (paypal2, paypal, 'https://paypal.me/tiedl25'),
    ]) {
      final tile = find.widgetWithText(ListTile, label);
      await tester.ensureVisible(tile);
      await tester.tap(tile);
      await tester.pumpAndSettle();
      if (kIsWeb) {
        expect(launcher.requests.last, (url, '_blank'));
      } else {
        expect(find.widgetWithText(AppBar, pageTitle), findsOneWidget);
        expect(find.byType(WebViewWidget), findsOneWidget);
        expect(webView.requests.last, Uri.parse(url));
        await tester.pageBack();
        await tester.pumpAndSettle();
      }
      expect(find.widgetWithText(AppBar, settingsViewTitle), findsOneWidget);
      expect(settings.state.runtimeType, SettingsViewLoaded);
    }
    if (kIsWeb) {
      expect(launcher.requests, hasLength(3));
    } else {
      expect(webView.requests, hasLength(3));
      expect(webView.modes, List.filled(3, JavaScriptMode.unrestricted));
    }
  });
}
