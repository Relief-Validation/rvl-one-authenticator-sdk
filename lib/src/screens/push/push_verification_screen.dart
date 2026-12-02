import 'dart:async';
import 'package:flutter/material.dart';
import '../../core/theme.dart';
import '../../core/utils.dart';
import '../../widgets/app_bar.dart';
import '../../widgets/snack_bar.dart';
import '../../one_auth_impl.dart';

/// Screen displayed when performing a transaction challenge requiring Push Approval or Number Matching verification.
class OneAuthPushVerificationScreen extends StatefulWidget {
  final String txnId;
  final String txnHash;
  final String? numberMatchingCode;
  final String? authType;
  final Function onComplete;
  final Map<String, dynamic>? transactionRequest;

  const OneAuthPushVerificationScreen({
    super.key,
    required this.txnId,
    required this.txnHash,
    this.numberMatchingCode,
    this.authType,
    required this.onComplete,
    this.transactionRequest,
  });

  @override
  State<OneAuthPushVerificationScreen> createState() => _OneAuthPushVerificationScreenState();
}

class _OneAuthPushVerificationScreenState extends State<OneAuthPushVerificationScreen>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;
  late Animation<Offset> _slideAnimation;
  bool _isVerifying = false;
  bool _hasCompleted = false;
  String? _currentNumberMatchingCode;
  List<String> _numberChoices = [];
  StreamSubscription? _pushSubscription;

  void _notifyComplete(bool success) {
    if (_hasCompleted) return;
    _hasCompleted = true;
    _pushSubscription?.cancel();
    _pushSubscription = null;
    OneAuth().transactionVerificationFlow.deactivatePushFlow();

    try {
      final callback = widget.onComplete;
      if (callback is void Function(bool)) {
        callback(success);
      } else if (callback is void Function()) {
        callback();
      } else {
        Function.apply(callback, [success]);
      }
    } catch (e) {
      debugPrint('OneAuth PushVerification: Error executing onComplete callback: $e');
    }
  }

  @override
  void initState() {
    super.initState();

    OneAuth().transactionVerificationFlow.activatePushFlow(txnId: widget.txnId);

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

    try {
      _currentNumberMatchingCode = formatNumberMatchingCode(widget.numberMatchingCode);
      if (_currentNumberMatchingCode != null && _currentNumberMatchingCode!.isNotEmpty) {
        _updateNumberChoices(_currentNumberMatchingCode!);
      } else {
        final latestData = OneAuth().transactionVerificationFlow.latestChallengeData;
        if (latestData != null) {
          final pushTxnId = latestData['txnId'] ?? latestData['txn_id'] ?? latestData['transactionId'];
          if (pushTxnId == widget.txnId || widget.txnId.isEmpty) {
            final pushCode = latestData['numberMatchingCode'] ?? latestData['number_matching_code'];
            if (pushCode != null) {
              _currentNumberMatchingCode = formatNumberMatchingCode(pushCode);
              if (_currentNumberMatchingCode != null) {
                _updateNumberChoices(_currentNumberMatchingCode!);
              }
            }
          }
        }
      }
    } catch (e) {
      debugPrint('OneAuth PushVerification: Error initializing number matching choices: $e');
    }

    // Listen strictly to Transaction Verification push challenge stream
    _pushSubscription = OneAuth().transactionVerificationFlow.onChallengeReceived.listen((data) {
      debugPrint('OneAuth PushVerificationScreen [Transaction]: Received FCM Challenge Data: $data');
      if (mounted) {
        try {
          final pushTxnId = (data['txnId'] ?? data['txn_id'] ?? data['transactionId'])?.toString();
          if (pushTxnId != null &&
              pushTxnId.isNotEmpty &&
              widget.txnId.isNotEmpty &&
              pushTxnId != widget.txnId) {
            return;
          }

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
                : 'Push verification denied.';
            OneAuthSnackBar.show(context, message: errorMessage, isError: true);
            _notifyComplete(false);
            return;
          }

          final isApproved = (status == 'VERIFIED' || status == 'SUCCESS' || status == 'APPROVED') &&
              userResp != 'false' &&
              userResp != 'no';

          if (isApproved) {
            OneAuthSnackBar.show(context, message: 'Push verification approved successfully!');
            _notifyComplete(true);
            return;
          }

          if (pushTxnId == widget.txnId || widget.txnId.isEmpty) {
            final pushCode = data['numberMatchingCode'] ?? data['number_matching_code'];
            final authType = data['authenticationType'] ?? data['authType'];

            if (pushCode != null || authType == 'NUMBER_MATCHING') {
              final codeStr = formatNumberMatchingCode(pushCode) ?? '042';
              setState(() {
                _currentNumberMatchingCode = codeStr;
                _updateNumberChoices(codeStr);
              });
            }
          }
        } catch (e) {
          debugPrint('OneAuth PushVerification: Error processing FCM challenge data: $e');
        }
      }
    });

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        OneAuth().ensureNotificationPermission(context);
      }
    });
  }

  void _updateNumberChoices(String codeStr) {
    try {
      final codeInt = int.tryParse(codeStr) ?? 42;
      final targetLen = codeStr.isNotEmpty ? codeStr.length : 3;
      final choice2 = ((codeInt + 17) % 150 + 10).toString().padLeft(targetLen, '0');
      final choice3 = ((codeInt + 43) % 150 + 10).toString().padLeft(targetLen, '0');
      _numberChoices = [codeStr, choice2, choice3]..shuffle();
    } catch (e) {
      debugPrint('OneAuth PushVerification: Error updating number choices: $e');
    }
  }

  @override
  void dispose() {
    _pushSubscription?.cancel();
    OneAuth().transactionVerificationFlow.deactivatePushFlow();
    _controller.dispose();
    super.dispose();
  }

  Future<void> _handleVerificationSuccess([String? selectedNumber]) async {
    if (_isVerifying) return;
    setState(() => _isVerifying = true);

    try {
      await OneAuth().submitTransactionSignature(
        txnId: widget.txnId,
        txnHash: widget.txnHash,
        pin: selectedNumber ?? _currentNumberMatchingCode ?? 'PUSH_APPROVED',
        authType: widget.authType ?? (_currentNumberMatchingCode != null ? 'NUMBER_MATCHING' : 'PUSH'),
        selectedNumberMatchingCode: selectedNumber ?? _currentNumberMatchingCode,
        transactionRequest: widget.transactionRequest,
      );

      if (mounted) {
        OneAuthSnackBar.show(context, message: 'Push Verification Approved!');
        _notifyComplete(true);
      }
    } catch (e) {
      debugPrint('OneAuth PushVerification: Error during verification: $e');
      if (mounted) {
        OneAuthSnackBar.show(
          context,
          message: 'Push Verification Failed: $e',
          isError: true,
        );
      }
    } finally {
      if (mounted) setState(() => _isVerifying = false);
    }
  }

  Widget _buildNumberBox(String numStr) {
    final bool isTarget = numStr == _currentNumberMatchingCode;
    return GestureDetector(
      onTap: _isVerifying
          ? null
          : () {
              if (isTarget) {
                _handleVerificationSuccess(numStr);
              } else {
                OneAuthSnackBar.show(
                  context,
                  message: 'Incorrect number selected.',
                  isError: true,
                );
                _notifyComplete(false);
              }
            },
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
            numStr,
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
    final bool isMatching = widget.authType == 'NUMBER_MATCHING' ||
        (_currentNumberMatchingCode != null && _currentNumberMatchingCode!.isNotEmpty);
    final String title = isMatching ? 'Number Matching Verification' : 'Push Approval Verification';
    final String description = isMatching
        ? 'Select the matching number shown below that corresponds to your notification banner to authorize.'
        : 'A notification has been sent to your registered device. Tap "Approve" on the push notification banner to authorize.';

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

                  if (isMatching && _currentNumberMatchingCode != null) ...[
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
                      decoration: BoxDecoration(
                        color: OneAuthColors.primaryBlue.withValues(alpha: 0.08),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: OneAuthColors.primaryBlue, width: 1.5),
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
                          _isVerifying
                              ? const SizedBox(
                                  height: 48,
                                  child: Center(
                                    child: CircularProgressIndicator(strokeWidth: 2),
                                  ),
                                )
                              : Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                                  children: _numberChoices.map((n) => _buildNumberBox(n)).toList(),
                                ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 30),
                  ],

                  // Mock Animated Phone Display
                  Center(
                    child: Container(
                      width: 240,
                      height: 300,
                      decoration: BoxDecoration(
                        color: OneAuthTheme.isDarkMode(context) ? Colors.grey[900] : Colors.grey[200],
                        borderRadius: BorderRadius.circular(30),
                        border: Border.all(
                          color: OneAuthTheme.isDarkMode(context) ? Colors.grey[800]! : Colors.grey[400]!,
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
                                Text('Verification Sent', style: TextStyle(fontSize: 14, color: Colors.grey, fontWeight: FontWeight.bold)),
                              ],
                            ),
                          ),

                          // Sliding Notification Mockup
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
                                            child: Icon(Icons.security, color: Colors.white, size: 12),
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        const Text('OneAuth', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 11)),
                                        const Spacer(),
                                        const Text('now', style: TextStyle(fontSize: 9, color: Colors.grey)),
                                      ],
                                    ),
                                    const SizedBox(height: 6),
                                    Text(
                                      isMatching
                                          ? 'Select matching number on screen'
                                          : 'Approve transaction challenge?',
                                      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500),
                                    ),
                                    if (!isMatching) ...[
                                      const SizedBox(height: 10),
                                      Row(
                                        mainAxisAlignment: MainAxisAlignment.end,
                                        children: [
                                          GestureDetector(
                                            onTap: () {
                                              OneAuthSnackBar.show(context, message: 'Please respond using the notification banner at the top of your screen.');
                                              // _notifyComplete(false); // this is not allow
                                            },
                                            child: Container(
                                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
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
                                            // onTap: () => _handleVerificationSuccess(), // this is not allow
                                            onTap: () {
                                              OneAuthSnackBar.show(context, message: 'Please respond using the notification banner at the top of your screen.');
                                            },
                                            child: Container(
                                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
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
