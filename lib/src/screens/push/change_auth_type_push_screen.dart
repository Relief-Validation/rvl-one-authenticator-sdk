import 'dart:async';
import 'package:flutter/material.dart';
import '../../core/theme.dart';
import '../../core/utils.dart';
import '../../models/user.dart';
import '../../one_auth_impl.dart';
import '../../widgets/app_bar.dart';
import '../../widgets/push_challenge_widgets.dart';
import '../../widgets/snack_bar.dart';
import 'push_setup_screen.dart';

/// Dedicated Push Approval / Number Matching screen for the Change Auth Type flow
/// (`startChangeAuthTypeFlow`).
///
/// Unlike [OneAuthPushSetupScreen] (which belongs to Enrollment and invokes `/enrollment/csr`
/// and `/enrollment/verify`), this screen listens strictly to the Change Auth Type push
/// challenge stream and returns the user's approval or selected matching number to
/// [OneAuthChangeAuthTypeScreen] so it can verify/confirm via `/customer/auth-type/*`.
class OneAuthChangeAuthTypePushScreen extends StatefulWidget {
  final OneAuthUser user;
  final String? sessionToken;
  final String preferredAuthenticationType;
  final PushSetupType type;
  final String? initialNumberMatchingCode;
  final bool isVerification;
  final Function(dynamic result) onComplete;

  const OneAuthChangeAuthTypePushScreen({
    super.key,
    required this.user,
    this.sessionToken,
    required this.preferredAuthenticationType,
    required this.type,
    this.initialNumberMatchingCode,
    this.isVerification = false,
    required this.onComplete,
  });

  @override
  State<OneAuthChangeAuthTypePushScreen> createState() =>
      _OneAuthChangeAuthTypePushScreenState();
}

class _OneAuthChangeAuthTypePushScreenState
    extends State<OneAuthChangeAuthTypePushScreen> {
  bool _isSubmitting = false;
  bool _hasCompleted = false;
  List<String> _numberChoices = ['108', '042', '085'];
  StreamSubscription<Map<String, dynamic>>? _pushSubscription;

  void _notifyComplete(dynamic result) {
    if (_hasCompleted) return;
    _hasCompleted = true;
    _pushSubscription?.cancel();
    _pushSubscription = null;
    OneAuth().changeAuthTypeFlow.deactivatePushFlow();
    widget.onComplete(result);
  }

  void _updateNumberChoices(dynamic pushCode) {
    final codeStr = formatNumberMatchingCode(pushCode) ?? '108';
    _numberChoices = generateNumberMatchingChoices(codeStr);
  }

  @override
  void initState() {
    super.initState();

    OneAuth().changeAuthTypeFlow.activatePushFlow(
      sessionToken: widget.sessionToken,
      customerUniqueKey: widget.user.id,
      preferredAuthenticationType: widget.preferredAuthenticationType,
    );

    if (widget.initialNumberMatchingCode != null &&
        widget.initialNumberMatchingCode!.isNotEmpty) {
      _updateNumberChoices(widget.initialNumberMatchingCode);
    } else {
      final latestData = OneAuth().changeAuthTypeFlow.latestChallengeData;
      if (latestData != null) {
        final pushCode =
            latestData['numberMatchingCode'] ?? latestData['number_matching_code'];
        if (pushCode != null) {
          _updateNumberChoices(pushCode);
        }
      }
    }

    // Listen strictly to Change Auth Type push challenge events
    _pushSubscription = OneAuth().changeAuthTypeFlow.onChallengeReceived.listen((data) {
      debugPrint('OneAuth ChangeAuthTypePushScreen: Received Push Data: $data');
      if (!mounted) return;

      final serverMsg = data['message']?.toString();
      if (isPushPayloadDenied(data)) {
        final errorMessage = (serverMsg != null && serverMsg.isNotEmpty)
            ? serverMsg
            : 'Push request denied. Authentication type change cancelled.';
        OneAuthSnackBar.show(context, message: errorMessage, isError: true);
        _notifyComplete(false);
        return;
      }

      if (isPushPayloadApproved(data, includeUserApproved: true)) {
        _notifyComplete('true');
        return;
      }

      final pushCode = data['numberMatchingCode'] ?? data['number_matching_code'];
      if (pushCode != null) {
        setState(() {
          _updateNumberChoices(pushCode);
        });
      }
    });

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        OneAuth().ensureNotificationPermission(context);
      }
    });
  }

  @override
  void dispose() {
    _pushSubscription?.cancel();
    OneAuth().changeAuthTypeFlow.deactivatePushFlow();
    super.dispose();
  }

  void _handleNumberSelected(String selectedNumber) {
    if (_isSubmitting) return;
    setState(() => _isSubmitting = true);
    _notifyComplete(selectedNumber);
  }

  @override
  Widget build(BuildContext context) {
    final bool isMatching = widget.type == PushSetupType.matching;
    final String title = widget.isVerification
        ? (isMatching ? 'Verify Number Matching' : 'Verify Push Approval')
        : (isMatching ? 'Confirm Number Matching' : 'Confirm Push Approval');
    final String description = widget.isVerification
        ? (isMatching
            ? 'Tap the matching number below that corresponds to your notification banner to verify your current authentication method.'
            : 'Respond to the notification banner with "YES" or "NO" to verify your current authentication method.')
        : (isMatching
            ? 'Tap the matching number below that corresponds to your notification banner to switch your authentication type.'
            : 'Respond to the notification banner with "YES" or "NO" to confirm switching your authentication type.');

    return Scaffold(
      backgroundColor: OneAuthTheme.getBackgroundColor(context),
      appBar: const OneAuthAppBar(title: 'Change Auth Type'),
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
                      isLoading: _isSubmitting,
                      onNumberSelected: _handleNumberSelected,
                    ),
                    const SizedBox(height: 30),
                  ],
                  OneAuthAnimatedPushPhonePreview(
                    isMatching: isMatching,
                    bannerText: isMatching
                        ? 'Tap matching number in app'
                        : 'Approve auth type change?',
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
