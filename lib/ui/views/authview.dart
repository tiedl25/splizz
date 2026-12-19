import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:splizz/data/database.dart';
import 'package:splizz/resources/strings.dart';
import 'package:splizz/ui/widgets/uiModels.dart';
import 'package:supabase_auth_ui/supabase_auth_ui.dart';

class AuthView extends StatelessWidget {
  late BuildContext context;

  final SharedPreferences prefs;
  final Future<void> Function()? importOfflineData;

  AuthView({super.key, required this.prefs, this.importOfflineData});

  SupaEmailAuth get emailAuth => SupaEmailAuth(
    redirectTo: kIsWeb ? null : "splizz://de.tmc.splizz",
    onSignInComplete: (_) async {
      final currentContext = context;
      await showLoadingEntry(
        context: currentContext,
        onWait: importOfflineData ?? DatabaseHelper.instance.login,
      );
      if (!currentContext.mounted) return;
      Navigator.pushNamedAndRemoveUntil(currentContext, '/', (route) => false);
    },
    onSignUpComplete: (res) => showOverlayMessage(
        context: context, 
        message: checkEmail,
        backgroundColor: Theme.of(context).colorScheme.primary,
      ),
    onError: (error) => showOverlayMessage(
        context: context, 
        message: (error as AuthApiException).message,
        backgroundColor: Theme.of(context).colorScheme.primary,
      )    
  );

  get offlineButton => TextButton(
    style: TextButton.styleFrom(
      foregroundColor: Theme.of(context).textTheme.labelMedium!.color,
      backgroundColor: Theme.of(context).colorScheme.surfaceContainer,
      minimumSize: const Size(double.infinity, 30),
    ),
    onPressed: () {
      prefs.setBool('offline', true);
      Navigator.pushNamedAndRemoveUntil(
          context, '/', (route) => false
      );
    },
    child: Text(
      continueWithoutAccount,
      style: TextStyle(
        fontWeight: FontWeight.bold,
        fontSize: 18,
      )
    )
  );

  @override
  Widget build(BuildContext context) {
    this.context = context;

    return Scaffold(
      body: ListView(
        padding: const EdgeInsets.fromLTRB(24.0, 96.0, 24.0, 24.0),
        children: [
          Column(
            children: [
              Text(
                signIn,
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 18,
                ),
              ),
              const SizedBox(height: 24.0),
              emailAuth,
              if (!kIsWeb) const SizedBox(height: 24.0),
              if (!kIsWeb) offlineButton,
            ],
          ),
        ],
      ),
    );
  }
}
