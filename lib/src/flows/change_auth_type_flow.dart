import 'package:flutter/material.dart';
import '../core/push_flow_type.dart';
import '../models/user.dart';
import '../one_auth_impl.dart';
import '../screens/enrollment/change_auth_type_screen.dart';
import '../widgets/snack_bar.dart';

/// Orchestrates the standalone OneAuth Change Authentication Type flow (`startChangeAuthTypeFlow`).
///
/// Manages active enrollment validation, Change Auth Type UI navigation, and
/// change-auth-type-scoped push challenge routing independently of Enrollment
/// and Transaction Verification flows.
class OneAuthChangeAuthTypeFlow {
  final OneAuth _sdk;

  OneAuthChangeAuthTypeFlow(this._sdk);

  /// Stream of push challenge payloads routed strictly to the Change Auth Type flow.
  Stream<Map<String, dynamic>> get onChallengeReceived =>
      _sdk.onChangeAuthTypeChallengeReceived;

  /// Most recent push challenge payload received for the Change Auth Type flow.
  Map<String, dynamic>? get latestChallengeData =>
      _sdk.latestChangeAuthTypeChallengeData;

  /// Marks the Change Auth Type push flow as active so incoming push challenges route here.
  void activatePushFlow({
    String? sessionToken,
    String? customerUniqueKey,
    String? preferredAuthenticationType,
  }) {
    _sdk.setActivePushFlow(
      OneAuthPushFlowType.changeAuthType,
      sessionToken: sessionToken,
      customerUniqueKey: customerUniqueKey,
      preferredAuthenticationType: preferredAuthenticationType,
    );
  }

  /// Clears active Change Auth Type push flow registration.
  void deactivatePushFlow() {
    _sdk.clearActivePushFlow(OneAuthPushFlowType.changeAuthType);
  }

  /// Clears cached Change Auth Type challenge payload data.
  void clearLatestChallengeData() {
    _sdk.clearLatestChallengeData(OneAuthPushFlowType.changeAuthType);
  }

  /// Launches the Change Authentication Type UI flow for [user].
  Future<void> start(
    BuildContext context, {
    required OneAuthUser user,
    String? token,
    VoidCallback? onSuccess,
  }) async {
    await _sdk.ensureInitializedForFlow(token: token);
    if (!context.mounted) return;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (context.mounted) {
        _sdk.ensureNotificationPermission(context);
      }
    });

    try {
      final status = await _sdk.checkEnrollmentStatus(user.id);
      if (status['reason'] == 'USER_MISMATCH') {
        if (context.mounted) {
          OneAuthSnackBar.show(
            context,
            message: 'This device is already bound to a different account.',
            isError: true,
          );
        }
        return;
      }
      if (status['valid'] != true) {
        if (context.mounted) {
          OneAuthSnackBar.show(
            context,
            message: 'OneAuth is not Active',
            isError: true,
          );
        }
        return;
      }
    } catch (_) {
      if (context.mounted) {
        OneAuthSnackBar.show(
          context,
          message: 'OneAuth is not Active',
          isError: true,
        );
      }
      return;
    }

    if (!context.mounted) return;
    final navigator = Navigator.of(context);

    await navigator.push(
      MaterialPageRoute(
        builder: (_) => OneAuthChangeAuthTypeScreen(
          user: user,
          onComplete: ([dynamic msg]) {
            navigator.popUntil((route) => route.isFirst);
            Future.microtask(() {
              final String successMsg = (msg != null && msg.toString().isNotEmpty)
                  ? msg.toString()
                  : 'Authentication type updated successfully!';
              if (onSuccess != null) {
                onSuccess();
              } else if (context.mounted) {
                OneAuthSnackBar.show(
                  context,
                  message: successMsg,
                );
              }
            });
          },
        ),
      ),
    );
  }
}
