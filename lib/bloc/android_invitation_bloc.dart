import 'dart:async';

import 'package:app_links/app_links.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:splizz/resources/invitation_link.dart';

class AndroidInvitationCubit extends Cubit<SplizzInvitation?> {
  AndroidInvitationCubit() : super(null) {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!isClosed) _listen();
    });
  }

  final navigatorKey = GlobalKey<NavigatorState>();
  StreamSubscription<Uri>? _invitationLinks;
  void _listen() {
    final links = AppLinks();
    _invitationLinks = links.uriLinkStream.listen(
      _openAndroidInvitation,
      onError: (Object error) =>
          debugPrint('Could not read invitation: $error'),
    );
    unawaited(
      links.getInitialLink().then<void>(
        _openAndroidInvitation,
        onError: (Object error) =>
            debugPrint('Could not read initial invitation: $error'),
      ),
    );
  }

  void _openAndroidInvitation(Uri? uri) {
    if (isClosed || uri == null) return;
    final invitation = parseAndroidInvitationLink(uri);
    if (invitation != null && invitation != state) emit(invitation);
  }

  void finishInvitation(SplizzInvitation invitation) {
    if (!isClosed && state == invitation) emit(null);
  }

  @override
  Future<void> close() async {
    await _invitationLinks?.cancel();
    return super.close();
  }
}
