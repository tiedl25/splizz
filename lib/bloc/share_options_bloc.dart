import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class ShareOptionsCubit extends Cubit<({bool guestLink, bool updating})> {
  ShareOptionsCubit() : super((guestLink: false, updating: false));

  final email = TextEditingController();

  void selectGuestLink(bool value) =>
      emit((guestLink: value, updating: state.updating));

  Future<String?> updateGuestAccess(String itemId, String action) async {
    emit((guestLink: state.guestLink, updating: true));
    try {
      return await Supabase.instance.client.rpc<String?>(
        'manage_guest_invitation',
        params: {'target_item_id': itemId, 'action': action},
      );
    } finally {
      if (!isClosed) emit((guestLink: state.guestLink, updating: false));
    }
  }

  @override
  Future<void> close() {
    email.dispose();
    return super.close();
  }
}
