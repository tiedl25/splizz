import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:in_app_update/in_app_update.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:splizz/bloc/main_bloc.dart';
import 'package:splizz/bloc/android_invitation_bloc.dart';
import 'package:splizz/data/app_config.dart';
import 'package:splizz/resources/strings.dart';
import 'package:splizz/resources/invitation_link.dart';

import 'package:splizz/bloc/masterview_bloc.dart';
import 'package:splizz/bloc/settingsview_bloc.dart';
import 'package:splizz/ui/views/masterview.dart';
import 'package:splizz/ui/views/settingsview.dart';
import 'package:splizz/ui/views/authview.dart';
import 'package:splizz/ui/theme/dark_theme.dart';
import 'package:splizz/ui/theme/light_theme.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  SystemChrome.setSystemUIOverlayStyle(
    SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      systemNavigationBarColor: Colors.transparent,
    ),
  );

  if (kIsWeb) {
    AppConfig.checkWebConfig();
  } else {
    await dotenv.load(fileName: 'keys.env');
  }

  await Supabase.initialize(
    url: kIsWeb
        ? AppConfig.webSupabaseUrl
        : dotenv.get(AppConfig.isDebug ? 'DEBUG_SUPABASE_URL' : 'SUPABASE_URL'),
    publishableKey: kIsWeb
        ? AppConfig.webSupabaseKey
        : dotenv.get(
            AppConfig.isDebug ? 'DEBUG_SUPABASE_ANON_KEY' : 'SUPABASE_ANON_KEY',
          ),
  );

  final SharedPreferences sharedPreferences =
      await SharedPreferences.getInstance();

  // Ensure offline setting exists
  if (kIsWeb || sharedPreferences.getBool('offline') == null) {
    await sharedPreferences.setBool('offline', false);
  }

  if (!kIsWeb && !AppConfig.isDebug) {
    await checkAppUpdate();
  }

  runApp(MyApp(sharedPreferences: sharedPreferences));
}

Future<void> checkAppUpdate() async {
  try {
    final update = await InAppUpdate.checkForUpdate();
    if (update.updateAvailability != UpdateAvailability.updateAvailable) return;

    if (update.immediateUpdateAllowed) {
      await InAppUpdate.performImmediateUpdate();
    } else if (update.flexibleUpdateAllowed) {
      final result = await InAppUpdate.startFlexibleUpdate();
      if (result == AppUpdateResult.success) {
        await InAppUpdate.completeFlexibleUpdate();
      }
    }
  } on PlatformException catch (error) {
    debugPrint('Play Store Update Error: ${error.code} - ${error.message}');
  } catch (error) {
    debugPrint('Unknown update error: $error');
  }
}

class MyApp extends StatelessWidget {
  const MyApp({super.key, required this.sharedPreferences});

  final SharedPreferences sharedPreferences;

  Widget _invitationScreen(SplizzInvitation invitation, ThemeMode themeMode) {
    return AuthView(
      invitationId: invitation.id,
      allowsGuests: invitation.allowsGuests,
      prefs: sharedPreferences,
      signedInContent: SplashView(
        prefs: sharedPreferences,
        themeMode: themeMode,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return MultiBlocProvider(
      providers: [
        BlocProvider<AndroidInvitationCubit>(
          create: (_) => AndroidInvitationCubit(),
        ),
        // Provide the ThemeCubit used for updating the app theme.
        BlocProvider<ThemeCubit>(create: (_) => ThemeCubit(sharedPreferences)),
      ],
      child: BlocListener<AndroidInvitationCubit, SplizzInvitation?>(
        listenWhen: (_, invitation) => invitation != null,
        listener: (context, invitation) async {
          final cubit = context.read<AndroidInvitationCubit>();
          try {
            await cubit.navigatorKey.currentState?.pushNamed<void>(
              '/invitation',
              arguments: invitation,
            );
          } finally {
            cubit.finishInvitation(invitation!);
          }
        },
        child: BlocBuilder<ThemeCubit, ThemeMode>(
          builder: (context, themeMode) {
            return MaterialApp(
              navigatorKey: context.read<AndroidInvitationCubit>().navigatorKey,
              title: appTitle,
              theme: lightTheme,
              darkTheme: darkTheme,
              themeMode: themeMode,
              initialRoute: '/',
              routes: {
                '/': (context) {
                  final splash = SplashView(
                    prefs: sharedPreferences,
                    themeMode: themeMode,
                  );
                  final invitation = kIsWeb
                      ? parseInvitationLink(Uri.base)
                      : null;
                  return invitation == null
                      ? splash
                      : _invitationScreen(invitation, themeMode);
                },
                '/invitation': (context) => _invitationScreen(
                  ModalRoute.of(context)!.settings.arguments
                      as SplizzInvitation,
                  themeMode,
                ),
                '/auth': (context) => AuthView(prefs: sharedPreferences),
                '/upgrade': (context) => AuthView(
                  prefs: sharedPreferences,
                  initiallySigningIn: false,
                  redirectTo: Uri.base
                      .replace(queryParameters: const {})
                      .removeFragment()
                      .toString(),
                  onAuthenticated: () async {
                    if (context.mounted) Navigator.of(context).pop();
                  },
                ),
                '/home': (context) => BlocProvider(
                  create: (_) => MasterViewCubit(sharedPreferences),
                  child: MasterView(themeMode: themeMode),
                ),
                '/settings': (context) => BlocProvider(
                  create: (_) => SettingsViewCubit(context.read<ThemeCubit>()),
                  child: SettingsView(),
                ),
              },
              debugShowCheckedModeBanner: false,
              builder: kIsWeb
                  ? (context, child) {
                      const maxWidth = 500.0;
                      final media = MediaQuery.of(context);
                      if (media.size.width <= maxWidth) return child!;
                      return ColoredBox(
                        color: Theme.of(context).colorScheme.surfaceContainer,
                        child: Center(
                          child: SizedBox(
                            width: maxWidth,
                            height: media.size.height,
                            child: MediaQuery(
                              data: media.copyWith(
                                size: Size(maxWidth, media.size.height),
                              ),
                              child: child!,
                            ),
                          ),
                        ),
                      );
                    }
                  : null,
            );
          },
        ),
      ),
    );
  }
}
