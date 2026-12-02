import 'package:flutter/material.dart';
import '../core/push_flow_type.dart';
import '../core/utils.dart';
import '../one_auth_impl.dart';
import '../screens/biometric/biometric_verification_screen.dart';
import '../screens/pin/pin_verification_screen.dart';
import '../screens/push/push_verification_screen.dart';
import '../widgets/snack_bar.dart';

/// Orchestrates the standalone OneAuth Transaction Verification flow (`verifyTransaction`).
///
/// Handles PIN, TOTP, Biometric, Push Approval, and Number Matching transaction signing
/// with its own isolated push challenge stream and auto-navigation logic.
class OneAuthTransactionVerificationFlow {
  final OneAuth _sdk;

  OneAuthTransactionVerificationFlow(this._sdk);

  /// Stream of push challenge payloads routed strictly to Transaction Verification.
  Stream<Map<String, dynamic>> get onChallengeReceived =>
      _sdk.onTransactionChallengeReceived;

  /// Most recent push challenge payload received for Transaction Verification.
  Map<String, dynamic>? get latestChallengeData =>
      _sdk.latestTransactionChallengeData;

  /// Marks the Transaction Verification push flow as active for [txnId].
  void activatePushFlow({String? txnId}) {
    _sdk.setActivePushFlow(
      OneAuthPushFlowType.transaction,
      txnId: txnId,
    );
  }

  /// Clears active Transaction Verification push flow registration.
  void deactivatePushFlow() {
    _sdk.clearActivePushFlow(OneAuthPushFlowType.transaction);
  }

  /// Clears cached Transaction Verification challenge payload data.
  void clearLatestChallengeData() {
    _sdk.clearLatestChallengeData(OneAuthPushFlowType.transaction);
  }

  /// Launches the appropriate verification screen for a transaction challenge.
  Future<bool?> start(
    BuildContext context, {
    required String txnId,
    required String txnHash,
    required String authType,
    String? token,
    Map<String, dynamic>? transactionRequest,
  }) async {
    if (transactionRequest != null) {
      _sdk.setLastTransactionRequest(transactionRequest);
    }
    await _sdk.ensureInitializedForFlow(token: token);
    if (!context.mounted) return false;
    final navigator = Navigator.of(context);

    final customerKey = transactionRequest?['customerUniqueKey']?.toString();
    try {
      final status = await _sdk.checkEnrollmentStatus(
        (customerKey != null && customerKey.isNotEmpty) ? customerKey : null,
      );
      if (status['reason'] == 'USER_MISMATCH') {
        if (context.mounted) {
          OneAuthSnackBar.show(
            context,
            message: 'This device is already bound to a different account.',
            isError: true,
          );
        }
        return false;
      }
      if (status['valid'] != true) {
        if (context.mounted) {
          OneAuthSnackBar.show(
            context,
            message: 'OneAuth is not Active. Please complete enrollment first.',
            isError: true,
          );
        }
        return false;
      }
    } catch (_) {
      if (context.mounted) {
        OneAuthSnackBar.show(
          context,
          message: 'OneAuth is not Active. Please complete enrollment first.',
          isError: true,
        );
      }
      return false;
    }

    if (authType == 'PIN' || authType == 'TOTP') {
      return navigator.push<bool>(
        MaterialPageRoute(
          builder: (_) => OneAuthPinVerificationScreen(
            txnId: txnId,
            txnHash: txnHash,
            pinLength: authType == 'TOTP' ? 6 : 4,
            transactionRequest: transactionRequest,
            onComplete: () => navigator.pop(true),
          ),
        ),
      );
    } else if (authType == 'NUMBER_MATCHING' || authType == 'PUSH') {
      if (!context.mounted) return false;
      await _sdk.ensureNotificationPermission(context);
      if (!context.mounted) return false;
      activatePushFlow(txnId: txnId);
      try {
        return await navigator.push<bool>(
          MaterialPageRoute(
            builder: (_) => OneAuthPushVerificationScreen(
              txnId: txnId,
              txnHash: txnHash,
              authType: authType,
              transactionRequest: transactionRequest,
              onComplete: (bool success) => navigator.pop(success),
            ),
          ),
        );
      } finally {
        deactivatePushFlow();
      }
    } else if (authType == 'BIOMETRIC') {
      return navigator.push<bool>(
        MaterialPageRoute(
          builder: (_) => OneAuthBiometricVerificationScreen(
            txnId: txnId,
            txnHash: txnHash,
            transactionRequest: transactionRequest,
            onComplete: (bool success) => navigator.pop(success),
          ),
        ),
      );
    }

    return false;
  }

