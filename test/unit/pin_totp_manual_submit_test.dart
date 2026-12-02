import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:one_auth/one_auth.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final testUser = OneAuthUser(
    id: 'user-1',
    name: 'Test User',
    email: 'test@example.com',
    phoneNumber: '01721915013',
    nid: '1234567890',
    accountNumber: '1000200030004',
    dob: '1990-01-01',
  );

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
  });

  testWidgets(
    'OneAuthTotpSetupScreen does not auto-submit on 6th digit; submits only on button tap',
    (tester) async {
      String? submittedCode;

      await tester.pumpWidget(
        MaterialApp(
          home: OneAuthTotpSetupScreen(
            user: testUser,
            totpSecret: 'JBSWY3DPEHPK3PXP',
            onCompleteCode: (code) => submittedCode = code,
          ),
        ),
      );

      final fields = find.byType(TextField);
      expect(fields, findsNWidgets(6));

      for (int i = 0; i < 6; i++) {
        await tester.enterText(fields.at(i), '${i + 1}');
        await tester.pump();
      }

      // Must NOT auto-submit while typing
      expect(submittedCode, isNull);

      // Tapping confirm button triggers submission
      await tester.tap(find.text('Verify and Activate'));
      await tester.pump();

      expect(submittedCode, '123456');
    },
  );

  testWidgets(
    'OneAuthPinVerificationScreen (4-digit PIN) does not auto-submit when last digit is entered',
    (tester) async {
      bool completed = false;

      await tester.pumpWidget(
        MaterialApp(
          home: OneAuthPinVerificationScreen(
            txnId: 'txn-1',
            txnHash: 'hash-1',
            pinLength: 4,
            onComplete: () => completed = true,
          ),
        ),
      );

      final fields = find.byType(TextField);
      expect(fields, findsNWidgets(4));

      for (int i = 0; i < 4; i++) {
        await tester.enterText(fields.at(i), '${i + 1}');
        await tester.pump();
      }

      // Still showing Authorize (not Authorizing...) and no SnackBar error/auto-call
      expect(find.text('Authorize'), findsOneWidget);
      expect(find.text('Authorizing...'), findsNothing);
      expect(completed, isFalse);
    },
  );

  testWidgets(
    'OneAuthPinVerificationScreen (6-digit TOTP) does not auto-submit when last digit is entered',
    (tester) async {
      bool completed = false;

      await tester.pumpWidget(
        MaterialApp(
          home: OneAuthPinVerificationScreen(
            txnId: 'txn-1',
            txnHash: 'hash-1',
            pinLength: 6,
            onComplete: () => completed = true,
          ),
        ),
      );

      final fields = find.byType(TextField);
      expect(fields, findsNWidgets(6));

      for (int i = 0; i < 6; i++) {
        await tester.enterText(fields.at(i), '${i + 1}');
        await tester.pump();
      }

      expect(find.text('Authorize'), findsOneWidget);
      expect(find.text('Authorizing...'), findsNothing);
      expect(completed, isFalse);

      // Flush the 2s simulated notification delay timer in OneAuthPinVerificationScreen
      await tester.pump(const Duration(seconds: 3));
    },
  );
}
