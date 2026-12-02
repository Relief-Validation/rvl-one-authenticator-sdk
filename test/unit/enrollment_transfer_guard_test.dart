import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:one_auth/one_auth.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Enrollment completion guard for transfers', () {
    setUp(() {
      FlutterSecureStorage.setMockInitialValues({});
    });

    test('checkEnrollmentStatus returns invalid when nothing is stored locally', () async {
      final status = await OneAuth().checkEnrollmentStatus('USER-123');
      expect(status['valid'], isFalse);
      expect(status['reason'], 'CERTIFICATE_NOT_FOUND');
      expect(await OneAuth().hasPersistedEnrollment(), isFalse);
    });

    test('pending_enrollment_data alone does NOT count as enrolled and clearPendingEnrollment removes it', () async {
      FlutterSecureStorage.setMockInitialValues({
        'device_uuid': 'dev-uuid-1',
        'pending_enrollment_data': jsonEncode({
          'deviceUuid': 'dev-uuid-1',
          'certificateSerial': 'PENDING-SERIAL-999',
          'certificatePem': '-----BEGIN CERTIFICATE-----\nPENDING\n-----END CERTIFICATE-----',
        }),
      });

      expect(await OneAuth().hasPersistedEnrollment(), isFalse);

      final status = await OneAuth().checkEnrollmentStatus('USER-123');
      expect(status['valid'], isFalse);
      expect(status['reason'], 'CERTIFICATE_NOT_FOUND');

      await OneAuth().clearPendingEnrollment();
      const storage = FlutterSecureStorage();
      expect(await storage.read(key: 'pending_enrollment_data'), isNull);
    });

    test('submitTransactionSignature rejects and does NOT auto-persist pending_enrollment_data', () async {
      FlutterSecureStorage.setMockInitialValues({
        'device_uuid': 'dev-uuid-1',
        'pending_enrollment_data': jsonEncode({
          'deviceUuid': 'dev-uuid-1',
          'certificateSerial': 'PENDING-SERIAL-999',
          'certificatePem': '-----BEGIN CERTIFICATE-----\nPENDING\n-----END CERTIFICATE-----',
        }),
      });

      // Ensure SDK is initialized enough to reach storage check
      await OneAuth().ensureInitializedForFlow();

      await expectLater(
        OneAuth().submitTransactionSignature(
          txnId: 'txn-1',
          txnHash: 'hash-1',
          pin: '1234',
          authType: 'PIN',
        ),
        throwsA(isA<OneAuthValidationException>()),
      );

      // Verify pending_enrollment_data was NOT promoted into persisted credentials
      const storage = FlutterSecureStorage();
      expect(await storage.read(key: 'certificate_serial'), isNull);
      expect(await storage.read(key: 'issued_certificate'), isNull);
    });

    testWidgets('verifyTransaction returns false and blocks screen when device is not enrolled', (tester) async {
      FlutterSecureStorage.setMockInitialValues({});
      bool? result;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () async {
                  result = await OneAuth().verifyTransaction(
                    context,
                    txnId: 'txn-1',
                    txnHash: 'hash-1',
                    authType: 'PIN',
                    transactionRequest: {
                      'customerUniqueKey': 'USER-123',
                    },
                  );
                },
                child: const Text('Verify'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Verify'));
      await tester.pumpAndSettle();

      expect(result, isFalse);
      expect(find.byType(OneAuthPinVerificationScreen), findsNothing);
      expect(
        find.text('OneAuth is not Active. Please complete enrollment first.'),
        findsOneWidget,
      );
    });
  });
}
