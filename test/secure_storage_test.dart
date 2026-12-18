import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:googleapis_auth/auth_io.dart';
import 'package:splizz/data/secure_storage.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  test('returns null when no credentials are saved', () async {
    expect(await SecureStorage().getCredentials(), isNull);
  });

  test('saves, overwrites and clears credentials', () async {
    final expiry = DateTime.utc(2030, 1, 1);
    final storage = SecureStorage();
    await storage.saveCredentials(
      AccessToken('Bearer', 'first', expiry),
      'refresh-first',
    );
    expect(await storage.getCredentials(), {
      'type': 'Bearer',
      'data': 'first',
      'expiry': expiry.toString(),
      'refreshToken': 'refresh-first',
    });
    await storage.saveCredentials(
      AccessToken('Bearer', 'second', expiry),
      'refresh-second',
    );
    final credentials = await SecureStorage().getCredentials();
    expect(credentials?['data'], 'second');
    expect(credentials?['refreshToken'], 'refresh-second');
    await storage.clear();
    expect(await storage.getCredentials(), isNull);
  });
}