  /// Auto-navigates to [OneAuthPushVerificationScreen] when a transaction push challenge arrives
  /// and a global [navigatorKey] is configured on [OneAuth].
  void handleAutoNavigationForChallenge(
    Map<String, dynamic> data,
    GlobalKey<NavigatorState>? navigatorKey,
  ) {
    if (navigatorKey?.currentState == null) return;

    // Do not open a duplicate verification screen if a transaction verification screen is already active
    if (_sdk.activePushFlow == OneAuthPushFlowType.transaction) return;

    // Ignore completion status events (VERIFIED / DECLINED / FAILED)
    final status = data['status']?.toString().toUpperCase();
    if (status == 'VERIFIED' ||
        status == 'SUCCESS' ||
        status == 'APPROVED' ||
        status == 'DECLINED' ||
        status == 'DENIED' ||
        status == 'REJECTED' ||
        status == 'FAILED') {
      return;
    }

    final txnId = (data['txnId'] ?? data['txn_id'] ?? data['transactionId'])?.toString();
    final txnHash = (data['txnHash'] ?? data['txn_hash'])?.toString();
    final authType = (data['authType'] ?? data['authenticationType'] ?? 'PUSH').toString();

    if (txnId == null || txnId.isEmpty || txnHash == null || txnHash.isEmpty) return;

    _sdk.hasPersistedEnrollment().then((isEnrolled) {
      if (!isEnrolled) {
        debugPrint(
          'OneAuth [TransactionFlow]: Ignoring auto-navigation push challenge — device is not enrolled locally.',
        );
        return;
      }
      if (navigatorKey?.currentState == null) return;
      if (_sdk.activePushFlow == OneAuthPushFlowType.transaction) return;

      debugPrint('OneAuth [TransactionFlow]: Auto-navigating to push challenge verification screen...');

      if (authType == 'PUSH' || authType == 'NUMBER_MATCHING') {
        navigatorKey!.currentState!.push(
          MaterialPageRoute(
            builder: (_) => OneAuthPushVerificationScreen(
              txnId: txnId,
              txnHash: txnHash,
              authType: authType,
              numberMatchingCode:
                  data['numberMatchingCode']?.toString() ?? data['number_matching_code']?.toString(),
              onComplete: (bool success) {
                navigatorKey.currentState?.pop();
              },
            ),
          ),
        );
      } else if (authType == 'BIOMETRIC') {
        navigatorKey!.currentState!.push(
          MaterialPageRoute(
            builder: (_) => OneAuthBiometricVerificationScreen(
              txnId: txnId,
              txnHash: txnHash,
              onComplete: () {
                navigatorKey.currentState?.pop();
              },
            ),
          ),
        );
      } else {
        navigatorKey!.currentState!.push(
          MaterialPageRoute(
            builder: (_) => OneAuthPinVerificationScreen(
              txnId: txnId,
              txnHash: txnHash,
              numberMatchingCode:
                  formatNumberMatchingCode(data['numberMatchingCode'] ?? data['number_matching_code']),
              pinLength: authType == 'TOTP' ? 6 : 4,
              onComplete: () {
                navigatorKey.currentState?.pop();
              },
            ),
          ),
        );
      }
    });
  }
}
