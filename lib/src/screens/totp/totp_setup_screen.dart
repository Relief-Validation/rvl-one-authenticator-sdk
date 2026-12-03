import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/theme.dart';
import '../../core/exceptions.dart';
import '../../core/totp_generator.dart';
import '../../widgets/app_bar.dart';
import '../../widgets/primary_button.dart';
import '../../widgets/notification_banner.dart';
import '../../widgets/responsive_layout.dart';
import '../../widgets/snack_bar.dart';
import '../../models/user.dart';
import '../../one_auth_impl.dart';

class OneAuthTotpSetupScreen extends StatefulWidget {
  final OneAuthUser user;
  final String? csrPem;
  final String? sessionToken;
  final String? nonceBase64;
  final bool isVerification;
  final String? totpSecret;
  final String title;
  final String subtitle;
  final Function? onComplete;
  final Function(String code)? onCompleteCode;

  const OneAuthTotpSetupScreen({
    super.key,
    required this.user,
    this.csrPem,
    this.sessionToken,
    this.nonceBase64,
    this.totpSecret,
    this.isVerification = false,
    this.title = 'TOTP Verification',
    this.subtitle = 'Enter the 6-digit code from your authenticator app to link your account.',
    this.onComplete,
    this.onCompleteCode,
  });

  @override
  State<OneAuthTotpSetupScreen> createState() => _OneAuthTotpSetupScreenState();
}

class _OneAuthTotpSetupScreenState extends State<OneAuthTotpSetupScreen> {
  final List<TextEditingController> _controllers = List.generate(6, (_) => TextEditingController());
  final List<FocusNode> _focusNodes = List.generate(6, (_) => FocusNode());
  String? _errorMessage;
  String _currentCode = '';
  bool _showNotification = false;
  bool _isVerifying = false;
  Timer? _notificationTimer;

  @override
  void initState() {
    super.initState();
    _showSimulatedPushNotification();
  }

  @override
  void dispose() {
    _notificationTimer?.cancel();
    for (var c in _controllers) {
      c.dispose();
    }
    for (var n in _focusNodes) {
      n.dispose();
    }
    super.dispose();
  }

  void _notifyComplete() {
    try {
      final callback = widget.onComplete;
      if (callback != null) {
        if (callback is void Function()) {
          callback();
        } else {
          Function.apply(callback, []);
        }
      }
    } catch (e) {
      debugPrint('OneAuth TOTP: Error executing onComplete callback: $e');
    }
  }

