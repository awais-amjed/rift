import 'package:flutter_test/flutter_test.dart';
import 'package:rift/data/repositories/secure_storage_repository.dart';

void main() {
  test('the Mac keeps secrets in the login keychain, under Rift\'s name', () {
    final options = secureStorageMacOptions();
    expect(options.usesDataProtectionKeychain, isFalse);
    expect(options.accountName, 'com.codingfries.rift');
  });

  test('a dev build keeps its secrets under a name of its own', () {
    final options = secureStorageMacOptions(
      account: 'com.codingfries.rift.dev',
    );
    expect(options.accountName, 'com.codingfries.rift.dev');
    expect(options.usesDataProtectionKeychain, isFalse);
  });
}
