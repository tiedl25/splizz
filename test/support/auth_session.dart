import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

Map<String, dynamic> testSessionData() {
  final expiry = DateTime.now().add(const Duration(hours: 1));
  final payload = base64Url.encode(
    utf8.encode(jsonEncode({'exp': expiry.millisecondsSinceEpoch ~/ 1000})),
  );
  return {
    'access_token': 'eyJhbGciOiJIUzI1NiJ9.$payload.signature',
    'refresh_token': 'test-refresh-token',
    'token_type': 'bearer',
    'user': {
      'id': 'alex',
      'email': 'alex@example.com',
      'app_metadata': <String, Object>{},
      'user_metadata': <String, Object>{},
      'aud': 'authenticated',
      'created_at': '2025-06-01T00:00:00Z',
    },
  };
}

Future<void> restoreTestSession() async {
  final auth = Supabase.instance.client.auth;
  await auth.recoverSession(jsonEncode(testSessionData()));
  addTearDown(() => auth.signOut(scope: SignOutScope.local));
}
