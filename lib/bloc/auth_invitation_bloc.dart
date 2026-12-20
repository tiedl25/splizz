import 'package:flutter/foundation.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:splizz/data/database.dart';
import 'package:splizz/resources/strings.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class AuthInvitationCubit
    extends Cubit<({bool joining, bool open, bool accountForm})> {
  AuthInvitationCubit(this.prefs, this.invitationId, this.allowsGuests)
    : _client = Supabase.instance.client,
      super((
        joining: false,
        open:
            invitationId != null &&
            Supabase.instance.client.auth.currentUser != null,
        accountForm: false,
      ));

  final SharedPreferences prefs;
  final String? invitationId;
  final bool allowsGuests;
  final SupabaseClient _client;

  String? get signedInUserId =>
      invitationId == null ? null : _client.auth.currentUser?.id;

  String _acceptedKey(String userId) =>
      'accepted-invitation:$userId:$allowsGuests:$invitationId';

  Future<bool> skipPrompt(String userId) async {
    if (!allowsGuests && prefs.get(_acceptedKey(userId)) == true) return true;
    try {
      if (!await _hasJoined(userId, invitationId!)) return false;
      if (!isClosed && !allowsGuests) {
        await prefs.setBool(_acceptedKey(userId), true);
      }
      return true;
    } on Exception {
      // The confirmation remains available when the membership check fails.
      return false;
    }
  }

  void showAccountForm() =>
      emit((joining: state.joining, open: state.open, accountForm: true));

  Future<bool> _hasJoined(String userId, String invitationId) async {
    final accepted = prefs.get(_acceptedKey(userId));
    if (allowsGuests && accepted is String) {
      final db = await DatabaseHelper.instance.database;
      final membership = await db.getOptional(
        'SELECT id FROM shared WHERE item_id = ? AND user_id = ?',
        [accepted, userId],
      );
      return membership != null;
    }
    return _client
        .rpc<bool>(
          'has_joined_invitation',
          params: {'invitation_id': invitationId, 'guest_link': allowsGuests},
        )
        .timeout(const Duration(seconds: 5));
  }

  Future<({bool joined, String? message})> joinInvitation({
    bool asGuest = false,
  }) async {
    if (state.joining) return (joined: false, message: null);
    emit((joining: true, open: state.open, accountForm: state.accountForm));
    try {
      if (kIsWeb && asGuest && _client.auth.currentSession == null) {
        await _client.auth.signInAnonymously();
      }
      if (!kIsWeb && _client.auth.currentUser?.isAnonymous != false) {
        return (joined: false, message: logInForSharing);
      }
      final id = invitationId!;
      String? guestItemId;
      if (allowsGuests) {
        guestItemId = await _client.rpc<String?>(
          'claim_guest_invitation',
          params: {'invitation_id': id},
        );
        if (guestItemId == null) {
          return (
            joined: false,
            message: guestLinkUnavailable,
          );
        }
        final db = await DatabaseHelper.instance.database;
        await DatabaseHelper.instance
            .watchGroupIds(db)
            .timeout(const Duration(seconds: 25))
            .firstWhere((rows) => rows.any((row) => row['id'] == guestItemId));
      } else {
        final db = await DatabaseHelper.instance.database;
        await db.waitForFirstSync().timeout(const Duration(seconds: 25));
        final result = await DatabaseHelper.instance.confirmPermission(
          id,
          db: db,
        );
        if (!result.isSuccess && result.message != itemAlreadyAdded) {
          return (joined: false, message: result.message ?? notAuthorized);
        }
      }
      final userId = _client.auth.currentUser?.id;
      if (userId != null) {
        final key = _acceptedKey(userId);
        if (guestItemId != null) {
          await prefs.setString(key, guestItemId);
        } else {
          await prefs.setBool(key, true);
        }
      }
      if (!isClosed) emit((joining: true, open: true, accountForm: false));
      return (joined: true, message: null);
    } on Exception {
      return (joined: false, message: joinGroupTryAgain);
    } finally {
      if (!isClosed)
        emit((
          joining: false,
          open: state.open,
          accountForm: state.accountForm,
        ));
    }
  }
}
