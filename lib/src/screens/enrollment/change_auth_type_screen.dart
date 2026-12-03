import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:local_auth/local_auth.dart';
import '../../core/theme.dart';
import '../../core/exceptions.dart';
import '../../core/utils.dart';
import '../../widgets/app_bar.dart';
import '../../widgets/primary_button.dart';
import '../../widgets/pin_input.dart';
import '../../widgets/responsive_layout.dart';
import '../../widgets/snack_bar.dart';
import '../../one_auth_impl.dart';
import '../../models/authentication_type.dart';
import '../../models/user.dart';
import '../totp/totp_setup_screen.dart';
import '../push/push_setup_screen.dart' show PushSetupType;
import '../push/change_auth_type_push_screen.dart';

class OneAuthChangeAuthTypeScreen extends StatefulWidget {
  final OneAuthUser user;
  final VoidCallback? onComplete;

  const OneAuthChangeAuthTypeScreen({
    super.key,
    required this.user,
    this.onComplete,
  });

  @override
  State<OneAuthChangeAuthTypeScreen> createState() => _OneAuthChangeAuthTypeScreenState();
}

class _OneAuthChangeAuthTypeScreenState extends State<OneAuthChangeAuthTypeScreen> {
  final LocalAuthentication _localAuth = LocalAuthentication();
  String? _selectedModelCode;
  String? _currentActiveModelCode;
  String? _sessionToken;
  String? _initiateMessage;
  List<AuthenticationType> _authTypes = [];
  bool _isLoading = true;
  bool _isSubmitting = false;
  bool _isCurrentVerified = false;

