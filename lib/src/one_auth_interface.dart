import 'package:flutter/widgets.dart';
import 'package:dio/dio.dart';

import '../one_auth.dart';

abstract class OneAuthInterface {
  Future<void> initialize({
    String? clientSecret,
    String? baseUrl,
    String? bankId,
    FirebaseOptions? firebaseOptions,
    GlobalKey<NavigatorState>? navigatorKey,
  });

  /// Optional global NavigatorKey allowing OneAuth to present Push Approval screens automatically.
  GlobalKey<NavigatorState>? get navigatorKey;

  /// Dedicated orchestrator for the Device Enrollment flow (`startEnrollmentFlow`).
  OneAuthEnrollmentFlow get enrollmentFlow;

  /// Dedicated orchestrator for the Change Auth Type flow (`startChangeAuthTypeFlow`).
  OneAuthChangeAuthTypeFlow get changeAuthTypeFlow;

  /// Dedicated orchestrator for the Transaction Verification flow (`verifyTransaction`).
  OneAuthTransactionVerificationFlow get transactionVerificationFlow;

  /// Unified stream of incoming push notification challenge payloads across all flows.
  Stream<Map<String, dynamic>> get onPushChallengeReceived;

  /// Stream of push challenge payloads routed strictly to Enrollment.
  Stream<Map<String, dynamic>> get onEnrollmentChallengeReceived;

  /// Stream of push challenge payloads routed strictly to Change Auth Type.
  Stream<Map<String, dynamic>> get onChangeAuthTypeChallengeReceived;

  /// Stream of push challenge payloads routed strictly to Transaction Verification.
  Stream<Map<String, dynamic>> get onTransactionChallengeReceived;

  /// Requests runtime notification permission for push notifications.
  Future<void> requestNotificationPermission();

  /// Ensures notification permission is granted, showing a settings prompt dialog if revoked or permanently denied.
  Future<bool> ensureNotificationPermission([BuildContext? context]);

  /// Emits a challenge payload to listening UI components, optionally targeting a specific [flowType].
  void notifyChallengeReceived(
    Map<String, dynamic> data, {
    OneAuthPushFlowType? flowType,
  });

  /// Retrieves the stored enrollment sessionToken if fetched during enrollment.
  String? get sessionToken;

  /// Retrieves the stored enrollment nonceBase64 if fetched during enrollment.
  String? get nonceBase64;

  /// Retrieves the most recent push challenge payload received across any flow.
  Map<String, dynamic>? get latestPushChallengeData;

  /// Retrieves the most recent push challenge payload for Enrollment.
  Map<String, dynamic>? get latestEnrollmentChallengeData;

  /// Retrieves the most recent push challenge payload for Change Auth Type.
  Map<String, dynamic>? get latestChangeAuthTypeChallengeData;

  /// Retrieves the most recent push challenge payload for Transaction Verification.
  Map<String, dynamic>? get latestTransactionChallengeData;

  /// Syncs the active FCM token with the backend.
  Future<void> syncFcmToken();

  /// Retrieves and securely stores the active FCM device token.
  Future<String?> getFcmToken();

  /// Retrieves stored FCM token or fetches a fresh one and persists it securely.
  Future<String?> getOrCreateFcmToken();

  /// Retrieves the stored FCM token from secure storage.
  Future<String?> getStoredFcmToken();

  /// Persists certificate, serial, authenticatorUserId, and tokens returned after API success.
  Future<void> persistEnrollmentResult(Map<String, dynamic> responseData);

  /// Fetches an enrollment nonce for the current user.
  Future<Map<String, dynamic>> getEnrollmentNonce([String? userId]);

  /// Orchestrates the full enrollment flow.
  Future<Map<String, dynamic>> enroll(OneAuthUser user);

  /// Submits the CSR with attestation and customer info.
  Future<Map<String, dynamic>> submitCsr(OneAuthUser user, {String? sessionToken, String? nonceBase64});

  /// The authenticated Dio client that automatically includes Authorization tokens.
  Dio get dio;

  /// Sets the TOTP secret for the current session/user.
  Future<void> setTotpSecret(String userId, String secret);

  /// Retrieves the TOTP secret from secure storage.
  Future<String?> getTotpSecret([String? userId]);

  /// Retrieves the issued certificate PEM.
  Future<String?> getCertificate();

  /// Retrieves the stored CSR PEM.
  Future<String?> getCsrPem();

  /// Sets the user-level authentication token.
  void setUserToken(String? token);

  /// Sets the authenticator user ID to be included in all requests.
  void setAuthenticatorUserId(String? id);

  /// Clears active session tokens, authenticator user ID, and temporary session state.
  void clearSession();

  /// Stream to listen for client authentication status changes.
  Stream<bool> get onClientStatusChanged;

  /// Submits a transaction signature.
  Future<Map<String, dynamic>> submitTransactionSignature({
    required String txnId,
    required String txnHash,
    required String pin,
    String? authType,
    String? selectedNumberMatchingCode,
    String? userResponse,
    Map<String, dynamic>? transactionRequest,
  });

  /// Checks the enrollment status of the device, optionally validating against [userId].
  Future<Map<String, dynamic>> checkEnrollmentStatus([String? userId]);

  /// Verifies selected number matching code, push, or biometric setup during enrollment.
  Future<Map<String, dynamic>> verifyNumberMatching({
    String? selectedNumber,
    String? messageId,
    String? preferredAuthenticationType,
    String? userResponse,
    String? sessionToken,
  });

  /// Launches the appropriate verification screen for a given authentication type.
  Future<bool?> verifyTransaction(
    BuildContext context, {
    required String txnId,
    required String txnHash,
    required String authType,
    String? token,
    Map<String, dynamic>? transactionRequest,
  });

  /// Retrieves the current device security and integrity state snapshot.
  Future<Map<String, dynamic>> getDeviceIntegrity();

  /// Launches the multi-step enrollment setup UI flow for a user.
  Future<void> startEnrollmentFlow(
    BuildContext context, {
    required OneAuthUser user,
    String? token,
    VoidCallback? onSuccess,
  });

  /// Launches the Change Authentication Type flow.
  Future<void> startChangeAuthTypeFlow(
    BuildContext context, {
    required OneAuthUser user,
    String? token,
    VoidCallback? onSuccess,
  });

  /// Initiates the authentication type change session.
  Future<Map<String, dynamic>> initiateAuthTypeChange(String customerUniqueKey);

  /// Verifies the current authentication type credentials.
  Future<Map<String, dynamic>> verifyAuthTypeChange({
    required String sessionToken,
    required String customerUniqueKey,
    String? pinCode,
    String? totpCode,
    dynamic userResponse,
  });

  /// Confirms and completes the preferred authentication type change.
  Future<Map<String, dynamic>> confirmAuthTypeChange({
    required String sessionToken,
    required String customerUniqueKey,
    required String preferredAuthenticationType,
    String? pinCode,
    String? totpCode,
    dynamic userResponse,
  });

  /// Sends a push notification for auth type change.
  Future<Map<String, dynamic>> sendAuthTypeNotification({
    required String sessionToken,
    required String customerUniqueKey,
  });

  /// Selects the new authentication type for the active session.
  Future<Map<String, dynamic>> chooseAuthType({
    required String sessionToken,
    required String customerUniqueKey,
    required String newAuthenticationType,
  });
}


