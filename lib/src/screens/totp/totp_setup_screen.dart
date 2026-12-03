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

  /// Optional test hook to override `OneAuth().getEnrollmentNonce` when testing
  /// missing-nonce self-healing behavior.
  @visibleForTesting
  final Future<Map<String, dynamic>> Function(String userId)?
      fetchEnrollmentNonceOverride;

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
    this.fetchEnrollmentNonceOverride,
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
  bool _isLoadingCode = false;
  bool _canRetryCode = false;
  String? _activeSessionToken;
  String? _activeNonceBase64;
  Timer? _notificationTimer;
  Timer? _hideNotificationTimer;

  bool get _isEnrollmentSetup =>
      !widget.isVerification && widget.onCompleteCode == null;

  @override
  void initState() {
    super.initState();
    _activeSessionToken =
        (widget.sessionToken != null && widget.sessionToken!.isNotEmpty)
            ? widget.sessionToken
            : OneAuth().sessionToken;
    _activeNonceBase64 =
        (widget.nonceBase64 != null && widget.nonceBase64!.isNotEmpty)
            ? widget.nonceBase64
            : OneAuth().nonceBase64;
    _showSimulatedPushNotification();
  }

  @override
  void dispose() {
    _notificationTimer?.cancel();
    _hideNotificationTimer?.cancel();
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

  /// Ensures we have a paired `(sessionToken, nonceBase64)` for enrollment TOTP.
  ///
  /// Reuses the earlier pair from enrollment Step 1 when available; if missing
  /// or already consumed (e.g., user retried or switched from another method),
  /// lazily fetches a fresh pair once so the derived TOTP secret and CSR
  /// submission stay guaranteed in sync.
  Future<bool> _ensureEnrollmentNoncePair({bool forceRefresh = false}) async {
    if (!forceRefresh) {
      final currentSession = (_activeSessionToken != null && _activeSessionToken!.isNotEmpty)
          ? _activeSessionToken
          : OneAuth().sessionToken;
      final currentNonce = (_activeNonceBase64 != null && _activeNonceBase64!.isNotEmpty)
          ? _activeNonceBase64
          : OneAuth().nonceBase64;

      if (currentSession != null &&
          currentSession.isNotEmpty &&
          currentNonce != null &&
          currentNonce.isNotEmpty) {
        _activeSessionToken = currentSession;
        _activeNonceBase64 = currentNonce;
        return true;
      }
    }

    debugPrint(
      'OneAuth TOTP: Earlier enrollment session/nonce unavailable; fetching fresh enrollment nonce...',
    );
    final fetcher =
        widget.fetchEnrollmentNonceOverride ?? OneAuth().getEnrollmentNonce;
    final nonceData = await fetcher(widget.user.id);
    final nested = nonceData['data'] is Map ? nonceData['data'] as Map : null;

    final fetchedSession = (nonceData['sessionToken'] ??
            nested?['sessionToken'] ??
            nonceData['session_token'] ??
            nested?['session_token'])
        ?.toString();
    final fetchedNonce = (nonceData['nonceBase64'] ??
            nested?['nonceBase64'] ??
            nonceData['nonce_base64'] ??
            nested?['nonce_base64'])
        ?.toString();

    if (fetchedSession != null &&
        fetchedSession.isNotEmpty &&
        fetchedNonce != null &&
        fetchedNonce.isNotEmpty) {
      _activeSessionToken = fetchedSession;
      _activeNonceBase64 = fetchedNonce;
      return true;
    }

    return false;
  }

  void _showSimulatedPushNotification({
    Duration delay = const Duration(seconds: 2),
    bool forceRefresh = false,
  }) {
    _notificationTimer?.cancel();
    _notificationTimer = Timer(delay, () async {
      await _prepareAndDisplayTotpCode(forceRefresh: forceRefresh);
    });
  }

  Future<void> _prepareAndDisplayTotpCode({bool forceRefresh = false}) async {
    if (!mounted) return;

    if (forceRefresh) {
      setState(() {
        _isLoadingCode = true;
        _errorMessage = null;
        _canRetryCode = false;
      });
    }

    try {
      String? secret;

      if (widget.totpSecret != null && widget.totpSecret!.isNotEmpty) {
        secret = widget.totpSecret;
        await OneAuth().setTotpSecret(widget.user.id, secret!);
        debugPrint('OneAuth TOTP: Used provided totpSecret and updated secure storage: $secret');
      } else if (_isEnrollmentSetup) {
        // Enrollment TOTP: reuse earlier enrollment nonceBase64 if present;
        // self-heal by fetching a fresh enrollment nonce pair if missing/consumed.
        final hasNoncePair =
            await _ensureEnrollmentNoncePair(forceRefresh: forceRefresh);
        if (hasNoncePair &&
            _activeNonceBase64 != null &&
            _activeNonceBase64!.isNotEmpty) {
          secret =
              OneAuthTotpGenerator.generateSecretFromNonce(_activeNonceBase64!);
          await OneAuth().setTotpSecret(widget.user.id, secret);
          debugPrint(
            'OneAuth TOTP: Derived secret from enrollment nonceBase64: $secret',
          );
        } else {
          debugPrint(
            'OneAuth TOTP: Failed to obtain enrollment nonceBase64 for TOTP setup.',
          );
          if (mounted) {
            setState(() {
              _isLoadingCode = false;
              _canRetryCode = true;
              _errorMessage =
                  'Unable to initialize TOTP session. Tap Retry to get a new code.';
            });
          }
          return;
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

      if (secret.isEmpty) {
        debugPrint('OneAuth: Unable to obtain secret to generate TOTP code.');
        if (mounted) {
          setState(() {
            _isLoadingCode = false;
            _canRetryCode = _isEnrollmentSetup;
          });
        }
        return;
      }

      final code = OneAuthTotpGenerator.generateCode(secret);

      if (!mounted) return;

      setState(() {
        _currentCode = code;
        _showNotification = true;
        _isLoadingCode = false;
        _canRetryCode = false;
        _errorMessage = null;
      });

      // Auto-hide after 30 seconds
      _hideNotificationTimer?.cancel();
      _hideNotificationTimer = Timer(const Duration(seconds: 30), () {
        if (mounted && _showNotification) {
          setState(() => _showNotification = false);
        }
      });
    } catch (e) {
      debugPrint('OneAuth: Exception in TOTP notification simulation: $e');
      if (mounted && _isEnrollmentSetup) {
        final msg = e is OneAuthException
            ? e.message
            : 'Unable to initialize TOTP session. Please try again.';
        setState(() {
          _isLoadingCode = false;
          _canRetryCode = true;
          _errorMessage = msg;
        });
      }
    }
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
      final effectiveSessionToken =
          _activeSessionToken ?? widget.sessionToken ?? OneAuth().sessionToken;
      final effectiveNonceBase64 =
          _activeNonceBase64 ?? widget.nonceBase64 ?? OneAuth().nonceBase64;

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
      // If the server-side session was consumed during submitCsr, clear local
      // session state and allow the user to request a fresh nonce & TOTP code.
      if (OneAuth().sessionToken == null) {
        _activeSessionToken = null;
        _activeNonceBase64 = null;
      }
      if (mounted) {
        final errorMsg = e is OneAuthException ? e.message : 'Verification Failed: $e';
        setState(() {
          _errorMessage = errorMsg;
          _canRetryCode = _isEnrollmentSetup && _activeNonceBase64 == null;
        });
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
                  if (_canRetryCode) ...[
                    const SizedBox(height: 12),
                    TextButton.icon(
                      onPressed: _isLoadingCode || _isVerifying
                          ? null
                          : () => _prepareAndDisplayTotpCode(forceRefresh: true),
                      icon: _isLoadingCode
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.refresh, size: 18),
                      label: Text(_isLoadingCode ? 'Refreshing...' : 'Get New Code'),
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
