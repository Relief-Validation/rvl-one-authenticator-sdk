import 'package:flutter_test/flutter_test.dart';
import 'package:one_auth/one_auth.dart';

void main() {
  group('OneAuthPushFlowType resolution', () {
    test('routes explicit flowType markers to the exact flow', () {
      expect(
        resolveOneAuthPushFlowType({'flowType': 'CHANGE_AUTH_TYPE'}),
        OneAuthPushFlowType.changeAuthType,
      );
      expect(
        resolveOneAuthPushFlowType({'action': 'AUTH_TYPE_CHANGE'}),
        OneAuthPushFlowType.changeAuthType,
      );
      expect(
        resolveOneAuthPushFlowType({'__oneAuthFlowType': 'enrollment'}),
        OneAuthPushFlowType.enrollment,
      );
      expect(
        resolveOneAuthPushFlowType({'eventType': 'TRANSACTION_CHALLENGE'}),
        OneAuthPushFlowType.transaction,
      );
    });

    test('routes payloads with txnId / txn_id / transactionId to transaction flow', () {
      expect(
        resolveOneAuthPushFlowType({'txnId': 'txn_123'}),
        OneAuthPushFlowType.transaction,
      );
      expect(
        resolveOneAuthPushFlowType({'txn_id': 'txn_456'}),
        OneAuthPushFlowType.transaction,
      );
      expect(
        resolveOneAuthPushFlowType({'transactionId': 'txn_789'}),
        OneAuthPushFlowType.transaction,
      );
    });

    test('routes ambiguous payloads to the active interactive flow', () {
      final ambiguousPayload = {
        'messageId': 'msg_001',
        'authenticationType': 'PUSH',
      };

      expect(
        resolveOneAuthPushFlowType(
          ambiguousPayload,
          activeFlow: OneAuthPushFlowType.changeAuthType,
        ),
        OneAuthPushFlowType.changeAuthType,
      );

      expect(
        resolveOneAuthPushFlowType(
          ambiguousPayload,
          activeFlow: OneAuthPushFlowType.enrollment,
        ),
        OneAuthPushFlowType.enrollment,
      );
    });

    test('defaults to enrollment when no marker, txnId, or activeFlow exists', () {
      expect(
        resolveOneAuthPushFlowType({'messageId': 'msg_002'}),
        OneAuthPushFlowType.enrollment,
      );
    });
  });

  group('OneAuthPushManager stream isolation', () {
    test('emits events strictly to their target flow stream without cross-flow leakage', () async {
      final manager = OneAuthPushManager();
      final enrollmentEvents = <Map<String, dynamic>>[];
      final changeAuthEvents = <Map<String, dynamic>>[];
      final transactionEvents = <Map<String, dynamic>>[];
      final allEvents = <Map<String, dynamic>>[];

      final sub1 = manager.onEnrollmentChallengeReceived.listen(enrollmentEvents.add);
      final sub2 = manager.onChangeAuthTypeChallengeReceived.listen(changeAuthEvents.add);
      final sub3 = manager.onTransactionChallengeReceived.listen(transactionEvents.add);
      final sub4 = manager.onPushChallengeReceived.listen(allEvents.add);

      manager.notifyChallengeReceived(
        {'messageId': 'enroll_1'},
        flowType: OneAuthPushFlowType.enrollment,
      );
      manager.notifyChallengeReceived(
        {'sessionToken': 'change_sess_1'},
        flowType: OneAuthPushFlowType.changeAuthType,
      );
      manager.notifyChallengeReceived(
        {'txnId': 'txn_1', 'txnHash': 'hash_1'},
        flowType: OneAuthPushFlowType.transaction,
      );

      await Future<void>.delayed(Duration.zero);

      expect(enrollmentEvents, hasLength(1));
      expect(enrollmentEvents.single['messageId'], 'enroll_1');
      expect(manager.latestEnrollmentChallengeData?['messageId'], 'enroll_1');

      expect(changeAuthEvents, hasLength(1));
      expect(changeAuthEvents.single['sessionToken'], 'change_sess_1');
      expect(manager.latestChangeAuthTypeChallengeData?['sessionToken'], 'change_sess_1');

      expect(transactionEvents, hasLength(1));
      expect(transactionEvents.single['txnId'], 'txn_1');
      expect(manager.latestTransactionChallengeData?['txnId'], 'txn_1');

      expect(allEvents, hasLength(3));

      await sub1.cancel();
      await sub2.cancel();
      await sub3.cancel();
      await sub4.cancel();
      manager.dispose();
    });

    test('active flow context routes untagged payloads to changeAuthType instead of enrollment', () async {
      final manager = OneAuthPushManager();
      final enrollmentEvents = <Map<String, dynamic>>[];
      final changeAuthEvents = <Map<String, dynamic>>[];

      final sub1 = manager.onEnrollmentChallengeReceived.listen(enrollmentEvents.add);
      final sub2 = manager.onChangeAuthTypeChallengeReceived.listen(changeAuthEvents.add);

      manager.setActiveFlow(
        OneAuthPushFlowType.changeAuthType,
        sessionToken: 'sess_abc',
        customerUniqueKey: 'cust_1',
        preferredAuthenticationType: 'PUSH',
      );

      manager.notifyChallengeReceived({'numberMatchingCode': '042'});
      await Future<void>.delayed(Duration.zero);

      expect(enrollmentEvents, isEmpty);
      expect(changeAuthEvents, hasLength(1));
      expect(changeAuthEvents.single['numberMatchingCode'], '042');

      // Clearing with a non-matching expectedFlow does not clear active flow
      manager.clearActiveFlow(OneAuthPushFlowType.enrollment);
      expect(manager.activeFlow, OneAuthPushFlowType.changeAuthType);

      // Clearing with matching expectedFlow clears active flow
      manager.clearActiveFlow(OneAuthPushFlowType.changeAuthType);
      expect(manager.activeFlow, isNull);

      await sub1.cancel();
      await sub2.cancel();
      manager.dispose();
    });

    test('dispose safely prevents StateError on subsequent notify calls', () {
      final manager = OneAuthPushManager();
      manager.dispose();

      expect(
        () => manager.notifyChallengeReceived(
          {'txnId': 'txn_after_dispose'},
          flowType: OneAuthPushFlowType.transaction,
        ),
        returnsNormally,
      );
    });
  });
}
