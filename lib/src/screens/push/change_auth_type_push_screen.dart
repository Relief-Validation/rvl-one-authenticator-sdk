import 'dart:async';
import 'package:flutter/material.dart';
import '../../core/theme.dart';
import '../../core/utils.dart';
import '../../models/user.dart';
import '../../one_auth_impl.dart';
import '../../widgets/app_bar.dart';
import '../../widgets/snack_bar.dart';
import 'push_setup_screen.dart';

/// Dedicated Push Approval / Number Matching screen for the Change Auth Type flow
/// (`startChangeAuthTypeFlow`).
///
/// Unlike [OneAuthPushSetupScreen] (which belongs to Enrollment and invokes `/enrollment/csr`
/// and `/enrollment/verify`), this screen listens strictly to the Change Auth Type push
/// challenge stream and returns the user's approval or selected matching number to
/// [OneAuthChangeAuthTypeScreen] so it can confirm via `/customer/auth-type/change_confirm`.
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
    extends State<OneAuthChangeAuthTypePushScreen>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;
  late Animation<Offset> _slideAnimation;

  bool _isSubmitting = false;
  bool _hasCompleted = false;
  String? _currentNumberMatchingCode;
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
    _currentNumberMatchingCode = codeStr;
    final codeInt = int.tryParse(codeStr) ?? 108;
    final targetLen = codeStr.isNotEmpty ? codeStr.length : 3;
    final choice2 = ((codeInt + 17) % 150 + 10).toString().padLeft(targetLen, '0');
    final choice3 = ((codeInt + 43) % 150 + 10).toString().padLeft(targetLen, '0');
    _numberChoices = [codeStr, choice2, choice3]..shuffle();
  }

  @override
  void initState() {
    super.initState();

    OneAuth().changeAuthTypeFlow.activatePushFlow(
      sessionToken: widget.sessionToken,
      customerUniqueKey: widget.user.id,
      preferredAuthenticationType: widget.preferredAuthenticationType,
    );

    _controller = AnimationController(
      duration: const Duration(seconds: 3),
      vsync: this,
    )..repeat();

    _slideAnimation = Tween<Offset>(
      begin: const Offset(0, -1),
      end: const Offset(0, 0.2),
    ).animate(CurvedAnimation(
      parent: _controller,
      curve: Curves.elasticOut,
    ));

    // 1. Seed number-matching code if provided directly from choose_type response
    if (widget.initialNumberMatchingCode != null &&
        widget.initialNumberMatchingCode!.isNotEmpty) {
      _updateNumberChoices(widget.initialNumberMatchingCode);
    } else {
      // 2. Or check if a Change Auth Type push arrived right before this screen mounted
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

      final status = data['status']?.toString().toUpperCase();
      final userResp = data['userResponse']?.toString().toLowerCase();
      final serverMsg = data['message']?.toString();

      final isDenied = status == 'DECLINED' ||
          status == 'DENIED' ||
          status == 'REJECTED' ||
          status == 'FAILED' ||
          userResp == 'false' ||
          userResp == 'no';

      if (isDenied) {
        final errorMessage = (serverMsg != null && serverMsg.isNotEmpty)
            ? serverMsg
            : 'Push request denied. Authentication type change cancelled.';
        OneAuthSnackBar.show(context, message: errorMessage, isError: true);
        _notifyComplete(false);
        return;
      }

      final isApproved = (status == 'USER_APPROVED' ||
              status == 'VERIFIED' ||
              status == 'SUCCESS' ||
              status == 'APPROVED') &&
          userResp != 'false' &&
          userResp != 'no';

      if (isApproved) {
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
    _controller.dispose();
    super.dispose();
  }

  void _handleNumberSelected(String selectedNumber) {
    if (_isSubmitting) return;

    if (_currentNumberMatchingCode != null &&
        _currentNumberMatchingCode!.isNotEmpty &&
        selectedNumber != _currentNumberMatchingCode) {
      OneAuthSnackBar.show(
        context,
        message: 'Incorrect number selected.',
        isError: true,
      );
      _notifyComplete(false);
      return;
    }

    setState(() => _isSubmitting = true);
    _notifyComplete(selectedNumber);
  }

  Widget _buildNumberBox(String number) {
    return GestureDetector(
      onTap: _isSubmitting ? null : () => _handleNumberSelected(number),
      child: Container(
        width: 72,
        height: 48,
        decoration: BoxDecoration(
          color: const Color(0xFFE8EEF5),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: const Color(0xFF1E293B),
            width: 1.5,
          ),
        ),
        child: Center(
          child: Text(
            number,
            style: const TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.bold,
              color: Color(0xFF0F172A),
            ),
          ),
        ),
      ),
    );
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
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 24,
                        vertical: 20,
                      ),
                      decoration: BoxDecoration(
                        color: OneAuthColors.primaryBlue.withValues(alpha: 0.08),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: OneAuthColors.primaryBlue,
                          width: 1.5,
                        ),
                      ),
                      child: Column(
                        children: [
                          const Text(
                            'MATCHING NUMBERS',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                              color: OneAuthColors.primaryBlue,
                              letterSpacing: 1.2,
                            ),
                          ),
                          const SizedBox(height: 16),
                          _isSubmitting
                              ? const SizedBox(
                                  height: 48,
                                  child: Center(
                                    child: CircularProgressIndicator(strokeWidth: 2),
                                  ),
                                )
                              : Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                                  children: _numberChoices.map(_buildNumberBox).toList(),
                                ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 30),
                  ],
                  Center(
                    child: Container(
                      width: 240,
                      height: 300,
                      decoration: BoxDecoration(
                        color: OneAuthTheme.isDarkMode(context)
                            ? Colors.grey[900]
                            : Colors.grey[200],
                        borderRadius: BorderRadius.circular(30),
                        border: Border.all(
                          color: OneAuthTheme.isDarkMode(context)
                              ? Colors.grey[800]!
                              : Colors.grey[400]!,
                          width: 4,
                        ),
                      ),
                      child: Stack(
                        clipBehavior: Clip.none,
                        children: [
                          const Positioned(
                            top: 40,
                            left: 0,
                            right: 0,
                            child: Column(
                              children: [
                                Text(
                                  'Push Notification',
                                  style: TextStyle(
                                    fontSize: 14,
                                    color: Colors.grey,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          SlideTransition(
                            position: _slideAnimation,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 12),
                              child: Container(
                                padding: const EdgeInsets.all(12),
                                decoration: BoxDecoration(
                                  color: Colors.white,
                                  borderRadius: BorderRadius.circular(12),
                                  boxShadow: [
                                    BoxShadow(
                                      color: Colors.black.withValues(alpha: 0.1),
                                      blurRadius: 10,
                                      offset: const Offset(0, 4),
                                    ),
                                  ],
                                ),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Row(
                                      children: [
                                        Container(
                                          width: 20,
                                          height: 20,
                                          decoration: const BoxDecoration(
                                            color: OneAuthColors.primaryBlue,
                                            shape: BoxShape.circle,
                                          ),
                                          child: const Center(
                                            child: Icon(
                                              Icons.security,
                                              color: Colors.white,
                                              size: 12,
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        const Text(
                                          'OneAuth',
                                          style: TextStyle(
                                            fontWeight: FontWeight.bold,
                                            fontSize: 11,
                                          ),
                                        ),
                                        const Spacer(),
                                        const Text(
                                          'now',
                                          style: TextStyle(
                                            fontSize: 9,
                                            color: Colors.grey,
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 6),
                                    Text(
                                      isMatching
                                          ? 'Tap matching number in app'
                                          : 'Approve auth type change?',
                                      style: const TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w500,
                                      ),
                                    ),
                                    if (!isMatching) ...[
                                      const SizedBox(height: 10),
                                      Row(
                                        mainAxisAlignment: MainAxisAlignment.end,
                                        children: [
                                          GestureDetector(
                                            onTap: () {
                                              OneAuthSnackBar.show(
                                                context,
                                                message:
                                                    'Please respond using the notification banner at the top of your screen.',
                                              );
                                            },
                                            child: Container(
                                              padding: const EdgeInsets.symmetric(
                                                horizontal: 10,
                                                vertical: 4,
                                              ),
                                              decoration: BoxDecoration(
                                                color: Colors.grey[200],
                                                borderRadius: BorderRadius.circular(6),
                                              ),
                                              child: const Text(
                                                'NO',
                                                style: TextStyle(
                                                  fontSize: 10,
                                                  fontWeight: FontWeight.bold,
                                                  color: Colors.redAccent,
                                                ),
                                              ),
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          GestureDetector(
                                            onTap: () {
                                              OneAuthSnackBar.show(
                                                context,
                                                message:
                                                    'Please respond using the notification banner at the top of your screen.',
                                              );
                                            },
                                            child: Container(
                                              padding: const EdgeInsets.symmetric(
                                                horizontal: 10,
                                                vertical: 4,
                                              ),
                                              decoration: BoxDecoration(
                                                color: OneAuthColors.primaryBlue,
                                                borderRadius: BorderRadius.circular(6),
                                              ),
                                              child: const Text(
                                                'YES',
                                                style: TextStyle(
                                                  fontSize: 10,
                                                  fontWeight: FontWeight.bold,
                                                  color: Colors.white,
                                                ),
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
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
