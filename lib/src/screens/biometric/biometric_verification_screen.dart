import 'dart:async';
import 'package:flutter/material.dart';
import 'package:local_auth/local_auth.dart';
import '../../core/exceptions.dart';
import '../../core/theme.dart';
import '../../core/utils.dart';
import '../../widgets/app_bar.dart';
import '../../widgets/primary_button.dart';
import '../../widgets/responsive_layout.dart';
import '../../widgets/snack_bar.dart';
import '../../one_auth_impl.dart';

/// Screen displayed when authorizing a transaction requiring Biometric verification.
class OneAuthBiometricVerificationScreen extends StatefulWidget {
  final String txnId;
  final String txnHash;
  final Function onComplete;
  final Map<String, dynamic>? transactionRequest;

  const OneAuthBiometricVerificationScreen({
    super.key,
    required this.txnId,
    required this.txnHash,
    required this.onComplete,
    this.transactionRequest,
  });

  @override
  State<OneAuthBiometricVerificationScreen> createState() =>
      _OneAuthBiometricVerificationScreenState();
}

class _OneAuthBiometricVerificationScreenState
    extends State<OneAuthBiometricVerificationScreen> {
  final LocalAuthentication auth = LocalAuthentication();
  bool _isVerifying = false;
  bool _isAuthenticated = false;
  bool _hasCompleted = false;
  IconData _biometricIcon = Icons.fingerprint;
  String _biometricTypeLabel = 'fingerprint or face';
  StreamSubscription<Map<String, dynamic>>? _pushSubscription;

  String get _effectiveTxnId {
    if (widget.txnId.isNotEmpty) return widget.txnId;
    final latestData = OneAuth().transactionVerificationFlow.latestChallengeData;
    return latestData?['txnId']?.toString() ?? '';
  }

  String get _effectiveTxnHash {
    if (widget.txnHash.isNotEmpty) return widget.txnHash;
    final latestData = OneAuth().transactionVerificationFlow.latestChallengeData;
    return latestData?['txnHash']?.toString() ?? '';
  }

  @override
  void initState() {
    super.initState();

    // Listen strictly to Transaction Verification push stream for status updates
    _pushSubscription =
        OneAuth().transactionVerificationFlow.onChallengeReceived.listen((data) {
      if (!mounted) return;
      final pushTxnId = (data['txnId'] ?? data['txn_id'] ?? data['transactionId'])?.toString();
      if (pushTxnId != null &&
          pushTxnId.isNotEmpty &&
          widget.txnId.isNotEmpty &&
          pushTxnId != widget.txnId) {
        return;
      }

      if (isPushPayloadApproved(data)) {
        OneAuthSnackBar.show(context, message: 'Biometric Verification Approved!');
        _notifyComplete(true);
      } else if (isPushPayloadDenied(data)) {
        OneAuthSnackBar.show(context, message: 'Biometric Verification Denied.', isError: true);
        _notifyComplete(false);
      }
    });

    // Schedule check and prompt after the first frame completes to prevent setState during build error
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _checkBiometricsAndPrompt();
      }
    });
  }

  @override
  void dispose() {
    _pushSubscription?.cancel();
    super.dispose();
  }

  void _safeSetState(VoidCallback fn) {
    if (mounted) {
      setState(fn);
    }
  }

  void _notifyComplete(bool success) {
    if (_hasCompleted) return;
    _hasCompleted = true;
    _pushSubscription?.cancel();
    _pushSubscription = null;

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
      debugPrint('OneAuth Biometric: Error executing onComplete callback: $e');
    }
  }

  Future<void> _checkBiometricsAndPrompt() async {
    try {
      final List<BiometricType> availableBiometrics =
          await auth.getAvailableBiometrics();

      if (!mounted) return;

      _safeSetState(() {
        if (availableBiometrics.contains(BiometricType.face)) {
          _biometricIcon = Icons.face;
          _biometricTypeLabel = 'face';
        } else if (availableBiometrics.contains(BiometricType.fingerprint)) {
          _biometricIcon = Icons.fingerprint;
          _biometricTypeLabel = 'fingerprint';
        } else if (availableBiometrics.contains(BiometricType.iris)) {
          _biometricIcon = Icons.visibility;
          _biometricTypeLabel = 'iris';
        }
      });

      // Automatically trigger biometric authentication prompt after frame build & biometrics check
      if (mounted) {
        _handleBiometricAuth();
      }
    } catch (e) {
      debugPrint('Error checking biometrics: $e');
    }
  }

  Future<void> _handleBiometricAuth() async {
    if (!mounted || _isVerifying || _isAuthenticated) return;

    try {
      final bool canAuthenticateWithBiometrics = await auth.canCheckBiometrics;
      final bool canAuthenticate =
          canAuthenticateWithBiometrics || await auth.isDeviceSupported();

      if (!canAuthenticate) {
        if (mounted) {
          OneAuthSnackBar.show(
            context,
            message: 'Biometric authentication is not available on this device.',
            isError: true,
          );
        }
        return;
      }

      final bool didAuthenticate = await auth.authenticate(
        localizedReason: 'Please authenticate to authorize this transaction',
        options: const AuthenticationOptions(
          stickyAuth: true,
          biometricOnly: true,
        ),
      );

      if (!mounted) return;

      if (didAuthenticate) {
        final txnId = _effectiveTxnId;
        final txnHash = _effectiveTxnHash;

        if (txnId.isEmpty || txnHash.isEmpty) {
          if (mounted) {
            OneAuthSnackBar.show(
              context,
              message: 'Transaction ID or Hash is missing.',
              isError: true,
            );
          }
          return;
        }

        _safeSetState(() {
          _isVerifying = true;
        });

        await OneAuth().submitTransactionSignature(
          txnId: txnId,
          txnHash: txnHash,
          pin: 'BIOMETRIC_APPROVED',
          authType: 'BIOMETRIC',
          userResponse: 'true',
          transactionRequest: widget.transactionRequest,
        );

        if (!mounted) return;

        _safeSetState(() {
          _isAuthenticated = true;
        });

        OneAuthSnackBar.show(
          context,
          message: 'Biometric Verification Approved!',
        );
        _notifyComplete(true);
      }
    } catch (e) {
      debugPrint('Error during biometric verification: $e');
      if (mounted) {
        final errorMsg = e is OneAuthException
            ? e.message
            : 'Biometric authentication failed: $e';
        OneAuthSnackBar.show(
          context,
          message: errorMsg,
          isError: true,
        );
      }
    } finally {
      _safeSetState(() {
        _isVerifying = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final isLandscape = MediaQuery.orientationOf(context) == Orientation.landscape;

    return Scaffold(
      backgroundColor: OneAuthTheme.getBackgroundColor(context),
      appBar: const OneAuthAppBar(),
      body: OneAuthResponsiveBody(
        centerVertically: true,
        footer: OneAuthPrimaryButton(
          label: _isVerifying
              ? 'Authorizing...'
              : 'Authenticate with Biometrics',
          onPressed: (_isVerifying || _isAuthenticated)
              ? null
              : _handleBiometricAuth,
          isEnabled: !_isVerifying && !_isAuthenticated,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'Biometric Verification',
              textAlign: TextAlign.center,
              style: OneAuthTheme.headingStyle(context),
            ),
            const SizedBox(height: 12),
            Text(
              'Use your $_biometricTypeLabel to authorize this transaction.',
              textAlign: TextAlign.center,
              style: OneAuthTheme.subHeadingStyle(context),
            ),
            SizedBox(height: isLandscape ? 24 : 48),
            GestureDetector(
              onTap: (_isVerifying || _isAuthenticated)
                  ? null
                  : _handleBiometricAuth,
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 300),
                child: Icon(
                  _isAuthenticated ? Icons.check_circle : _biometricIcon,
                  key: ValueKey<bool>(_isAuthenticated),
                  size: isLandscape ? 84 : 120,
                  color: _isAuthenticated ? Colors.green : Colors.cyan[400],
                ),
              ),
            ),
            const SizedBox(height: 20),
            Text(
              _isAuthenticated
                  ? 'Verification Successful!'
                  : _isVerifying
                      ? 'Verifying transaction...'
                      : 'Tap icon or button below to authenticate',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w500,
                color: _isAuthenticated
                    ? Colors.green
                    : OneAuthTheme.getPrimaryTextColor(context),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