  @override
  void initState() {
    super.initState();
    _currentActiveModelCode = widget.user.preferredAuthenticationType;
    _selectedModelCode = null; // No pre-selection
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        OneAuth().ensureNotificationPermission(context);
      }
    });
    _initializeFlow();
  }

  bool _hasCompleted = false;

  String _getDisplayNameForCode(String code) {
    for (final authType in _authTypes) {
      if (authType.code.toUpperCase() == code.toUpperCase() && authType.name.isNotEmpty) {
        return authType.name;
      }
    }
    switch (code.toUpperCase()) {
      case 'NUMBER_MATCHING':
        return 'Number Matching';
      case 'PUSH':
        return 'Push Notification';
      case 'PIN':
        return 'PIN';
      case 'TOTP':
        return 'TOTP Authenticator';
      case 'BIOMETRIC':
        return 'Biometric';
      default:
        return code;
    }
  }

  String _formatSuccessMessage(String rawMsg, String targetCode) {
    String msg = rawMsg;
    for (final authType in _authTypes) {
      if (authType.code.isNotEmpty && authType.name.isNotEmpty) {
        msg = msg.replaceAll(authType.code, authType.name);
      }
    }
    msg = msg.replaceAll('NUMBER_MATCHING', 'Number Matching');
    msg = msg.replaceAll('PUSH', 'Push Notification');
    msg = msg.replaceAll('TOTP', 'TOTP Authenticator');
    msg = msg.replaceAll('BIOMETRIC', 'Biometric');
    return msg;
  }

  void _notifyComplete([dynamic msg]) {
    if (_hasCompleted) return;
    _hasCompleted = true;

    try {
      final callback = widget.onComplete;
      if (callback != null) {
        try {
          Function.apply(callback, [msg]);
        } catch (_) {
          try {
            Function.apply(callback, []);
          } catch (_) {}
        }
      } else {
        if (mounted && Navigator.canPop(context)) {
          Navigator.popUntil(context, (route) => route.isFirst);
        }
      }
    } catch (e) {
      debugPrint('OneAuth: Error in _notifyComplete: $e');
    }
  }

  Future<void> _initializeFlow() async {
    await Future.wait([
      _fetchAuthenticationTypes(),
      _initiateSession(),
    ]);
  }

  Future<void> _initiateSession() async {
    try {
      final res = await OneAuth().initiateAuthTypeChange(widget.user.id);
      if (mounted) {
        setState(() {
          _sessionToken = res['sessionToken'];
          debugPrint('OneAuth: /auth-type/change returned sessionToken: $_sessionToken');
          if (res['currentAuthenticationType'] != null &&
              (res['currentAuthenticationType'] as String).isNotEmpty) {
            _currentActiveModelCode = res['currentAuthenticationType'];
          }
          if (res['message'] != null) {
            _initiateMessage = res['message'];
          }
        });
      }
    } catch (e) {
      debugPrint('OneAuth: Error initiating auth type change session: $e');
    }
  }

  Future<void> _fetchAuthenticationTypes() async {
    try {
      final response = await OneAuth().dio.get('/client/authentication-types');
      if (response.data != null && response.data is List) {
        final List<dynamic> data = response.data;
        final fetchedTypes = data.map((e) => AuthenticationType.fromJson(e)).toList();
        fetchedTypes.sort((a, b) => a.displayOrder.compareTo(b.displayOrder));

        if (mounted) {
          setState(() {
            _authTypes = fetchedTypes;
            _isLoading = false;
          });
        }
      } else {
        if (mounted) setState(() => _isLoading = false);
      }
    } catch (e) {
      debugPrint('OneAuth: Error fetching authentication types: $e');
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  IconData _getIconForCode(String code) {
    switch (code.toUpperCase()) {
      case 'PIN':
        return Icons.lock_outline;
      case 'BIOMETRIC':
        return Icons.fingerprint;
      case 'TOTP':
        return Icons.vpn_key_outlined;
      case 'PUSH':
      case 'PUSH_NOTIFICATION':
        return Icons.notifications_active_outlined;
      case 'NUMBER_MATCHING':
        return Icons.dialpad;
      default:
        return Icons.security;
    }
  }

  Future<void> _handleUpdateAuthType() async {
    if (_selectedModelCode == null || _isSubmitting) return;

    if (_selectedModelCode == _currentActiveModelCode) {
      OneAuthSnackBar.show(
        context,
        message: 'This is already your active authentication type.',
      );
      return;
    }

    setState(() => _isSubmitting = true);

    try {
      // Step 1b (/send_notification for PUSH & NUMBER_MATCHING) + Step 2 (/change_verify)
      if (!_isCurrentVerified) {
        debugPrint(
          'OneAuth [ChangeAuthType]: Verifying current auth type ($_currentActiveModelCode) via /change_verify...',
        );
        final verified = await _verifyCurrentAuthType();
        if (!verified) {
          debugPrint('OneAuth [ChangeAuthType]: Verification of current auth type failed or cancelled.');
          return;
        }
        _isCurrentVerified = true;
        debugPrint('OneAuth [ChangeAuthType]: Current auth type verified successfully.');
      }

      // Step 4 (/choose_type) + Step 5 (/change_confirm)
      debugPrint(
        'OneAuth [ChangeAuthType]: Executing /choose_type and /change_confirm for $_selectedModelCode...',
      );
      await _confirmNewAuthType();
    } catch (e) {
      debugPrint('OneAuth Error in change flow: $e');
      if (mounted) {
        final errorMsg = e is OneAuthException
            ? e.message
            : e is PlatformException
                ? formatBiometricErrorMessage(e)
                : 'Failed to change auth type: $e';
        OneAuthSnackBar.show(
          context,
          message: errorMsg,
          isError: true,
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isSubmitting = false);
      }
    }
  }

  bool _isAuthTypeChangeResponseFailure(Map<String, dynamic> res) {
    final nested = res['data'] is Map ? res['data'] as Map : null;
    if (res['verified'] == false ||
        res['success'] == false ||
        nested?['verified'] == false ||
        nested?['success'] == false) {
      return true;
    }
    final status =
        (res['status'] ?? nested?['status'])?.toString().trim().toUpperCase();
    return status == 'FAILED' ||
        status == 'DECLINED' ||
        status == 'DENIED' ||
        status == 'REJECTED' ||
        status == 'ERROR' ||
        status == 'CANCELLED';
  }

  bool _isVerifyResponseSuccessful(Map<String, dynamic> res) {
    if (_isAuthTypeChangeResponseFailure(res)) return false;
    final nested = res['data'] is Map ? res['data'] as Map : null;
    final status =
        (res['status'] ?? nested?['status'])?.toString().trim().toUpperCase();
    if (res['verified'] == true ||
        nested?['verified'] == true ||
        status == 'VERIFIED' ||
        status == 'SUCCESS' ||
        status == 'APPROVED') {
      return true;
    }
    return res['sessionToken'] != null && res['sessionToken'].toString().isNotEmpty;
  }

  /// Step 1b (/send_notification for PUSH & NUMBER_MATCHING) & Step 2 (/change_verify):
  /// Verifies the user's current active authentication type before choosing a new one.
  Future<bool> _verifyCurrentAuthType() async {
    final currentType = (_currentActiveModelCode ?? 'PIN').toUpperCase();

    if (currentType == 'PIN') {
      final pin = await _promptPinModal(
        title: 'Verify Current PIN',
        subtitle: 'Please enter your current 4-digit PIN code to authorize this change.',
      );
      if (pin == null || pin.isEmpty) return false;

      final res = await OneAuth().verifyAuthTypeChange(
        sessionToken: _sessionToken ?? '',
        customerUniqueKey: widget.user.id,
        pinCode: pin,
      );
      if (res['sessionToken'] != null && res['sessionToken'] is String) {
        _sessionToken = res['sessionToken'] as String;
      }
      final verified = _isVerifyResponseSuccessful(res);
      if (!verified && mounted) {
        OneAuthSnackBar.show(
          context,
          message: res['message']?.toString() ?? 'Current PIN verification failed.',
          isError: true,
        );
      }
      return verified;
    } else if (currentType == 'BIOMETRIC') {
      final authenticated = await _localAuth.authenticate(
        localizedReason: 'Please authenticate to verify your current biometric credentials',
        options: const AuthenticationOptions(stickyAuth: true, biometricOnly: true),
      );
      if (!authenticated) {
        if (mounted) {
          OneAuthSnackBar.show(
            context,
            message: 'Biometric verification cancelled.',
            isError: true,
          );
        }
        return false;
      }

      final res = await OneAuth().verifyAuthTypeChange(
        sessionToken: _sessionToken ?? '',
        customerUniqueKey: widget.user.id,
        userResponse: 'true',
      );
      if (res['sessionToken'] != null && res['sessionToken'] is String) {
        _sessionToken = res['sessionToken'] as String;
      }
      final verified = _isVerifyResponseSuccessful(res);
      if (!verified && mounted) {
        OneAuthSnackBar.show(
          context,
          message: res['message']?.toString() ?? 'Biometric verification failed.',
          isError: true,
        );
      }
      return verified;
    } else if (currentType == 'TOTP') {
      if (!mounted) return false;
      final String? totp = await Navigator.push<String>(
        context,
        MaterialPageRoute(
          builder: (context) => OneAuthTotpSetupScreen(
            user: widget.user,
            sessionToken: _sessionToken,
            isVerification: true,
            title: 'Verify Authenticator Code',
            subtitle: 'Enter the 6-digit TOTP code from your authenticator app to authorize this change.',
            onCompleteCode: (code) {
              if (Navigator.canPop(context)) {
                Navigator.pop(context, code);
              }
            },
          ),
        ),
      );
      if (totp == null || totp.isEmpty) return false;

      final res = await OneAuth().verifyAuthTypeChange(
        sessionToken: _sessionToken ?? '',
        customerUniqueKey: widget.user.id,
        totpCode: totp,
      );
      if (res['sessionToken'] != null && res['sessionToken'] is String) {
        _sessionToken = res['sessionToken'] as String;
      }
      final verified = _isVerifyResponseSuccessful(res);
      if (!verified && mounted) {
        OneAuthSnackBar.show(
          context,
          message: res['message']?.toString() ?? 'TOTP verification failed.',
          isError: true,
        );
      }
      return verified;
    } else if (currentType.contains('PUSH') ||
        currentType.contains('NUMBER') ||
        currentType.contains('MATCH')) {
      String? initialNumberMatchingCode;

      // Activate Change Auth Type push flow BEFORE calling /send_notification so incoming
      // push challenges route strictly to this flow.
      OneAuth().changeAuthTypeFlow.clearLatestChallengeData();
      OneAuth().changeAuthTypeFlow.activatePushFlow(
        sessionToken: _sessionToken,
        customerUniqueKey: widget.user.id,
        preferredAuthenticationType: _currentActiveModelCode ?? currentType,
      );

      try {
        debugPrint(
          'OneAuth [ChangeAuthType]: Calling /send_notification for current auth type ($currentType)...',
        );
        final notifRes = await OneAuth().sendAuthTypeNotification(
          sessionToken: _sessionToken ?? '',
          customerUniqueKey: widget.user.id,
        );
        if (notifRes['sessionToken'] != null && notifRes['sessionToken'] is String) {
          _sessionToken = notifRes['sessionToken'] as String;
        }
        final rawCode = notifRes['numberMatchingCode'] ??
            notifRes['number_matching_code'] ??
            notifRes['data']?['numberMatchingCode'] ??
            notifRes['data']?['number_matching_code'];
        if (rawCode != null && rawCode.toString().isNotEmpty) {
          initialNumberMatchingCode = rawCode.toString();
        }
        OneAuth().changeAuthTypeFlow.activatePushFlow(
          sessionToken: _sessionToken,
          customerUniqueKey: widget.user.id,
          preferredAuthenticationType: _currentActiveModelCode ?? currentType,
        );

        if (!mounted) return false;

        final isMatching =
            currentType.contains('NUMBER') || currentType.contains('MATCH');
        final dynamic response = await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (context) => OneAuthChangeAuthTypePushScreen(
              user: widget.user,
              sessionToken: _sessionToken,
              preferredAuthenticationType: _currentActiveModelCode ?? currentType,
              type: isMatching ? PushSetupType.matching : PushSetupType.approval,
              initialNumberMatchingCode: initialNumberMatchingCode,
              isVerification: true,
              onComplete: (res) {
                if (Navigator.canPop(context)) {
                  Navigator.pop(context, res);
                }
              },
            ),
          ),
        );

        if (response == null || response == false || response == 'false') {
          return false;
        }

        final res = await OneAuth().verifyAuthTypeChange(
          sessionToken: _sessionToken ?? '',
          customerUniqueKey: widget.user.id,
          userResponse: response.toString(),
        );
        if (res['sessionToken'] != null && res['sessionToken'] is String) {
          _sessionToken = res['sessionToken'] as String;
        }
        final verified = _isVerifyResponseSuccessful(res);
        if (!verified && mounted) {
          OneAuthSnackBar.show(
            context,
            message: res['message']?.toString() ?? 'Push verification failed.',
            isError: true,
          );
        }
        return verified;
      } finally {
        OneAuth().changeAuthTypeFlow.deactivatePushFlow();
      }
    } else {
      final res = await OneAuth().verifyAuthTypeChange(
        sessionToken: _sessionToken ?? '',
        customerUniqueKey: widget.user.id,
      );
      if (res['sessionToken'] != null && res['sessionToken'] is String) {
        _sessionToken = res['sessionToken'] as String;
      }
      return _isVerifyResponseSuccessful(res);
    }
  }

  /// PIN Verification Modal Bottom Sheet Prompt (for verifying current PIN in Step 2)
  Future<String?> _promptPinModal({
    required String title,
    required String subtitle,
  }) {
    return showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: OneAuthTheme.getBackgroundColor(context),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => _PinVerifyModalSheet(
        title: title,
        subtitle: subtitle,
      ),
    );
  }



  /// Confirmation of New Authentication Type
  Future<void> _confirmNewAuthType() async {
    final targetType = _selectedModelCode!.toUpperCase();
    final isPushFlow = targetType.contains('PUSH') ||
        targetType.contains('NUMBER') ||
        targetType.contains('MATCH');

    try {
      String? pinCode;
      String? totpCode;
      String? userResponse;
      String? serverTotpSecret;
      String? initialNumberMatchingCode;

      // Mark Change Auth Type push flow active BEFORE calling /choose_type so any
      // FCM push triggered immediately by the server routes strictly to this flow.
      if (isPushFlow) {
        OneAuth().changeAuthTypeFlow.clearLatestChallengeData();
        OneAuth().changeAuthTypeFlow.activatePushFlow(
          sessionToken: _sessionToken,
          customerUniqueKey: widget.user.id,
          preferredAuthenticationType: _selectedModelCode,
        );
      }

      // Step 1: Call choose_type API for the selected new authentication type
      try {
        debugPrint('OneAuth Step 2a: Calling /choose_type for $targetType...');
        final chooseRes = await OneAuth().chooseAuthType(
          sessionToken: _sessionToken ?? '',
          customerUniqueKey: widget.user.id,
          newAuthenticationType: _selectedModelCode!,
        );
        if (chooseRes['sessionToken'] != null && chooseRes['sessionToken'] is String) {
          _sessionToken = chooseRes['sessionToken'] as String;
        }
        serverTotpSecret = chooseRes['totpSecret'] ??
            chooseRes['totp_secret'] ??
            chooseRes['data']?['totpSecret'];
        final rawCode = chooseRes['numberMatchingCode'] ??
            chooseRes['number_matching_code'] ??
            chooseRes['data']?['numberMatchingCode'] ??
            chooseRes['data']?['number_matching_code'];
        if (rawCode != null && rawCode.toString().isNotEmpty) {
          initialNumberMatchingCode = rawCode.toString();
        }
        if (isPushFlow) {
          OneAuth().changeAuthTypeFlow.activatePushFlow(
            sessionToken: _sessionToken,
            customerUniqueKey: widget.user.id,
            preferredAuthenticationType: _selectedModelCode,
          );
        }
      } catch (e) {
        debugPrint('OneAuth: choose_type note: $e');
      }

      // Step 2: Collect new credential / activation response
      if (targetType == 'PIN') {
        pinCode = await _promptPinSetupModal(
          title: 'Set up your PIN',
          subtitle: 'Create a 4 Digit pin',
        );
        if (pinCode == null || pinCode.isEmpty) return;
      } else if (targetType == 'TOTP') {
        debugPrint('OneAuth Step 2c: Passing sessionToken $_sessionToken to OneAuthTotpSetupScreen for TOTP setup');
        if (!mounted) return;
        final String? totp = await Navigator.push<String>(
          context,
          MaterialPageRoute(
            builder: (context) => OneAuthTotpSetupScreen(
              user: widget.user,
              sessionToken: _sessionToken,
              totpSecret: serverTotpSecret,
              title: 'Set Up TOTP Authenticator',
              subtitle: 'Enter the 6-digit TOTP code from your authenticator app to activate TOTP.',
              onCompleteCode: (code) {
                if (Navigator.canPop(context)) {
                  Navigator.pop(context, code);
                }
              },
            ),
          ),
        );
        if (totp == null || totp.isEmpty) return;
        totpCode = totp;
      } else if (targetType == 'BIOMETRIC') {
        final authenticated = await _localAuth.authenticate(
          localizedReason: 'Please authenticate to activate biometric verification for OneAuth',
          options: const AuthenticationOptions(stickyAuth: true, biometricOnly: true),
        );
        if (!authenticated) {
          if (mounted) {
            OneAuthSnackBar.show(
              context,
              message: 'Biometric authentication cancelled.',
              isError: true,
            );
          }
          return;
        }
        userResponse = 'true';
      } else if (isPushFlow) {
        if (!mounted) return;

        final isMatching = targetType.contains('NUMBER') || targetType.contains('MATCH');
        final dynamic response = await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (context) => OneAuthChangeAuthTypePushScreen(
              user: widget.user,
              sessionToken: _sessionToken,
              preferredAuthenticationType: _selectedModelCode!,
              type: isMatching ? PushSetupType.matching : PushSetupType.approval,
              initialNumberMatchingCode: initialNumberMatchingCode,
              onComplete: (res) {
                if (Navigator.canPop(context)) {
                  Navigator.pop(context, res);
                }
              },
            ),
          ),
        );

        if (response == null || response == false || response == 'false') return;
        userResponse = response.toString();
      }

      // Step 3: Call change_confirm API
      debugPrint('OneAuth Step 2d: Calling /change_confirm for $targetType...');

      final res = await OneAuth().confirmAuthTypeChange(
        sessionToken: _sessionToken ?? '',
        customerUniqueKey: widget.user.id,
        preferredAuthenticationType: _selectedModelCode!,
        pinCode: pinCode,
        totpCode: totpCode,
        userResponse: userResponse,
      );

      if (_isAuthTypeChangeResponseFailure(res)) {
        if (mounted) {
          OneAuthSnackBar.show(
            context,
            message: formatApiErrorMessage(
              res,
              'Authentication type change verification failed.',
            ),
            isError: true,
          );
        }
        return;
      }

      if (mounted) {
        final displayName = _getDisplayNameForCode(_selectedModelCode!);
        final rawMsg = res['message'] ?? 'Authentication type updated to $displayName successfully!';
        final successMsg = _formatSuccessMessage(rawMsg, _selectedModelCode!);
        _notifyComplete(successMsg);
      }
    } catch (e) {
      debugPrint('OneAuth: Error in _confirmNewAuthType: $e');
      if (mounted) {
        final errorMsg = e is OneAuthException
            ? e.message
            : e is PlatformException
                ? formatBiometricErrorMessage(e)
                : 'Failed to confirm authentication type: $e';
        OneAuthSnackBar.show(context, message: errorMsg, isError: true);
      }
    } finally {
      if (isPushFlow) {
        OneAuth().changeAuthTypeFlow.deactivatePushFlow();
      }
    }
  }



  /// PIN Setup Bottom Sheet Prompt (with Pin and Confirm Pin fields)
  Future<String?> _promptPinSetupModal({
    required String title,
    required String subtitle,
  }) {
    return showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: OneAuthTheme.getBackgroundColor(context),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => _PinSetupModalSheet(
        title: title,
        subtitle: subtitle,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = OneAuthTheme.isDarkMode(context);

    return Scaffold(
      backgroundColor: OneAuthTheme.getBackgroundColor(context),
      appBar: const OneAuthAppBar(title: 'Change Auth Type'),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : OneAuthResponsiveBody(
              footer: OneAuthPrimaryButton(
                label: _isSubmitting ? 'Updating...' : 'Update Auth Type',
                onPressed: (_selectedModelCode == null || _isSubmitting)
                    ? null
                    : _handleUpdateAuthType,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Select Preferred Auth Type',
                    style: OneAuthTheme.headingStyle(context),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    _initiateMessage ??
                        'Choose how you want to authorize your banking transactions and sensitive operations with OneAuth.',
                    style: OneAuthTheme.subHeadingStyle(context),
                  ),
                  const SizedBox(height: 24),
                  RadioGroup<String>(
                    groupValue: _selectedModelCode,
                    onChanged: (val) {
                      if (val != null) {
                        setState(() => _selectedModelCode = val);
                      }
                    },
                    child: Column(
                      children: _authTypes
                          .map((model) => _buildModelOption(model, isDark))
                          .toList(),
                    ),
                  ),
                ],
              ),
            ),
    );
  }

  Widget _buildModelOption(AuthenticationType model, bool isDark) {
    final isSelected = _selectedModelCode == model.code;
    final isCurrentActive = _currentActiveModelCode == model.code;
    final iconData = _getIconForCode(model.code);

    return GestureDetector(
      onTap: () => setState(() => _selectedModelCode = model.code),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        margin: const EdgeInsets.only(bottom: 14),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: isDark
              ? (isSelected ? Colors.blueAccent.withValues(alpha: 0.15) : Colors.white.withValues(alpha: 0.04))
              : (isSelected ? const Color(0xFFF0F7FF) : Colors.white),
          border: Border.all(
            color: isSelected
                ? OneAuthColors.secondaryBlue
                : (isDark ? Colors.grey[800]! : Colors.grey[300]!),
            width: isSelected ? 2 : 1,
          ),
          borderRadius: BorderRadius.circular(12),
          boxShadow: [
            if (!isDark)
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.03),
                blurRadius: 8,
                offset: const Offset(0, 2),
              ),
          ],
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: isSelected
                    ? OneAuthColors.primaryBlue
                    : (isDark ? Colors.grey[800] : Colors.grey[100]),
                shape: BoxShape.circle,
              ),
              child: Icon(
                iconData,
                color: isSelected
                    ? Colors.white
                    : (isDark ? Colors.grey[300] : OneAuthColors.primaryBlue),
                size: 24,
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          model.name,
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                            color: OneAuthTheme.getPrimaryTextColor(context),
                          ),
                        ),
                      ),
                      if (isCurrentActive)
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                          decoration: BoxDecoration(
                            color: Colors.green.withValues(alpha: 0.15),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: Colors.green, width: 1),
                          ),
                          child: const Text(
                            'Active',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                              color: Colors.green,
                            ),
                          ),
                        ),
                    ],
                  ),
                  if (model.description.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      model.description,
                      style: TextStyle(
                        fontSize: 13,
                        color: OneAuthTheme.getSecondaryTextColor(context),
                        height: 1.3,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 12),
            Radio<String>(
              value: model.code,
              activeColor: OneAuthColors.secondaryBlue,
            ),
          ],
        ),
      ),
    );
  }
}

