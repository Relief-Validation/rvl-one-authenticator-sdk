import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:one_auth/one_auth.dart';
import 'package:one_auth/src/widgets/push_challenge_widgets.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final testUser = OneAuthUser(
    id: 'user-nm-1',
    name: 'Test User',
    email: 'test@example.com',
    phoneNumber: '01721915013',
    nid: '1234567890',
    accountNumber: '1000200030004',
    dob: '1990-01-01',
  );

  setUp(() {
    OneAuth().changeAuthTypeFlow.clearLatestChallengeData();
  });

  testWidgets(
    'Selecting a wrong number during Change Auth Type confirmation cancels and returns false',
    (tester) async {
      dynamic completedResult;

      await tester.pumpWidget(
        MaterialApp(
          home: OneAuthChangeAuthTypePushScreen(
            user: testUser,
            sessionToken: 'sess-1',
            preferredAuthenticationType: 'NUMBER_MATCHING',
            type: PushSetupType.matching,
            initialNumberMatchingCode: '42',
            isVerification: false,
            onComplete: (res) => completedResult = res,
          ),
        ),
      );
      await tester.pump();

      final card = tester.widget<OneAuthNumberMatchingCard>(
        find.byType(OneAuthNumberMatchingCard),
      );
      final wrongChoice = card.choices.firstWhere((c) => c != '042');

      await tester.tap(find.text(wrongChoice));
      await tester.pump();

      expect(completedResult, isFalse);
      expect(
        find.text(
          'Incorrect number selected. Authentication type change cancelled.',
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'Selecting a wrong number during Change Auth Type verification fails and returns false',
    (tester) async {
      dynamic completedResult;

      await tester.pumpWidget(
        MaterialApp(
          home: OneAuthChangeAuthTypePushScreen(
            user: testUser,
            sessionToken: 'sess-2',
            preferredAuthenticationType: 'NUMBER_MATCHING',
            type: PushSetupType.matching,
            initialNumberMatchingCode: '108',
            isVerification: true,
            onComplete: (res) => completedResult = res,
          ),
        ),
      );
      await tester.pump();

      final card = tester.widget<OneAuthNumberMatchingCard>(
        find.byType(OneAuthNumberMatchingCard),
      );
      final wrongChoice = card.choices.firstWhere((c) => c != '108');

      await tester.tap(find.text(wrongChoice));
      await tester.pump();

      expect(completedResult, isFalse);
      expect(
        find.text('Incorrect number selected. Verification failed.'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'Does not show fake choices before code arrives and accepts only the matching number from push stream',
    (tester) async {
      dynamic completedResult;

      await tester.pumpWidget(
        MaterialApp(
          home: OneAuthChangeAuthTypePushScreen(
            user: testUser,
            sessionToken: 'sess-3',
            preferredAuthenticationType: 'NUMBER_MATCHING',
            type: PushSetupType.matching,
            isVerification: false,
            onComplete: (res) => completedResult = res,
          ),
        ),
      );
      await tester.pump();

      // No choices should be rendered before the real code arrives
      expect(find.byType(OneAuthNumberMatchingCard), findsNothing);

      // Push arrives with expected numberMatchingCode
      OneAuth().notifyChallengeReceived(
        {'numberMatchingCode': '77'},
        flowType: OneAuthPushFlowType.changeAuthType,
      );
      await tester.pump();

      expect(find.byType(OneAuthNumberMatchingCard), findsOneWidget);

      await tester.tap(find.text('077'));
      await tester.pump();

      expect(completedResult, equals('077'));
    },
  );
}
