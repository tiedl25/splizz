import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:splizz/bloc/settingsview_states.dart';
import 'package:splizz/resources/strings.dart';
import 'package:splizz/ui/widgets/uiModels.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:splizz/bloc/settingsview_bloc.dart';
import 'package:splizz/ui/widgets/customDialog.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';

class SettingsView extends StatelessWidget {
  Future<void> showLogoutDialog(BuildContext context) async {
    final cubit = context.read<SettingsViewCubit>();

    return showDialog<void>(
      context: context,
      builder: (BuildContext context) {
        return CustomDialog(
          content: Text(
            logoutDialogTitle,
            style: TextStyle(fontSize: 20),
          ),
          pop: false,
          onConfirmed: () async => await showLoadingEntry(
            context: context,
            onWait: () async => await cubit.confirmLogout(),
          ),
          onDismissed: () async => cubit.dismissLogout(),
        );
      },
    );
  }

  static final _privacyPolicyUrl = Uri.https('tmc.tiedl.rocks', '/splizz/dsgvo');
  static final _coffeeUrl = Uri.https('buymeacoffee.com', '/tiedl');
  static final _paypalUrl = Uri.https('paypal.me', '/tiedl25');

  Future<void> showPrivacyPolicyWebView(BuildContext context) async {
    final cubit = context.read<SettingsViewCubit>();
    await _openPage(context, privacyPolicy, _privacyPolicyUrl);
    cubit.closePrivacyPolicy();
  }

  Future<void> showBuyMeACoffee(BuildContext context) =>
      _openPage(context, buyMeACoffee, _coffeeUrl);

  Future<void> showPaypal(BuildContext context) =>
      _openPage(context, paypal, _paypalUrl);

  Future<void> _openPage(BuildContext context, String title, Uri url) async {
    if (kIsWeb) {
      final opened = await launchUrl(url, webOnlyWindowName: '_blank');
      if (!opened && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(couldNotOpenPage(title))),
        );
      }
      return;
    }

    await Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (context) => Scaffold(
          backgroundColor: Theme.of(context).colorScheme.surface,
          appBar: AppBar(title: Text(title)),
          body: WebViewWidget(
            gestureRecognizers: {
              Factory<VerticalDragGestureRecognizer>(
                () => VerticalDragGestureRecognizer(),
              ),
            },
            controller: WebViewController()
              ..loadRequest(url)
              ..setJavaScriptMode(JavaScriptMode.unrestricted),
          ),
        ),
      ),
    );
  }

  Widget _settingsSection(BuildContext context, {required Widget child}) {
    const padding = 5.0;
    const radius = 20.0;
    return Padding(
      padding: const EdgeInsets.all(10),
      child: Material(
        color: Theme.of(context).colorScheme.surfaceContainer,
        borderRadius: BorderRadius.circular(radius),
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: const EdgeInsets.all(padding),
          child: ListTileTheme.merge(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(radius - padding),
            ),
            child: child,
          ),
        ),
      ),
    );
  }

  Widget themeSegment(systemTheme, darkMode, BuildContext context) {
    final cubit = context.read<SettingsViewCubit>();

    return _settingsSection(
      context,
      child: Column(
        children: [
          SwitchListTile(
            title: Text(useSystemTheme),
            value: systemTheme,
            onChanged: (_) async => cubit.updateTheme(MediaQuery.of(context).platformBrightness),
          ),
          const Divider(
            thickness: 0.2,
            indent: 15,
            endIndent: 15,
          ),
          SwitchListTile(
            title: Text(darkModeText),
            value: darkMode,
            tileColor: systemTheme
              ? Theme.of(context).colorScheme.surfaceContainer
              : null,
            onChanged: systemTheme
              ? null
              : (_) async => cubit.updateDarkMode(MediaQuery.of(context).platformBrightness)
          ),
        ],
      ),
    );
  }

  Widget infoSegment(String version, BuildContext context) {
    final cubit = context.read<SettingsViewCubit>();

    return _settingsSection(
      context,
      child: Column(
        children: [
          ListTile(
            title: Text(versionText),
            subtitle: Text(version),
          ),
          const Divider(
            thickness: 0.2,
            indent: 15,
            endIndent: 15,
          ),
          ListTile(
            title: Text(privacyPolicy),
            trailing: Icon(Icons.open_in_browser),
            onTap: kIsWeb
                ? () => _openPage(context, privacyPolicy, _privacyPolicyUrl)
                : cubit.showPrivacyPolicy,
          ),
        ],
      ),
    );
  }

  Widget userSegment(BuildContext context) {
    final cubit = context.read<SettingsViewCubit>();

    return _settingsSection(
      context,
      child: Supabase.instance.client.auth.currentUser?.isAnonymous == true
        ? Column(
            children: [
              ListTile(
                title: const Text(createAccount),
                onTap: () => Navigator.pushNamed(context, '/upgrade'),
              ),
              const Divider(
                thickness: 0.2,
                indent: 15,
                endIndent: 15,
              ),
              ListTile(
                title: Text(logout),
                trailing: Icon(Icons.logout),
                onTap: cubit.showLogoutDialog,
              ),
            ],
          )
        : Supabase.instance.client.auth.currentSession != null
        ? ListTile(
            title: Text(logout),
            trailing: Icon(Icons.logout),
            onTap: () => cubit.showLogoutDialog(),
          )
        : ListTile(
            title: Text(login),
            trailing: Icon(Icons.login),
            onTap: () async => cubit.login(),
          ),
    );
  }

  Widget donationSegment(BuildContext context) {
    return _settingsSection(
      context,
      child: Column(
        children: [
          ListTile(
            title: Text(buyMeACoffee),
            trailing: Icon(Icons.coffee),
            onTap: () => showBuyMeACoffee(context),
          ),
          const Divider(
            thickness: 0.2,
            indent: 15,
            endIndent: 15,
          ),
          ListTile(
            title: Text(paypal2),
            trailing: Icon(Icons.paypal),
            onTap: () => showPaypal(context),
          )
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cubit = context.read<SettingsViewCubit>();

    return Scaffold(
      backgroundColor: Theme.of(context).colorScheme.surface,
      appBar: AppBar(
        title: Text(settingsViewTitle),
        systemOverlayStyle: SystemUiOverlayStyle(
            systemNavigationBarColor: Colors.transparent, // Navigation bar
        ),
      ),
      body: BlocConsumer<SettingsViewCubit, SettingsViewState>(
        bloc: cubit,
        listenWhen: (_, current) => current is SettingsViewListener,
        listener: (context, state) {
          switch (state.runtimeType) {
            case SettingsViewShowPrivacyPolicy:
              showPrivacyPolicyWebView(context);
              break;
            case SettingsViewShowLogoutDialog:
              showLogoutDialog(context);
              break;
            case SettingsViewLogin:
              Navigator.pushNamedAndRemoveUntil(context, '/auth', (route) => false);
              break;
            case SettingsViewLogout:
              Navigator.pushNamedAndRemoveUntil(context, '/', (route) => false);
              break;
          }
        },
        buildWhen: (_, current) => current is SettingsViewLoaded || current is SettingsViewLoading,
        builder: (context, state) {
          return state.runtimeType == SettingsViewLoading
            ? Center(child: CircularProgressIndicator())
            : SingleChildScrollView(
              child: Column(
                  children: [
                    themeSegment((state as SettingsViewLoaded).systemTheme, state.darkMode, context),
                    infoSegment(state.version, context),
                    donationSegment(context),
                    userSegment(context),
                  ]
                ),
            );
        },
      ),
    );
  }
}
