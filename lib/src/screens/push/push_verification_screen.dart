import 'dart:async';
import 'package:flutter/material.dart';
import '../../core/exceptions.dart';
import '../../core/theme.dart';
import '../../core/utils.dart';
import '../../one_auth_impl.dart';
import '../../widgets/app_bar.dart';
import '../../widgets/push_challenge_widgets.dart';
import '../../widgets/snack_bar.dart';

/// Screen displayed when performing a transaction challenge requiring Push Approval
/// or Number Matching verification.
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
  State<OneAuthPushVerificationScreen> createState() =>
      _OneAuthPushVerificationScreenState();
}

class _OneAuthPushVerificationScreenState
    extends State<OneAuthPushVerificationScreen> {
  bool _isVerifying = false;
  bool _hasCompleted = false;
  String? _currentNumberMatchingCode;
  List<String> _numberChoices = [];
  StreamSubscription<Map<String, dynamic>>? _pushSubscription;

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

  void _updateNumberChoices(String codeStr) {
    _currentNumberMatchingCode = codeStr;
    _numberChoices = generateNumberMatchingChoices(codeStr);
  }

  @override
  void initState() {
    super.initState();

    OneAuth().transactionVerificationFlow.activatePushFlow(txnId: widget.txnId);

    try {
      final initialCode = formatNumberMatchingCode(widget.numberMatchingCode);
      if (initialCode != null && initialCode.isNotEmpty) {
        _updateNumberChoices(initialCode);
      } else {
        final latestData = OneAuth().transactionVerificationFlow.latestChallengeData;
        if (latestData != null) {
          final pushTxnId =
              latestData['txnId'] ?? latestData['txn_id'] ?? latestData['transactionId'];
          if (pushTxnId == widget.txnId || widget.txnId.isEmpty) {
            final pushCode =
                latestData['numberMatchingCode'] ?? latestData['number_matching_code'];
            final formatted = formatNumberMatchingCode(pushCode);
            if (formatted != null) {
              _updateNumberChoices(formatted);
            }
          }
        }
      }
    } catch (e) {
      debugPrint('OneAuth PushVerification: Error initializing number matching choices: $e');
    }

    // Listen strictly to Transaction Verification push challenge stream
    _pushSubscription =
        OneAuth().transactionVerificationFlow.onChallengeReceived.listen((data) {
      debugPrint(
        'OneAuth PushVerificationScreen [Transaction]: Received FCM Challenge Data: $data',
      );
      if (!mounted) return;

      try {
        final pushTxnId =
            (data['txnId'] ?? data['txn_id'] ?? data['transactionId'])?.toString();
        if (pushTxnId != null &&
            pushTxnId.isNotEmpty &&
            widget.txnId.isNotEmpty &&
            pushTxnId != widget.txnId) {
          return;
        }

        final serverMsg = data['message']?.toString();
        if (isPushPayloadDenied(data)) {
          final errorMessage = (serverMsg != null && serverMsg.isNotEmpty)
              ? serverMsg
              : 'Push verification denied.';
          OneAuthSnackBar.show(context, message: errorMessage, isError: true);
          _notifyComplete(false);
          return;
        }

        if (isPushPayloadApproved(data)) {
          OneAuthSnackBar.show(
            context,
            message: 'Push verification approved successfully!',
          );
          _notifyComplete(true);
          return;
        }

        if (pushTxnId == widget.txnId || widget.txnId.isEmpty) {
          final pushCode = data['numberMatchingCode'] ?? data['number_matching_code'];
          final authType = data['authenticationType'] ?? data['authType'];

          if (pushCode != null || authType == 'NUMBER_MATCHING') {
            final codeStr = formatNumberMatchingCode(pushCode) ?? '042';
            setState(() {
              _updateNumberChoices(codeStr);
            });
          }
        }
      } catch (e) {
        debugPrint('OneAuth PushVerification: Error processing FCM challenge data: $e');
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
    OneAuth().transactionVerificationFlow.deactivatePushFlow();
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
        authType: widget.authType ??
            (_currentNumberMatchingCode != null ? 'NUMBER_MATCHING' : 'PUSH'),
        selectedNumberMatchingCode: selectedNumber ?? _currentNumberMatchingCode,
        transactionRequest: widget.transactionRequest,
      );

      if (mounted && !_hasCompleted) {
        OneAuthSnackBar.show(context, message: 'Push Verification Approved!');
      }
      _notifyComplete(true);
    } catch (e) {
      debugPrint('OneAuth PushVerification: Error during verification: $e');
      if (mounted && !_hasCompleted) {
        final errorMsg = e is OneAuthException
            ? e.message
            : 'Push Verification Failed: $e';
        OneAuthSnackBar.show(context, message: errorMsg, isError: true);
      }
      _notifyComplete(false);
    } finally {
      if (mounted) setState(() => _isVerifying = false);
    }
  }

  void _handleNumberSelected(String numStr) {
    if (_isVerifying) return;
    _handleVerificationSuccess(numStr);
  }

  @override
  Widget build(BuildContext context) {
    final bool isMatching = widget.authType == 'NUMBER_MATCHING' ||
        (_currentNumberMatchingCode != null && _currentNumberMatchingCode!.isNotEmpty);
    final String title =
        isMatching ? 'Number Matching Verification' : 'Push Approval Verification';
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
                    OneAuthNumberMatchingCard(
                      choices: _numberChoices,
                      isLoading: _isVerifying,
                      onNumberSelected: _handleNumberSelected,
                    ),
                    const SizedBox(height: 30),
                  ],
                  OneAuthAnimatedPushPhonePreview(
                    isMatching: isMatching,
                    headerText: 'Verification Sent',
                    bannerText: isMatching
                        ? 'Select matching number on screen'
                        : 'Approve transaction challenge?',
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
