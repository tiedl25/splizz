import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:splizz/bloc/auth_invitation_bloc.dart';
import 'package:splizz/data/database.dart';
import 'package:splizz/resources/strings.dart';
import 'package:splizz/resources/invitation_link.dart';
import 'package:splizz/ui/widgets/customDialog.dart';
import 'package:splizz/ui/widgets/uiModels.dart';
import 'package:supabase_auth_ui/supabase_auth_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class AuthView extends StatelessWidget {
  const AuthView({
    super.key,
    required this.prefs,
    this.importOfflineData,
    this.redirectTo,
    this.initiallySigningIn = true,
    this.onAuthenticated,
    this.invitationId,
    this.allowsGuests = false,
    this.signedInContent,
  }) : assert(invitationId == null || signedInContent != null);

  final SharedPreferences prefs;
  final Future<void> Function()? importOfflineData;
  final String? redirectTo;
  final bool initiallySigningIn;
  final Future<void> Function()? onAuthenticated;
  final String? invitationId;
  final bool allowsGuests;
  final Widget? signedInContent;

  String? get authRedirect {
    final id = invitationId;
    if (id != null)
      return invitationLink(id, allowsGuests: allowsGuests).toString();
    return redirectTo ?? (kIsWeb ? null : 'splizz://de.tmc.splizz');
  }

  Future<void> _showInvitation(
    BuildContext context,
    AuthInvitationCubit cubit,
    String userId,
  ) async {
    if (await cubit.skipPrompt(userId) ||
        !context.mounted ||
        Supabase.instance.client.auth.currentUser?.id != userId)
      return;

    final requiresAccount =
        Supabase.instance.client.auth.currentUser?.isAnonymous == true &&
        (!kIsWeb || !allowsGuests);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => CustomDialog(
        content: Text(
          requiresAccount
              ? invitationAccountRequired
              : invitedToSplizz2,
          style: const TextStyle(fontSize: 20),
        ),
        rightText: requiresAccount ? createAccount : dialogOk,
        onConfirmed: () {},
      ),
    );
    if (!context.mounted || confirmed != true) return;
    if (requiresAccount) {
      cubit.showAccountForm();
    } else {
      await showLoadingEntry(
        context: context,
        onWait: () => _joinInvitation(context, cubit),
      );
    }
  }

  Future<void> _joinInvitation(
    BuildContext context,
    AuthInvitationCubit cubit, {
    bool asGuest = false,
  }) async {
    final result = await cubit.joinInvitation(asGuest: asGuest);
    if (!context.mounted) return;
    if (result.message case final message?) _showMessage(context, message);
    if (result.joined && !kIsWeb) {
      Navigator.of(context).pushNamedAndRemoveUntil('/', (route) => false);
    }
  }

  void _showMessage(BuildContext context, String message) {
    if (!context.mounted) return;
    showOverlayMessage(
      context: context,
      message: message,
      backgroundColor: Theme.of(context).colorScheme.primary,
    );
  }

  Future<void> _onAuthenticated(
    BuildContext context,
    AuthInvitationCubit cubit,
  ) async {
    if (invitationId != null) {
      if (!kIsWeb && !cubit.state.open) {
        await showLoadingEntry(
          context: context,
          onWait: importOfflineData ?? DatabaseHelper.instance.login,
        );
        if (!context.mounted) return;
        await prefs.setBool('offline', false);
      }
      await _joinInvitation(context, cubit);
      return;
    }
    if (onAuthenticated != null) {
      await onAuthenticated!();
      return;
    }
    await showLoadingEntry(
      context: context,
      onWait: importOfflineData ?? DatabaseHelper.instance.login,
    );
    if (!context.mounted) return;
    Navigator.pushNamedAndRemoveUntil(context, '/', (route) => false);
  }

  Widget _emailAuth(BuildContext context, AuthInvitationCubit cubit) =>
      SupaEmailAuth(
        redirectTo: authRedirect,
        isInitiallySigningIn: !cubit.state.accountForm && initiallySigningIn,
        onSignInComplete: (_) => _onAuthenticated(context, cubit),
        onSignUpComplete: (response) {
          if ((invitationId != null || onAuthenticated != null) &&
              response.session?.user.isAnonymous == false) {
            _onAuthenticated(context, cubit);
          } else {
            _showMessage(context, checkEmail);
          }
        },
        onError: (error) => _showMessage(
          context,
          error is AuthApiException
              ? error.message
              : signInTryAgain,
        ),
      );

  Widget _secondaryButton(
    BuildContext context,
    String label,
    VoidCallback onPressed,
  ) => TextButton(
    style: TextButton.styleFrom(
      foregroundColor: Theme.of(context).textTheme.labelMedium!.color,
      backgroundColor: Theme.of(context).colorScheme.surfaceContainer,
      minimumSize: const Size(double.infinity, 30),
    ),
    onPressed: onPressed,
    child: Text(
      label,
      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
    ),
  );

  @override
  Widget build(BuildContext context) => BlocProvider(
    create: (_) {
      final cubit = AuthInvitationCubit(prefs, invitationId, allowsGuests);
      final userId = cubit.signedInUserId;
      if (userId != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (context.mounted && !cubit.isClosed) {
            _showInvitation(context, cubit, userId);
          }
        });
      }
      return cubit;
    },
    child: Builder(builder: _buildAuth),
  );

  Widget _buildAuth(BuildContext context) {
    final cubit = context.watch<AuthInvitationCubit>();
    final state = cubit.state;
    if (state.open && !state.accountForm) return signedInContent!;
    final invitation = invitationId != null;

    return Scaffold(
      appBar: invitation && !kIsWeb ? AppBar() : null,
      body: ListView(
        padding: const EdgeInsets.fromLTRB(24.0, 96.0, 24.0, 24.0),
        children: [
          Column(
            children: [
              Text(
                invitation ? joinSplizzGroupTitle : signIn,
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
              ),
              const SizedBox(height: 24.0),
              if (invitation) ...[
                const Text(invitedToSplizz2, textAlign: TextAlign.center),
                const SizedBox(height: 16),
                if (kIsWeb && allowsGuests && !state.joining) ...[
                  _secondaryButton(
                    context,
                    joinAsGuest,
                    () => _joinInvitation(context, cubit, asGuest: true),
                  ),
                  const SizedBox(height: 16),
                ],
              ],
              if (state.joining)
                const CircularProgressIndicator()
              else
                _emailAuth(context, cubit),
              if (!kIsWeb && !invitation) ...[
                const SizedBox(height: 24),
                _secondaryButton(context, continueWithoutAccount, () {
                  prefs.setBool('offline', true);
                  Navigator.pushNamedAndRemoveUntil(
                    context,
                    '/',
                    (route) => false,
                  );
                }),
              ],
            ],
          ),
        ],
      ),
    );
  }
}