  void _showSimulatedPushNotification() {
    _notificationTimer?.cancel();
    _notificationTimer = Timer(const Duration(seconds: 2), () async {
      if (!mounted) return;

      try {
        String? secret;
        final isEnrollmentSetup =
            !widget.isVerification && widget.onCompleteCode == null;

        if (widget.totpSecret != null && widget.totpSecret!.isNotEmpty) {
          secret = widget.totpSecret;
          await OneAuth().setTotpSecret(widget.user.id, secret!);
          debugPrint('OneAuth TOTP: Used provided totpSecret and updated secure storage: $secret');
        } else if (isEnrollmentSetup) {
          // Enrollment TOTP: always derive secret from the earlier enrollment nonceBase64
          final earlierNonce = widget.nonceBase64 ?? OneAuth().nonceBase64;
          if (earlierNonce != null && earlierNonce.isNotEmpty) {
            secret = OneAuthTotpGenerator.generateSecretFromNonce(earlierNonce);
            await OneAuth().setTotpSecret(widget.user.id, secret);
            debugPrint('OneAuth TOTP: Derived secret from earlier enrollment nonceBase64: $secret');
          } else {
            secret = await OneAuth().getTotpSecret(widget.user.id);
            debugPrint('OneAuth TOTP: No earlier nonceBase64 available; loaded stored secret: $secret');
          }
        } else {
          // 1. Try reading stored secret from secure storage (e.g. for verifying current TOTP)
          secret = await OneAuth().getTotpSecret(widget.user.id);

          // 2. If no stored secret exists in secure storage, derive from earlier nonceBase64
          if (secret == null || secret.isEmpty) {
            final nonceBase64 = widget.nonceBase64 ?? OneAuth().nonceBase64;
            if (nonceBase64 != null && nonceBase64.isNotEmpty) {
              secret = OneAuthTotpGenerator.generateSecretFromNonce(nonceBase64);
            } else {
              secret = OneAuthTotpGenerator.generateSecret();
            }
            await OneAuth().setTotpSecret(widget.user.id, secret);
            debugPrint('OneAuth TOTP: Derived and saved new secret to secure storage: $secret');
          } else {
            debugPrint('OneAuth TOTP: Loaded existing secret from secure storage: $secret');
          }
        }

        if (secret == null || secret.isEmpty) {
          debugPrint('OneAuth: Unable to obtain secret to generate TOTP code.');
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
        debugPrint('OneAuth: Exception in TOTP notification simulation: $e');
      }
    });
  }

  void _onChanged(String value, int index) {
    if (value.length > 1) {
      // Handle paste
      final digits = value.replaceAll(RegExp(r'[^0-9]'), '');

      // If it's a 6-digit code, always fill from the start
      final startIdx = digits.length >= 6 ? 0 : index;

      for (var i = 0; i < digits.length && (startIdx + i) < 6; i++) {
        _controllers[startIdx + i].text = digits[i];
      }

      // Move focus to the end of pasted digits or dismiss keyboard if complete
      final nextIndex = (startIdx + digits.length).clamp(0, 5);
      if (startIdx + digits.length >= 6) {
        _focusNodes[5].unfocus();
      } else {
        _focusNodes[nextIndex].requestFocus();
      }
    } else if (value.length == 1 && index < 5) {
      _focusNodes[index + 1].requestFocus();
    } else if (value.length == 1 && index == 5) {
      _focusNodes[index].unfocus();
    } else if (value.isEmpty && index > 0) {
      _focusNodes[index - 1].requestFocus();
    }

    if (_errorMessage != null) {
      setState(() => _errorMessage = null);
    }
  }

  Future<void> _handleVerify() async {
    if (_isVerifying) return;

    final code = _controllers.map((c) => c.text).join();
    if (code.length < 6) {
      setState(() => _errorMessage = 'Please enter the 6-digit code');
      return;
    }

    if (widget.onCompleteCode != null) {
      widget.onCompleteCode!(code);
      return;
    }

    setState(() {
      _isVerifying = true;
      _errorMessage = null;
    });

    try {
      final effectiveSessionToken = widget.sessionToken ?? OneAuth().sessionToken;
      final effectiveNonceBase64 = widget.nonceBase64 ?? OneAuth().nonceBase64;

      await OneAuth().submitCsr(
        widget.user.copyWith(
          preferredAuthenticationType: 'TOTP',
          totpCode: code,
        ),
        sessionToken: effectiveSessionToken,
        nonceBase64: effectiveNonceBase64,
      );

      if (mounted) {
        OneAuthSnackBar.show(
          context,
          message: 'TOTP Verification Successful!',
        );
        _notifyComplete();
      }
    } catch (e) {
      debugPrint('OneAuth: TOTP verification failed: $e');
      if (mounted) {
        final errorMsg = e is OneAuthException ? e.message : 'Verification Failed: $e';
        setState(() => _errorMessage = errorMsg);
        OneAuthSnackBar.show(
          context,
          message: errorMsg,
          isError: true,
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isVerifying = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        Scaffold(
          backgroundColor: OneAuthTheme.getBackgroundColor(context),
          appBar: const OneAuthAppBar(),
          body: GestureDetector(
            onTap: () => FocusScope.of(context).unfocus(),
            child: OneAuthResponsiveBody(
              footer: OneAuthPrimaryButton(
                label: _isVerifying ? 'Verifying...' : 'Verify and Activate',
                onPressed: _isVerifying ? null : _handleVerify,
              ),
              child: Column(
                children: [
                  Text(
                    widget.title,
                    textAlign: TextAlign.center,
                    style: OneAuthTheme.headingStyle(context),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    widget.subtitle,
                    textAlign: TextAlign.center,
                    style: OneAuthTheme.subHeadingStyle(context),
                  ),
                  const SizedBox(height: 32),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: List.generate(6, (index) {
                        return Padding(
                          padding: EdgeInsets.only(right: index < 5 ? 8 : 0),
                          child: SizedBox(
                            width: 46,
                            height: 64,
                            child: TextField(
                              controller: _controllers[index],
                              focusNode: _focusNodes[index],
                              textAlign: TextAlign.center,
                              keyboardType: TextInputType.number,
                              style: TextStyle(
                                fontSize: 22,
                                fontWeight: FontWeight.bold,
                                color: OneAuthTheme.getPrimaryTextColor(context),
                              ),
                              inputFormatters: [
                                FilteringTextInputFormatter.digitsOnly,
                                LengthLimitingTextInputFormatter(6),
                              ],
                              decoration: InputDecoration(
                                counterText: '',
                                contentPadding: EdgeInsets.zero,
                                enabledBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(8),
                                  borderSide: BorderSide(
                                    color: OneAuthTheme.getBorderColor(context),
                                  ),
                                ),
                                focusedBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(8),
                                  borderSide: const BorderSide(
                                    color: OneAuthColors.primaryBlue,
                                    width: 2,
                                  ),
                                ),
                              ),
                              onChanged: (v) => _onChanged(v, index),
                            ),
                          ),
                        );
                      }),
                    ),
                  ),
                  if (_errorMessage != null) ...[
                    const SizedBox(height: 20),
                    Text(
                      _errorMessage!,
                      style: const TextStyle(
                        color: Colors.red,
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                      ),
                      textAlign: TextAlign.center,
                    ),
                  ],
                ],
              ),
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
  }
}
