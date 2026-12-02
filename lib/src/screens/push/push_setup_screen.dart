import 'dart:async';
import 'package:flutter/material.dart';
import '../../core/exceptions.dart';
import '../../core/theme.dart';
import '../../core/utils.dart';
import '../../models/user.dart';
import '../../one_auth_impl.dart';
import '../../widgets/app_bar.dart';
import '../../widgets/push_challenge_widgets.dart';
import '../../widgets/snack_bar.dart';

enum PushSetupType { approval, matching }

class OneAuthPushSetupScreen extends StatefulWidget {
  final OneAuthUser user;
  final String? sessionToken;
  final Function onComplete;
  final PushSetupType type;

  const OneAuthPushSetupScreen({
    super.key,
    required this.user,
    this.sessionToken,
    required this.onComplete,
    required this.type,
  });

  @override
  State<OneAuthPushSetupScreen> createState() => _OneAuthPushSetupScreenState();
}

class _OneAuthPushSetupScreenState extends State<OneAuthPushSetupScreen> {
  bool _isSubmitting = false;
  bool _isVerifying = false;
  bool _hasCompleted = false;
  bool _enrollmentVerified = false;
  String? _messageId;
  List<String> _numberChoices = ['108', '042', '085'];
  StreamSubscription<Map<String, dynamic>>? _pushSubscription;

  String get _authType =>
      widget.type == PushSetupType.matching ? 'NUMBER_MATCHING' : 'PUSH';

  void _notifyComplete(dynamic result) {
    if (_hasCompleted) return;
    _hasCompleted = true;
    _enrollmentVerified = result == true;
    _pushSubscription?.cancel();
    _pushSubscription = null;
    OneAuth().enrollmentFlow.deactivatePushFlow();
    if (!_enrollmentVerified) {
      unawaited(OneAuth().clearPendingEnrollment());
    }

    final callback = widget.onComplete;
    try {
      Function.apply(callback, [result]);
    } catch (_) {
      try {
        Function.apply(callback, []);
      } catch (_) {}
    }
  }

  void _updateNumberChoices(dynamic pushCode) {
    final codeStr = formatNumberMatchingCode(pushCode) ?? '108';
    _numberChoices = generateNumberMatchingChoices(codeStr);
  }

  @override
  void initState() {
    super.initState();

    // Activate Enrollment push flow before submitting CSR so incoming pushes route strictly here
    OneAuth().enrollmentFlow.clearLatestChallengeData();
    OneAuth().enrollmentFlow.activatePushFlow(
      sessionToken: widget.sessionToken,
      customerUniqueKey: widget.user.id,
      preferredAuthenticationType: _authType,
    );

    final latestData = OneAuth().enrollmentFlow.latestChallengeData;
    if (latestData != null) {
      _messageId =
          latestData['messageId'] ?? latestData['message_id'] ?? latestData['customerUniqueKey'];
      final pushCode = latestData['numberMatchingCode'] ?? latestData['number_matching_code'];
      if (pushCode != null) {
        _updateNumberChoices(pushCode);
      }
    }

    // Listen strictly to Enrollment push challenge events
    _pushSubscription = OneAuth().enrollmentFlow.onChallengeReceived.listen((data) {
      debugPrint('OneAuth PushSetupScreen [Enrollment]: Received Push Data: $data');
      if (!mounted) return;

      final serverMsg = data['message']?.toString();
      if (isPushPayloadDenied(data)) {
        final errorMessage = (serverMsg != null && serverMsg.isNotEmpty)
            ? serverMsg
            : 'Push request denied. Activation cancelled.';
        OneAuthSnackBar.show(context, message: errorMessage, isError: true);
        _notifyComplete(false);
        return;
      }

      // Only treat enrollment as complete when verified by /enrollment/verify
      if (data['__enrollmentVerified'] == true && isPushPayloadApproved(data)) {
        _notifyComplete(true);
        return;
      }

      setState(() {
        _messageId = data['messageId'] ?? data['message_id'] ?? data['customerUniqueKey'];
        final pushCode = data['numberMatchingCode'] ?? data['number_matching_code'];
        if (pushCode != null) {
          _updateNumberChoices(pushCode);
        }
      });
    });

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        OneAuth().ensureNotificationPermission(context);
      }
      _submitCsr();
    });
  }

  @override
  void dispose() {
    _pushSubscription?.cancel();
    OneAuth().enrollmentFlow.deactivatePushFlow();
    if (!_enrollmentVerified) {
      unawaited(OneAuth().clearPendingEnrollment());
    }
    super.dispose();
  }

  Future<void> _submitCsr() async {
    if (_isSubmitting) return;
    setState(() => _isSubmitting = true);

    try {
      await OneAuth().submitCsr(
        widget.user.copyWith(preferredAuthenticationType: _authType),
        sessionToken: widget.sessionToken,
      );
      debugPrint(
        'OneAuth: Push setup loaded. CSR submitted ($_authType). Ready for user notification interaction...',
      );
    } catch (e) {
      debugPrint('OneAuth: Push setup error: $e');
      if (mounted) {
        final errorMsg = e is OneAuthException ? e.message : e.toString();
        OneAuthSnackBar.show(context, message: errorMsg, isError: true);
        _notifyComplete(false);
      }
    } finally {
      if (mounted) {
        setState(() => _isSubmitting = false);
      }
    }
  }

  Future<void> _handleNumberSelected(String choice) async {
    if (_isVerifying) return;

    setState(() => _isVerifying = true);

    try {
      debugPrint('OneAuth: User tapped number ($choice). Sending to /enrollment/verify...');
      await OneAuth().verifyNumberMatching(
        selectedNumber: choice,
        messageId: _messageId,
        preferredAuthenticationType: _authType,
        userResponse: 'true',
        sessionToken: widget.sessionToken,
      );
      if (mounted) {
        _notifyComplete(true);
      }
    } catch (e) {
      debugPrint('OneAuth PushSetup: Error during verification: $e');
      if (mounted && !_hasCompleted) {
        final errorMsg = e is OneAuthException ? e.message : 'Verification failed: $e';
        OneAuthSnackBar.show(context, message: errorMsg, isError: true);
      }
      _notifyComplete(false);
    } finally {
      if (mounted) {
        setState(() => _isVerifying = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final bool isMatching = widget.type == PushSetupType.matching;
    final String title = isMatching ? 'Number Matching Setup' : 'Push Approval Setup';
    final String description = isMatching
        ? 'Tap the matching number below that corresponds to your notification banner to verify.'
        : 'You will receive a notification with "Approve" or "Deny" buttons on your device. Respond to the notification to authorize.';

    return Scaffold(
      backgroundColor: OneAuthTheme.getBackgroundColor(context),
      appBar: const OneAuthAppBar(),
      body: Column(
        children: [
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24.0),
              child: Column(
                children: [
                  Text(
                    title,
                    textAlign: TextAlign.center,
                    style: OneAuthTheme.headingStyle(context),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    description,
                    textAlign: TextAlign.center,
                    style: OneAuthTheme.subHeadingStyle(context),
                  ),
                  const SizedBox(height: 30),
                  if (isMatching) ...[
                    OneAuthNumberMatchingCard(
                      choices: _numberChoices,
                      isLoading: _isVerifying,
                      onNumberSelected: _handleNumberSelected,
                    ),
                    const SizedBox(height: 30),
                  ],
                  OneAuthAnimatedPushPhonePreview(
                    isMatching: isMatching,
                    bannerText: isMatching
                        ? 'Tap matching number in app'
                        : 'Approve push request?',
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