class _PinVerifyModalSheet extends StatefulWidget {
  final String title;
  final String subtitle;

  const _PinVerifyModalSheet({
    required this.title,
    required this.subtitle,
  });

  @override
  State<_PinVerifyModalSheet> createState() => _PinVerifyModalSheetState();
}

class _PinVerifyModalSheetState extends State<_PinVerifyModalSheet> {
  late final List<TextEditingController> _controllers;
  late final List<FocusNode> _focusNodes;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _controllers = List.generate(4, (_) => TextEditingController());
    _focusNodes = List.generate(4, (_) => FocusNode());
  }

  @override
  void dispose() {
    for (final c in _controllers) {
      c.dispose();
    }
    for (final n in _focusNodes) {
      n.dispose();
    }
    super.dispose();
  }

  void _handleSubmit() {
    final pin = _controllers.map((c) => c.text).join();
    if (pin.length < 4) {
      setState(() => _errorMessage = 'Please enter your 4-digit current PIN.');
      return;
    }
    Navigator.pop(context, pin);
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: EdgeInsets.only(
          left: 24,
          right: 24,
          top: 24,
          bottom: MediaQuery.of(context).viewInsets.bottom + 24,
        ),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.grey[400],
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                const SizedBox(height: 20),
                Text(widget.title, style: OneAuthTheme.headingStyle(context)),
                const SizedBox(height: 8),
                Text(
                  widget.subtitle,
                  textAlign: TextAlign.center,
                  style: OneAuthTheme.subHeadingStyle(context),
                ),
                const SizedBox(height: 28),
                OneAuthPinInput(
                  length: 4,
                  controllers: _controllers,
                  focusNodes: _focusNodes,
                  onChanged: (_) {
                    if (_errorMessage != null) {
                      setState(() => _errorMessage = null);
                    }
                  },
                ),
                if (_errorMessage != null) ...[
                  const SizedBox(height: 16),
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
                const SizedBox(height: 32),
                OneAuthPrimaryButton(
                  label: 'Confirm',
                  onPressed: _handleSubmit,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _PinSetupModalSheet extends StatefulWidget {
  final String title;
  final String subtitle;

  const _PinSetupModalSheet({
    required this.title,
    required this.subtitle,
  });

  @override
  State<_PinSetupModalSheet> createState() => _PinSetupModalSheetState();
}

class _PinSetupModalSheetState extends State<_PinSetupModalSheet> {
  late final List<TextEditingController> _pinControllers;
  late final List<TextEditingController> _confirmPinControllers;
  late final List<FocusNode> _pinFocusNodes;
  late final List<FocusNode> _confirmPinFocusNodes;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _pinControllers = List.generate(4, (_) => TextEditingController());
    _confirmPinControllers = List.generate(4, (_) => TextEditingController());
    _pinFocusNodes = List.generate(4, (_) => FocusNode());
    _confirmPinFocusNodes = List.generate(4, (_) => FocusNode());
  }

  @override
  void dispose() {
    for (final c in _pinControllers) {
      c.dispose();
    }
    for (final c in _confirmPinControllers) {
      c.dispose();
    }
    for (final n in _pinFocusNodes) {
      n.dispose();
    }
    for (final n in _confirmPinFocusNodes) {
      n.dispose();
    }
    super.dispose();
  }

  void _handleSubmit() {
    final pin = _pinControllers.map((c) => c.text).join();
    final confirmPin = _confirmPinControllers.map((c) => c.text).join();

    if (pin.length < 4 || confirmPin.length < 4) {
      setState(() {
        _errorMessage = 'Please enter a 4-digit PIN in both sections.';
      });
      return;
    }

    if (pin != confirmPin) {
      setState(() {
        _errorMessage = 'PINs do not match. Please try again.';
        for (final c in _confirmPinControllers) {
          c.clear();
        }
      });
      _confirmPinFocusNodes[0].requestFocus();
      return;
    }

    Navigator.pop(context, pin);
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: EdgeInsets.only(
          left: 24,
          right: 24,
          top: 24,
          bottom: MediaQuery.of(context).viewInsets.bottom + 24,
        ),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.grey[400],
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                const SizedBox(height: 20),
                Text(widget.title, style: OneAuthTheme.headingStyle(context)),
                const SizedBox(height: 8),
                Text(
                  widget.subtitle,
                  textAlign: TextAlign.center,
                  style: OneAuthTheme.subHeadingStyle(context),
                ),
                const SizedBox(height: 28),
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    'Pin',
                    style: TextStyle(
                      fontSize: 16,
                      color: OneAuthTheme.getPrimaryTextColor(context),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                OneAuthPinInput(
                  length: 4,
                  controllers: _pinControllers,
                  focusNodes: _pinFocusNodes,
                  onChanged: (_) {
                    if (_errorMessage != null) {
                      setState(() => _errorMessage = null);
                    }
                  },
                  onFieldSubmitted: (_, index) {
                    if (index == 3) {
                      _confirmPinFocusNodes[0].requestFocus();
                    }
                  },
                ),
                const SizedBox(height: 24),
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    'Confirm Pin',
                    style: TextStyle(
                      fontSize: 16,
                      color: OneAuthTheme.getPrimaryTextColor(context),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                OneAuthPinInput(
                  length: 4,
                  controllers: _confirmPinControllers,
                  focusNodes: _confirmPinFocusNodes,
                  onChanged: (_) {
                    if (_errorMessage != null) {
                      setState(() => _errorMessage = null);
                    }
                  },
                ),
                if (_errorMessage != null) ...[
                  const SizedBox(height: 16),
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
                const SizedBox(height: 32),
                OneAuthPrimaryButton(
                  label: 'Continue',
                  onPressed: _handleSubmit,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
