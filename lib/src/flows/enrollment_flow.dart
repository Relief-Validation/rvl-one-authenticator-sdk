import 'package:flutter/material.dart';
import '../core/push_flow_type.dart';
import '../models/user.dart';
import '../one_auth_impl.dart';
import '../screens/enrollment/setup_screen.dart';
import '../screens/enrollment/status_screen.dart';
import '../screens/enrollment/verification_model_screen.dart';
import '../widgets/snack_bar.dart';

/// Orchestrates the standalone OneAuth Device Enrollment flow (`startEnrollmentFlow`).
///
/// Manages its own initialization, device binding validation, UI screens, and
/// enrollment-scoped push challenge stream without intersecting with
/// Change Auth Type or Transaction Verification flows.
class OneAuthEnrollmentFlow {
  final OneAuth _sdk;

  OneAuthEnrollmentFlow(this._sdk);

  /// Stream of push challenge payloads routed strictly to the Enrollment flow.
  Stream<Map<String, dynamic>> get onChallengeReceived =>
      _sdk.onEnrollmentChallengeReceived;

  /// Most recent push challenge payload received for the Enrollment flow.
  Map<String, dynamic>? get latestChallengeData =>
      _sdk.latestEnrollmentChallengeData;

  /// Marks the Enrollment push flow as active so incoming enrollment pushes route here.
  void activatePushFlow({
    String? sessionToken,
    String? customerUniqueKey,
    String? preferredAuthenticationType,
  }) {
    _sdk.setActivePushFlow(
      OneAuthPushFlowType.enrollment,
      sessionToken: sessionToken,
      customerUniqueKey: customerUniqueKey,
      preferredAuthenticationType: preferredAuthenticationType,
    );
  }

  /// Clears active Enrollment push flow registration.
  void deactivatePushFlow() {
    _sdk.clearActivePushFlow(OneAuthPushFlowType.enrollment);
  }

  /// Clears cached Enrollment challenge payload data.
  void clearLatestChallengeData() {
    _sdk.clearLatestChallengeData(OneAuthPushFlowType.enrollment);
  }

  /// Launches the multi-step Enrollment UI flow for [user].
  Future<void> start(
    BuildContext context, {
    required OneAuthUser user,
    String? token,
    VoidCallback? onSuccess,
  }) async {
    await _sdk.ensureInitializedForFlow(token: token);
    if (!context.mounted) return;
    final navigator = Navigator.of(context);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (context.mounted) {
        _sdk.ensureNotificationPermission(context);
      }
    });

    // Check if device is already enrolled and active
    bool isAlreadyValid = false;
    try {
      final status = await _sdk.checkEnrollmentStatus(user.id);
      if (status['valid'] == true) {
        isAlreadyValid = true;
      } else if (status['reason'] == 'USER_MISMATCH') {
        if (context.mounted) {
          OneAuthSnackBar.show(
            context,
            message: 'This device is already bound to a different account.',
            isError: true,
          );
        }
        return;
      }
    } catch (e) {
      debugPrint('OneAuth [EnrollmentFlow]: Error checking enrollment status before flow: $e');
    }

    if (!context.mounted) return;

    if (isAlreadyValid) {
      await navigator.push(
        MaterialPageRoute(
          builder: (_) => OneAuthStatusScreen(
            user: user,
            currentStep: 3,
            onComplete: () {},
          ),
        ),
      );
      return;
    }

    await navigator.push(
      MaterialPageRoute(
        builder: (_) => OneAuthSetupScreen(
          user: user,
          onConfirm: () {
            navigator.push(
              MaterialPageRoute(
                builder: (_) => OneAuthStatusScreen(
                  user: user,
                  currentStep: 1,
                  onComplete: () {
                    navigator.pushReplacement(
                      MaterialPageRoute(
                        builder: (_) => OneAuthVerificationModelScreen(
                          user: user,
                          onContinue: () async {
                            final isEnrolled = await _sdk.hasPersistedEnrollment();
                            if (!isEnrolled) {
                              if (context.mounted) {
                                OneAuthSnackBar.show(
                                  context,
                                  message: 'Enrollment was not completed. Please try again.',
                                  isError: true,
                                );
                              }
                              return;
                            }
                            navigator.popUntil((route) => route.isFirst);
                            if (onSuccess != null) {
                              onSuccess();
                            } else if (context.mounted) {
                              OneAuthSnackBar.show(
                                context,
                                message: 'OneAuth Activated Successfully!',
                              );
                            }
                          },
                        ),
                      ),
                    );
                  },
                ),
              ),
            );
          },
          onCancel: () => navigator.pop(),
        ),
      ),
    );
  }
}
