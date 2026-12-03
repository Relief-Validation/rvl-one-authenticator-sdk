import 'dart:async';
import 'package:flutter/material.dart';
import '../../core/theme.dart';
import '../../core/utils.dart';
import '../../models/user.dart';
import '../../one_auth_impl.dart';
import '../../widgets/app_bar.dart';
import '../../widgets/push_challenge_widgets.dart';
import '../../widgets/responsive_layout.dart';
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
  String? _expectedNumberMatchingCode;
  List<String> _numberChoices = [];
  StreamSubscription<Map<String, dynamic>>? _pushSubscription;

  void _notifyComplete(dynamic result) {
    if (_hasCompleted) return;
    _hasCompleted = true;
    _pushSubscription?.cancel();
    _pushSubscription = null;
    OneAuth().changeAuthTypeFlow.deactivatePushFlow();
    widget.onComplete(result);
  }

  dynamic _extractPushCode(Map<String, dynamic> data) {
    final nested = data['data'] is Map ? data['data'] as Map : null;
    return data['numberMatchingCode'] ??
        data['number_matching_code'] ??
        nested?['numberMatchingCode'] ??
        nested?['number_matching_code'];
  }

  void _updateNumberChoices(dynamic pushCode) {
    final codeStr = formatNumberMatchingCode(pushCode);
    if (codeStr == null || codeStr.isEmpty) return;
    _expectedNumberMatchingCode = codeStr;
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
        final pushCode = _extractPushCode(latestData);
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

      if (widget.type == PushSetupType.approval &&
          isPushPayloadApproved(data, includeUserApproved: true)) {
        _notifyComplete('true');
        return;
      }

      final pushCode = _extractPushCode(data);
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
    if (_isSubmitting || _hasCompleted) return;

    final normalizedSelected =
        formatNumberMatchingCode(selectedNumber) ?? selectedNumber.trim();
    if (_expectedNumberMatchingCode == null ||
        normalizedSelected != _expectedNumberMatchingCode) {
      debugPrint(
        'OneAuth ChangeAuthTypePushScreen: Selected number ($normalizedSelected) '
        'does not match expected ($_expectedNumberMatchingCode). Rejecting change.',
      );
      if (mounted) {
        OneAuthSnackBar.show(
          context,
          message: widget.isVerification
              ? 'Incorrect number selected. Verification failed.'
              : 'Incorrect number selected. Authentication type change cancelled.',
          isError: true,
        );
      }
      _notifyComplete(false);
      return;
    }

    setState(() => _isSubmitting = true);
    _notifyComplete(normalizedSelected);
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
      body: OneAuthResponsiveBody(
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
            if (isMatching && _expectedNumberMatchingCode != null) ...[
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
    );
  }
}
