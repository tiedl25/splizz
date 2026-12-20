import 'package:flutter/foundation.dart';

const _webUrl = String.fromEnvironment(
  'SPLIZZ_GUEST_WEB_URL',
  defaultValue: 'https://splizz.tiedl.rocks/',
);

typedef SplizzInvitation = ({String id, bool allowsGuests});

SplizzInvitation? parseInvitationLink(Uri uri) {
  final query = uri.queryParameters;
  final legacyGuest = query['invite'] == null ? query['guest'] : null;
  final id = query['invite'] ?? legacyGuest;
  if (id == null ||
      !RegExp(r'^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$').hasMatch(id)) {
    return null;
  }
  return (id: id, allowsGuests: legacyGuest != null || query['guest'] == '1');
}

SplizzInvitation? parseAndroidInvitationLink(Uri uri) {
  final base = Uri.parse(_webUrl);
  if (uri.scheme != base.scheme ||
      uri.host != base.host ||
      uri.port != base.port ||
      uri.path != base.path) {
    return null;
  }
  return parseInvitationLink(uri);
}

Uri invitationLink(String id, {bool allowsGuests = false}) {
  final base = kIsWeb ? Uri.base : Uri.parse(_webUrl);
  return base.replace(
    queryParameters: {'invite': id, if (allowsGuests) 'guest': '1'},
  ).removeFragment();
}
