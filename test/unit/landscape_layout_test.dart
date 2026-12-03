import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:one_auth/one_auth.dart';
import 'package:one_auth/src/widgets/app_bar.dart';
import 'package:one_auth/src/widgets/primary_button.dart';
import 'package:one_auth/src/widgets/responsive_layout.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final testUser = OneAuthUser(
    id: 'user-1',
    name: 'Rezaul Karim',
    email: 'rezaul.karim@example.com',
    phoneNumber: '01721915013',
    nid: '19901234567890123',
    accountNumber: '1000200030004',
    dob: '1990-01-15',
  );

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
  });

  Future<void> pumpAtSize(
    WidgetTester tester,
    Widget screen,
    Size size,
  ) async {
    final errors = <FlutterErrorDetails>[];
    final previousOnError = FlutterError.onError;
    FlutterError.onError = (details) {
      errors.add(details);
    };

    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;

    try {
      await tester.pumpWidget(MaterialApp(home: screen));
      await tester.pump(const Duration(milliseconds: 100));
    } finally {
      FlutterError.onError = previousOnError;
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    }

    final overflowErrors = errors
        .where((e) => e.exceptionAsString().contains('RenderFlex overflowed'))
        .toList();
    expect(
      overflowErrors,
      isEmpty,
      reason:
          'Expected no RenderFlex overflows at $size, but found:\n'
          '${overflowErrors.map((e) => e.exceptionAsString()).join('\n')}',
    );
  }

  group('OneAuthResponsiveBody', () {
    testWidgets('renders without overflow in portrait and compact landscape', (
      tester,
    ) async {
      final widget = Scaffold(
        appBar: const OneAuthAppBar(),
        body: OneAuthResponsiveBody(
          centerVertically: true,
          footer: OneAuthPrimaryButton(label: 'Continue', onPressed: () {}),
          child: const Column(
            children: [
              Icon(Icons.security, size: 100),
              SizedBox(height: 24),
              Text('Security Verification'),
              SizedBox(height: 16),
              Text('Please verify your identity to proceed.'),
            ],
          ),
        ),
      );

      await pumpAtSize(tester, widget, const Size(390, 844));
      await pumpAtSize(tester, widget, const Size(800, 360));
      await pumpAtSize(tester, widget, const Size(640, 300));
    });

    testWidgets(
      'preserves TextField focus and state when soft keyboard shrinks viewport below compactHeightThreshold',
      (tester) async {
        final focusNode = FocusNode();
        addTearDown(focusNode.dispose);

        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
          tester.view.resetViewInsets();
        });

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              appBar: const OneAuthAppBar(),
              body: OneAuthResponsiveBody(
                footer: OneAuthPrimaryButton(label: 'Continue', onPressed: () {}),
                child: TextField(focusNode: focusNode),
              ),
            ),
          ),
        );

        await tester.tap(find.byType(TextField));
        await tester.pump();
        expect(focusNode.hasFocus, isTrue);

        final editableStateBefore = tester.state<EditableTextState>(
          find.byType(EditableText),
        );

        // Simulate soft keyboard opening and shrinking body height below 440dp.
        tester.view.viewInsets = const FakeViewPadding(bottom: 420);
        await tester.pumpAndSettle();

        final editableStateAfter = tester.state<EditableTextState>(
          find.byType(EditableText),
        );
        expect(focusNode.hasFocus, isTrue);
        expect(identical(editableStateBefore, editableStateAfter), isTrue);
      },
    );
  });

  group('OneAuth SDK screens render without RenderFlex overflow in landscape', () {
    final landscapeSizes = [const Size(800, 360), const Size(640, 300)];

    testWidgets('OneAuthSetupScreen', (tester) async {
      for (final size in landscapeSizes) {
        await pumpAtSize(
          tester,
          OneAuthSetupScreen(
            user: testUser,
            onConfirm: () {},
            onCancel: () {},
          ),
          size,
        );
      }
    });

    testWidgets('OneAuthStatusScreen', (tester) async {
      for (final size in landscapeSizes) {
        await pumpAtSize(
          tester,
          OneAuthStatusScreen(
            user: testUser,
            currentStep: 2,
            onComplete: () {},
          ),
          size,
        );
      }
    });

    testWidgets('OneAuthBiometricSetupScreen', (tester) async {
      for (final size in landscapeSizes) {
        await pumpAtSize(
          tester,
          OneAuthBiometricSetupScreen(
            user: testUser,
            onComplete: () {},
          ),
          size,
        );
      }
    });

    testWidgets('OneAuthBiometricVerificationScreen', (tester) async {
      for (final size in landscapeSizes) {
        await pumpAtSize(
          tester,
          OneAuthBiometricVerificationScreen(
            txnId: 'txn-1',
            txnHash: 'hash-1',
            onComplete: () {},
          ),
          size,
        );
      }
    });

    testWidgets('OneAuthPinSetupScreen', (tester) async {
      for (final size in landscapeSizes) {
        await pumpAtSize(
          tester,
          OneAuthPinSetupScreen(
            user: testUser,
            onComplete: (_) {},
          ),
          size,
        );
      }
    });

    testWidgets('OneAuthPinVerificationScreen', (tester) async {
      for (final size in landscapeSizes) {
        await pumpAtSize(
          tester,
          OneAuthPinVerificationScreen(
            txnId: 'txn-1',
            txnHash: 'hash-1',
            onComplete: () {},
          ),
          size,
        );
      }
    });

    testWidgets('OneAuthTotpSetupScreen', (tester) async {
      for (final size in landscapeSizes) {
        await pumpAtSize(
          tester,
          OneAuthTotpSetupScreen(
            user: testUser,
            totpSecret: 'JBSWY3DPEHPK3PXP',
            onComplete: () {},
          ),
          size,
        );
      }
    });

    testWidgets('OneAuthPushSetupScreen (approval & matching)', (tester) async {
      for (final type in PushSetupType.values) {
        for (final size in landscapeSizes) {
          await pumpAtSize(
            tester,
            OneAuthPushSetupScreen(
              user: testUser,
              type: type,
              onComplete: () {},
            ),
            size,
          );
        }
      }
    });

    testWidgets('OneAuthPushVerificationScreen (PUSH & NUMBER_MATCHING)', (
      tester,
    ) async {
      for (final authType in ['PUSH', 'NUMBER_MATCHING']) {
        for (final size in landscapeSizes) {
          await pumpAtSize(
            tester,
            OneAuthPushVerificationScreen(
              txnId: 'txn-1',
              txnHash: 'hash-1',
              authType: authType,
              numberMatchingCode: authType == 'NUMBER_MATCHING' ? '42' : null,
              onComplete: () {},
            ),
            size,
          );
        }
      }
    });

    testWidgets('OneAuthChangeAuthTypePushScreen (approval & matching)', (
      tester,
    ) async {
      for (final type in PushSetupType.values) {
        for (final size in landscapeSizes) {
          await pumpAtSize(
            tester,
            OneAuthChangeAuthTypePushScreen(
              user: testUser,
              preferredAuthenticationType:
                  type == PushSetupType.matching ? 'NUMBER_MATCHING' : 'PUSH',
              type: type,
              initialNumberMatchingCode:
                  type == PushSetupType.matching ? '42' : null,
              onComplete: (_) {},
            ),
            size,
          );
        }
      }
    });
  });
}
