import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import '../../core/theme.dart';
import '../../core/totp_generator.dart';
import '../../widgets/app_bar.dart';
import '../../widgets/primary_button.dart';
import '../../widgets/pin_input.dart';
import '../../widgets/notification_banner.dart';
import '../../widgets/snack_bar.dart';
import '../../one_auth_impl.dart';
import 'pin_verification_view_model.dart';

class OneAuthPinVerificationScreen extends StatefulWidget {
  final String txnId;
  final String txnHash;
  final String? numberMatchingCode;
  final VoidCallback onComplete;
  final int pinLength;
  final Map<String, dynamic>? transactionRequest;

  const OneAuthPinVerificationScreen({
    super.key,
    required this.txnId,
    required this.txnHash,
    this.numberMatchingCode,
    required this.onComplete,
    this.pinLength = 4,
    this.transactionRequest,
  });

  @override
  State<OneAuthPinVerificationScreen> createState() => _OneAuthPinVerificationScreenState();
}

class _OneAuthPinVerificationScreenState extends State<OneAuthPinVerificationScreen> {
  late final OneAuthPinVerificationViewModel _viewModel;
  late final List<TextEditingController> _pinControllers;
  late final List<FocusNode> _pinFocusNodes;
  String _currentCode = '';
  bool _showNotification = false;
  StreamSubscription? _pushSubscription;

  @override
  void initState() {
    super.initState();
    _viewModel = OneAuthPinVerificationViewModel(
      txnId: widget.txnId,
      txnHash: widget.txnHash,
      numberMatchingCode: widget.numberMatchingCode,
      pinLength: widget.pinLength,
      transactionRequest: widget.transactionRequest,
    );
    _pinControllers = List.generate(widget.pinLength, (_) => TextEditingController());
    _pinFocusNodes = List.generate(widget.pinLength, (_) => FocusNode());

    // Check if transaction push challenge data exists or arrives via FCM
    final latestData = OneAuth().transactionVerificationFlow.latestChallengeData;
    if (latestData != null) {
      final pushTxnId = latestData['txnId'];
      if (pushTxnId == widget.txnId || widget.txnId.isEmpty) {
        final pushCode = latestData['numberMatchingCode'] ?? latestData['number_matching_code'];
        if (pushCode != null) {
          _viewModel.updateNumberMatchingCode(pushCode);
        }
      }
    }

    _pushSubscription =
        OneAuth().transactionVerificationFlow.onChallengeReceived.listen((data) {
      if (mounted) {
        final pushTxnId = data['txnId'];
        if (pushTxnId == widget.txnId || widget.txnId.isEmpty) {
          final pushCode = data['numberMatchingCode'] ?? data['number_matching_code'];
          if (pushCode != null) {
            _viewModel.updateNumberMatchingCode(pushCode);
          }
        }
      }
    });

    if (widget.pinLength == 6) {
      _showSimulatedPushNotification();
    }
  }

  void _notifyComplete() {
    try {
      widget.onComplete();
    } catch (e) {
      debugPrint('OneAuth PinVerification: Error executing onComplete callback: $e');
    }
  }

  void _showSimulatedPushNotification() {
    Future.delayed(const Duration(seconds: 2), () async {
      if (!mounted) return;

      try {
        const storage = FlutterSecureStorage();
        final userId = await storage.read(key: 'authenticatorUserId');

        // 1. Read stored secret from secure storage (tries userId, authenticatorUserId, and global key)
        String? secret = await OneAuth().getTotpSecret(userId);

        // 2. If no stored secret exists, derive from earlier nonceBase64 or fetch nonce
        if (secret == null || secret.isEmpty) {
          final nonceBase64 = OneAuth().nonceBase64;
          if (nonceBase64 != null && nonceBase64.isNotEmpty) {
            secret = OneAuthTotpGenerator.generateSecretFromNonce(nonceBase64);
          } else if (userId != null && userId.isNotEmpty) {
            try {
              final nonceData = await OneAuth().getEnrollmentNonce(userId);
              final fetchedNonce = nonceData['nonceBase64'] ??
                  nonceData['data']?['nonceBase64'] ??
                  nonceData['nonce_base64'] ??
                  nonceData['nonce'];
              if (fetchedNonce != null && fetchedNonce is String && fetchedNonce.isNotEmpty) {
                secret = OneAuthTotpGenerator.generateSecretFromNonce(fetchedNonce);
              }
            } catch (e) {
              debugPrint('OneAuth: Error obtaining nonce for TOTP: $e');
            }
          }
          if (secret != null && secret.isNotEmpty) {
            await OneAuth().setTotpSecret(userId ?? '', secret);
          }
        }

        if (secret == null || secret.isEmpty) {
          debugPrint('OneAuth: No TOTP secret found to generate TOTP code.');
          return;
        }

        final code = OneAuthTotpGenerator.generateCode(secret);

        if (!mounted) return;

        setState(() {
          _currentCode = code;
          _showNotification = true;
        });

        // Auto-hide after 30 seconds
        Future.delayed(const Duration(seconds: 30), () {
          if (mounted && _showNotification) {
            setState(() => _showNotification = false);
          }
        });
      } catch (e) {
        debugPrint('OneAuth PinVerification: Error in simulated push notification: $e');
      }
    });
  }

