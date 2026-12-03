import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:one_auth/one_auth.dart';
import 'package:one_auth/src/core/totp_generator.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final testUser = OneAuthUser(
    id: 'user-totp-1',
    name: 'Test User',
    email: 'test@example.com',
    phoneNumber: '01721915013',
    nid: '1234567890',
    accountNumber: '1000200030004',
    dob: '1990-01-01',
  );

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    await OneAuth().checkEnrollmentStatus();
  });

  testWidgets(
    'Enrollment TOTP setup derives secret from earlier nonceBase64 instead of stale stored secret',
    (tester) async {
      const staleSecret = 'JBSWY3DPEHPK3PXP';
      const earlierNonceBase64 = 'ZW5yb2xsbWVudC1ub25jZS1lYXJsaWVyLTEyMw==';
      final expectedSecret =
          OneAuthTotpGenerator.generateSecretFromNonce(earlierNonceBase64);

      expect(expectedSecret, isNot(equals(staleSecret)));

      FlutterSecureStorage.setMockInitialValues({
        'totp_secret_${testUser.id}': staleSecret,
        'totp_secret': staleSecret,
      });

      await tester.pumpWidget(
        MaterialApp(
          home: OneAuthTotpSetupScreen(
            user: testUser,
            sessionToken: 'earlier-session-token',
            nonceBase64: earlierNonceBase64,
            onComplete: () {},
          ),
        ),
      );

      // Wait for the 2-second simulated notification timer
      await tester.pump(const Duration(seconds: 3));

      // Verify secure storage was updated with the secret derived from earlierNonceBase64
      final storedSecret = await OneAuth().getTotpSecret(testUser.id);
      expect(storedSecret, equals(expectedSecret));

      // Verify notification banner displays a valid code for expectedSecret
      final bannerFinder = find.byType(OneAuthNotificationBanner);
      expect(bannerFinder, findsOneWidget);
      final banner = tester.widget<OneAuthNotificationBanner>(bannerFinder);
      expect(
        OneAuthTotpGenerator.verifyCode(expectedSecret, banner.code),
        isTrue,
      );

      // Flush the 30-second auto-hide timer
      await tester.pump(const Duration(seconds: 31));
    },
  );

  testWidgets(
    'Verification flow (isVerification: true) continues using stored secret',
    (tester) async {
      const storedSecret = 'JBSWY3DPEHPK3PXP';
      const someNonceBase64 = 'b3RoZXItbm9uY2UtNDQ0';

      FlutterSecureStorage.setMockInitialValues({
        'totp_secret_${testUser.id}': storedSecret,
        'totp_secret': storedSecret,
      });

      await tester.pumpWidget(
        MaterialApp(
          home: OneAuthTotpSetupScreen(
            user: testUser,
            nonceBase64: someNonceBase64,
            isVerification: true,
            onCompleteCode: (_) {},
          ),
        ),
      );

      await tester.pump(const Duration(seconds: 3));

      expect(await OneAuth().getTotpSecret(testUser.id), equals(storedSecret));

      final bannerFinder = find.byType(OneAuthNotificationBanner);
      expect(bannerFinder, findsOneWidget);
      final banner = tester.widget<OneAuthNotificationBanner>(bannerFinder);
      expect(
        OneAuthTotpGenerator.verifyCode(storedSecret, banner.code),
        isTrue,
      );

      await tester.pump(const Duration(seconds: 31));
    },
  );

  testWidgets(
    'Explicit totpSecret flow (e.g. Change Auth Type) uses provided totpSecret',
    (tester) async {
      const providedSecret = 'GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ';

      await tester.pumpWidget(
        MaterialApp(
          home: OneAuthTotpSetupScreen(
            user: testUser,
            totpSecret: providedSecret,
            nonceBase64: 'aWdub3JlZC1ub25jZQ==',
            onCompleteCode: (_) {},
          ),
        ),
      );

      await tester.pump(const Duration(seconds: 3));

      expect(await OneAuth().getTotpSecret(testUser.id), equals(providedSecret));

      final bannerFinder = find.byType(OneAuthNotificationBanner);
      expect(bannerFinder, findsOneWidget);
      final banner = tester.widget<OneAuthNotificationBanner>(bannerFinder);
      expect(
        OneAuthTotpGenerator.verifyCode(providedSecret, banner.code),
        isTrue,
      );

      await tester.pump(const Duration(seconds: 31));
    },
  );
}