  @override
  void dispose() {
    _pushSubscription?.cancel();
    for (var controller in _pinControllers) {
      controller.dispose();
    }
    for (var node in _pinFocusNodes) {
      node.dispose();
    }
    super.dispose();
  }

  Future<void> _handleVerify() async {
    try {
      final pin = _pinControllers.map((c) => c.text).join();
      final success = await _viewModel.verifyPin(pin);
      if (success && mounted) {
        OneAuthSnackBar.show(context, message: 'Transaction Authorized Successfully!');
        _notifyComplete();
      } else if (!success && mounted && _viewModel.errorMessage != null) {
        OneAuthSnackBar.show(
          context,
          message: _viewModel.errorMessage!,
          isError: true,
        );
      }
    } catch (e) {
      debugPrint('OneAuth PinVerification: Exception in _handleVerify: $e');
      if (mounted) {
        OneAuthSnackBar.show(
          context,
          message: 'Authorization Failed: $e',
          isError: true,
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _viewModel,
      builder: (context, _) {
        return Stack(
          children: [
            Scaffold(
              backgroundColor: OneAuthTheme.getBackgroundColor(context),
              appBar: const OneAuthAppBar(),
              body: GestureDetector(
                onTap: () => FocusScope.of(context).unfocus(),
                child: Column(
                  children: [
                    Expanded(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.all(24.0),
                        child: Column(
                          children: [
                            Text(
                              'Transaction Authorization',
                              style: OneAuthTheme.headingStyle(context),
                            ),
                            const SizedBox(height: 12),
                            Text(
                              _viewModel.numberMatchingCode != null && _viewModel.numberMatchingCode!.isNotEmpty
                                ? 'Confirm the code ${_viewModel.numberMatchingCode} and enter your PIN'
                                : widget.pinLength == 6
                                    ? 'Enter your 6-digit TOTP code to authorize this transaction'
                                    : 'Enter your ${widget.pinLength}-digit PIN to authorize this transaction',
                              textAlign: TextAlign.center,
                              style: OneAuthTheme.subHeadingStyle(context),
                            ),
                            const SizedBox(height: 40),
                            _buildPinSection(
                              widget.pinLength == 6 ? 'Enter TOTP Code' : 'Enter PIN',
                              _pinControllers,
                              _pinFocusNodes,
                            ),
                            if (_viewModel.errorMessage != null) ...[
                              const SizedBox(height: 24),
                              Text(
                                _viewModel.errorMessage!,
                                style: const TextStyle(color: Colors.red, fontSize: 14, fontWeight: FontWeight.w500),
                                textAlign: TextAlign.center,
                              ),
                            ],
                            const SizedBox(height: 40),
                          ],
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.all(24.0),
                      child: OneAuthPrimaryButton(
                        label: _viewModel.isLoading ? 'Authorizing...' : 'Authorize',
                        onPressed: _viewModel.isLoading ? null : _handleVerify,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (_showNotification)
              OneAuthNotificationBanner(
                code: _currentCode,
                onDismiss: () => setState(() => _showNotification = false),
              ),
          ],
        );
      },
    );
  }

  Widget _buildPinSection(String label, List<TextEditingController> controllers, List<FocusNode> focusNodes) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: 16,
            color: OneAuthTheme.getPrimaryTextColor(context),
          ),
        ),
        const SizedBox(height: 12),
        OneAuthPinInput(
          length: widget.pinLength,
          obscureText: widget.pinLength != 6,
          controllers: controllers,
          focusNodes: focusNodes,
          onChanged: (pin) => _viewModel.clearError(),
          onFieldSubmitted: (pin, index) => _handleVerify(),
        ),
      ],
    );
  }
}
