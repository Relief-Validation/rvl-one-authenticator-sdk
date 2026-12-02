import 'dart:async';
import 'dart:convert';
import 'dart:developer' as developer;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:package_info_plus/package_info_plus.dart' as pkg;
import 'package:device_info_plus/device_info_plus.dart';
import 'package:dio/dio.dart';
import 'dart:io';
import 'package:permission_handler/permission_handler.dart';
import 'package:flutter/material.dart';
import 'package:firebase_core/firebase_core.dart';
import 'one_auth_interface.dart';
import 'models/user.dart';
import 'api/dio_client.dart';
import 'core/env.dart';
import 'core/exceptions.dart';
import 'core/csr_manager.dart';
import 'core/push_flow_type.dart';
import 'core/push_manager.dart';
import 'core/secure_id_manager.dart';
import 'core/security_service.dart';
import 'core/transaction_hash_service.dart';
import 'flows/flows.dart';
import 'package:freerasp/freerasp.dart';

class OneAuth implements OneAuthInterface {
  static final OneAuth _instance = OneAuth._internal();

  factory OneAuth() => _instance;

  OneAuth._internal();

  static const _cryptoChannel = MethodChannel('com.example.one_auth/crypto');

  final FlutterSecureStorage _secureStorage = const FlutterSecureStorage();
  late final OneAuthCsrManager _csrManager = OneAuthCsrManager(secureStorage: _secureStorage);
  String? _clientSecret;
  String? _baseUrl;
  // String? _bankId;
  String? _clientToken;
  String? _userToken;
  String? _sessionToken;
  String? _nonceBase64;
  String? _authenticatorUserId;
  Map<String, dynamic>? _pendingEnrollmentData;
  Map<String, dynamic>? _lastTransactionRequest;
  DioClient? _dioClient;

  DioClient get dioClient {
    _dioClient ??= DioClient(
      baseUrl: _baseUrl ?? Env.baseUrl,
      apiKey: _clientSecret,
      getClientToken: () async => _clientToken,
      getUserToken: () async => _userToken,
      getAuthenticatorUserId: () async => _authenticatorUserId,
      onSecurityCheck: _ensureSecurity,
      onRefreshToken: _refreshToken,
      onSessionExpired: _handleSessionExpired,
    );
    return _dioClient!;
  }

  final OneAuthPushManager _pushManager = OneAuthPushManager();
  late final OneAuthEnrollmentFlow _enrollmentFlow = OneAuthEnrollmentFlow(this);
  late final OneAuthChangeAuthTypeFlow _changeAuthTypeFlow = OneAuthChangeAuthTypeFlow(this);
  late final OneAuthTransactionVerificationFlow _transactionVerificationFlow =
      OneAuthTransactionVerificationFlow(this);
  GlobalKey<NavigatorState>? _navigatorKey;

  bool _isInitialized = false;
  bool _isFreeRASPStarted = false;
  DateTime? _lastSecurityCheck;

  final StreamController<bool> _clientStatusController =
      StreamController<bool>.broadcast();

  @override
  Dio get dio => dioClient.dio;

  @override
  GlobalKey<NavigatorState>? get navigatorKey => _navigatorKey;

  @override
  OneAuthEnrollmentFlow get enrollmentFlow => _enrollmentFlow;

  @override
  OneAuthChangeAuthTypeFlow get changeAuthTypeFlow => _changeAuthTypeFlow;

  @override
  OneAuthTransactionVerificationFlow get transactionVerificationFlow =>
      _transactionVerificationFlow;

  @override
  Stream<Map<String, dynamic>> get onPushChallengeReceived =>
      _pushManager.onPushChallengeReceived;

  @override
  Stream<Map<String, dynamic>> get onEnrollmentChallengeReceived =>
      _pushManager.onEnrollmentChallengeReceived;

  @override
  Stream<Map<String, dynamic>> get onChangeAuthTypeChallengeReceived =>
      _pushManager.onChangeAuthTypeChallengeReceived;

  @override
  Stream<Map<String, dynamic>> get onTransactionChallengeReceived =>
      _pushManager.onTransactionChallengeReceived;

  @override
  Future<void> requestNotificationPermission() async {
    await Permission.notification.request();
    await _pushManager.requestNotificationPermission();
  }

  @override
  Future<bool> ensureNotificationPermission([BuildContext? context]) async {
    final status = await Permission.notification.status;
    if (status.isGranted) {
      await _pushManager.requestNotificationPermission();
      return true;
    }

    if (status.isPermanentlyDenied) {
      if (context != null && context.mounted) {
        final bool? openSettings = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Notifications Required'),
            content: const Text(
              'Push notification permissions are required to receive transaction approvals and security alerts. Please enable notifications in App Settings.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Cancel'),
              ),
              ElevatedButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Open Settings'),
              ),
            ],
          ),
        );

        if (openSettings == true) {
          await openAppSettings();
        }
      } else {
        await openAppSettings();
      }
      return false;
    }

    // Attempt requesting via OS popup
    final reqRes = await Permission.notification.request();
    if (reqRes.isGranted) {
      await _pushManager.requestNotificationPermission();
      return true;
    }

    if (reqRes.isPermanentlyDenied && context != null && context.mounted) {
      final bool? openSettings = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Notifications Required'),
          content: const Text(
            'Push notification permissions are required to receive transaction authorizations. Please enable notifications in App Settings.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Open Settings'),
            ),
          ],
        ),
      );

      if (openSettings == true) {
        await openAppSettings();
      }
    }

    return false;
  }

  @override
  void notifyChallengeReceived(
    Map<String, dynamic> data, {
    OneAuthPushFlowType? flowType,
  }) =>
      _pushManager.notifyChallengeReceived(data, flowType: flowType);

  /// Currently active push flow type, if an interactive push screen is open.
  OneAuthPushFlowType? get activePushFlow => _pushManager.activeFlow;

  /// Currently active push flow metadata context, if any.
  OneAuthActivePushFlowContext? get activePushFlowContext =>
      _pushManager.activeFlowContext;

  /// Whether a Change Auth Type UI screen is currently subscribed to push events.
  bool get hasChangeAuthTypePushListeners => _pushManager.hasChangeAuthTypeListeners;

  /// Marks an interactive push flow as active so incoming push events route to it cleanly.
  void setActivePushFlow(
    OneAuthPushFlowType flowType, {
    String? sessionToken,
    String? customerUniqueKey,
    String? preferredAuthenticationType,
    String? txnId,
  }) =>
      _pushManager.setActiveFlow(
        flowType,
        sessionToken: sessionToken,
        customerUniqueKey: customerUniqueKey,
        preferredAuthenticationType: preferredAuthenticationType,
        txnId: txnId,
      );

  /// Clears active push flow tracking.
  void clearActivePushFlow([OneAuthPushFlowType? expectedFlow]) =>
      _pushManager.clearActiveFlow(expectedFlow);

  /// Clears cached push challenge payload for a specific flow or all flows.
  void clearLatestChallengeData([OneAuthPushFlowType? flowType]) =>
      _pushManager.clearLatestChallengeData(flowType);

  /// Ensures SDK initialization and optional user token setup for any flow module.
  Future<void> ensureInitializedForFlow({String? token}) async {
    if (!_isInitialized) {
      await initialize();
    }
    if (token != null && token.isNotEmpty) {
      setUserToken(token);
    }
  }

  /// Stores the most recent transaction request payload for transaction signing.
  void setLastTransactionRequest(Map<String, dynamic> transactionRequest) {
    _lastTransactionRequest = transactionRequest;
  }

  /// Returns true when local enrollment certificate data has been persisted.
  Future<bool> hasPersistedEnrollment() async {
    final certSerial = await _secureStorage.read(key: 'certificate_serial');
    final issuedCert = await _secureStorage.read(key: 'issued_certificate');
    return (certSerial != null && certSerial.isNotEmpty) ||
        (issuedCert != null && issuedCert.isNotEmpty);
  }

  /// Clears any unverified pending enrollment data from memory and secure storage.
  Future<void> clearPendingEnrollment() async {
    _pendingEnrollmentData = null;
    await _secureStorage.delete(key: 'pending_enrollment_data');
  }

  bool _hasCertificateMaterial(Map<String, dynamic> responseData) {
    final nested = responseData['data'] is Map
        ? Map<String, dynamic>.from(responseData['data'] as Map)
        : null;
    final data = nested ?? responseData;
    final issuedCert = data['certificatePem'] ?? data['certificate_pem'];
    final certSerial = data['certificateSerial'] ?? data['certificate_serial'];
    return (issuedCert != null && issuedCert.toString().isNotEmpty) ||
        (certSerial != null && certSerial.toString().isNotEmpty);
  }

  bool _isEnrollmentResponseFailure(Map<String, dynamic> responseData) {
    final nested = responseData['data'] is Map
        ? Map<String, dynamic>.from(responseData['data'] as Map)
        : null;
    final effective = nested ?? responseData;

    if (responseData['success'] == false ||
        responseData['verified'] == false ||
        responseData['enrolled'] == false ||
        responseData['valid'] == false ||
        effective['success'] == false ||
        effective['verified'] == false ||
        effective['enrolled'] == false ||
        effective['valid'] == false) {
      return true;
    }

    final rawStatus =
        (responseData['status'] ?? effective['status'])?.toString().trim().toUpperCase();
    return rawStatus == 'FAILED' ||
        rawStatus == 'DECLINED' ||
        rawStatus == 'DENIED' ||
        rawStatus == 'REJECTED' ||
        rawStatus == 'EXPIRED' ||
        rawStatus == 'CANCELLED' ||
        rawStatus == 'CANCELED' ||
        rawStatus == 'ERROR' ||
        rawStatus == 'INVALID';
  }

  @override
  String? get nonceBase64 => _nonceBase64;

  @override
  Map<String, dynamic>? get latestPushChallengeData =>
      _pushManager.latestChallengeData;

  @override
  Map<String, dynamic>? get latestEnrollmentChallengeData =>
      _pushManager.latestEnrollmentChallengeData;

  @override
  Map<String, dynamic>? get latestChangeAuthTypeChallengeData =>
      _pushManager.latestChangeAuthTypeChallengeData;

  @override
  Map<String, dynamic>? get latestTransactionChallengeData =>
      _pushManager.latestTransactionChallengeData;

  @override
  Future<void> syncFcmToken() => _pushManager.syncFcmToken(dioClient);

  @override
  Future<String?> getFcmToken() => _pushManager.getFcmToken();

  @override
  Future<String?> getOrCreateFcmToken() => _pushManager.getFcmToken();

  @override
  Future<String?> getStoredFcmToken() => _pushManager.getStoredFcmToken();

  @override
  void setUserToken(String? token) {
    _userToken = token;
    debugPrint('OneAuth: User Token updated.');
    if (token != null && token.isNotEmpty && _isInitialized) {
      syncFcmToken();
    }
  }

  @override
  void clearSession() {
    _clientToken = null;
    _userToken = null;
    _sessionToken = null;
    _nonceBase64 = null;
    _authenticatorUserId = null;
    _pendingEnrollmentData = null;
    _lastTransactionRequest = null;
    _clientStatusController.add(false);
    debugPrint('OneAuth: Session cleared.');
  }

  @override
  void setAuthenticatorUserId(String? id) async {
    if (id == null || id.isEmpty) return;

    // Check if we already have a valid persistent ID
    final existingId = await _secureStorage.read(key: 'authenticatorUserId');
    if (existingId != null && existingId.isNotEmpty) {
      _authenticatorUserId = existingId;
      debugPrint('OneAuth: Using existing persistent ID: $existingId');
      return;
    }

    _authenticatorUserId = id;
    await _secureStorage.write(key: 'authenticatorUserId', value: id);

    debugPrint('OneAuth: ID Initialized - $id');
  }

  Future<String?> _getOrCreateAuthenticatorId([String? providedId]) async {
    if (_authenticatorUserId != null && providedId == null) return _authenticatorUserId;

    String? id = await _secureStorage.read(key: 'authenticatorUserId');

    if (id == null || id.isEmpty) {
      if (providedId != null && providedId.isNotEmpty) {
        id = providedId;

        _authenticatorUserId = id;
        await _secureStorage.write(key: 'authenticatorUserId', value: id);
        debugPrint('OneAuth: Created persistent ID from provided input: $id');
      } else {
        debugPrint('OneAuth: No ID provided and none found in storage.');
      }
    } else {
      _authenticatorUserId = id;
    }

    return id;
  }

  @override
  Stream<bool> get onClientStatusChanged => _clientStatusController.stream;

  @override
  Future<void> initialize({
    String? clientSecret,
    String? baseUrl,
    String? bankId,
    FirebaseOptions? firebaseOptions,
    GlobalKey<NavigatorState>? navigatorKey,
  }) async {
    if (_isInitialized) {
      debugPrint('OneAuth: SDK already initialized.');
      return;
    }
    debugPrint('OneAuth: Initializing Client SDK...');

    _navigatorKey = navigatorKey;
    _clientSecret = clientSecret;
    _baseUrl = baseUrl ?? Env.baseUrl;
    // _bankId = bankId ?? Env.bankId;

    // Load or Generate the persistent Authenticator User ID once
    await _getOrCreateAuthenticatorId();

    debugPrint('OneAuth: Base URL set to $_baseUrl');
    // debugPrint('OneAuth: Bank ID set to $_bankId');
    debugPrint('OneAuth: Authenticator User ID: $_authenticatorUserId');

    _dioClient = DioClient(
      baseUrl: _baseUrl!,
      apiKey: _clientSecret,
      getClientToken: () async => _clientToken,
      getUserToken: () async => _userToken,
      getAuthenticatorUserId: () async => _authenticatorUserId,
      onSecurityCheck: _ensureSecurity,
      onRefreshToken: _refreshToken,
      onSessionExpired: _handleSessionExpired,
    );

    // Initialize freeRASP for security monitoring
    await _ensureSecurity();

    // Initialize FCM Push Manager internally
    await _pushManager.initialize(
      dioClient: dioClient,
      firebaseOptions: firebaseOptions,
    );

    // Listen strictly for incoming Transaction Verification push challenges to auto-navigate
    _pushManager.onTransactionChallengeReceived.listen((data) {
      _transactionVerificationFlow.handleAutoNavigationForChallenge(data, _navigatorKey);
    });

    _isInitialized = true;
    debugPrint('OneAuth: SDK Initialization Complete.');
  }

  void _handleSessionExpired() {
    debugPrint('OneAuth: Handling session expiration (401)...');
    _clientToken = null;
    _userToken = null;
    _sessionToken = null;
    _clientStatusController.add(false);

    // We could potentially trigger a re-authentication of the client here
    // but usually, it's safer to let the next request trigger it or let the app handle it.
  }

  Future<bool> _refreshToken() async {
    debugPrint('OneAuth: Silent refresh checked.');
    return false;
  }

  Future<void> _ensureSecurity() async {
    // 1. Cooldown check: prevent slamming the system with integrity requests.
    // Reading system properties and settings is expensive and triggers Logcat warnings on some devices.
    if (_lastSecurityCheck != null &&
        DateTime.now().difference(_lastSecurityCheck!) < const Duration(seconds: 10)) {
      return;
    }

    // 2. Initialize freeRASP only once.
    await _initFreeRASP();

    // 3. Check if it is running
    if (!_isFreeRASPStarted) {
      debugPrint('OneAuth: Security monitoring blocked or failed to start. Opening Settings...');
      await openAppSettings();

      throw OneAuthSecurityException(
        'Security monitoring is required for this application. '
        'Please ensure "read the list of installed apps" (or similar device integrity permission) '
        'is allowed in your App Settings.',
      );
    }

    // 4. Perform the actual integrity validation using the existing listener state
    final integrity = await getDeviceIntegrity();
    _validateIntegrity(integrity, 'SDK Operation');

    _lastSecurityCheck = DateTime.now();
  }

  Future<void> _initFreeRASP({bool force = false}) async {
    if (_isFreeRASPStarted && !force) return;

    try {
      final packageInfo = await pkg.PackageInfo.fromPlatform();
      final appPackageId = packageInfo.packageName;

      await SecurityService().initialize(
        packageName: appPackageId,
        androidSigningHashes: [], // SecurityService auto-detects current active signing hash at runtime
        watcherMail: 'security@dginfotech.com',
      );

      _isFreeRASPStarted = SecurityService().isInitialized;
      debugPrint('OneAuth: freeRASP Security Monitoring Started/Verified via SecurityService.');
    } catch (e) {
      _isFreeRASPStarted = false;
      debugPrint('OneAuth: Failed to start/verify freeRASP: $e');
    }
  }



  @override
  Future<void> setTotpSecret(String userId, String secret) async {
    _ensureInitialized();
    debugPrint('OneAuth: Saving TOTP secret for userId $userId: $secret');
    await _secureStorage.write(key: 'totp_secret_$userId', value: secret);
    await _secureStorage.write(key: 'totp_secret', value: secret);
  }

  @override
  Future<String?> getTotpSecret([String? userId]) async {
    _ensureInitialized();
    String? secret;
    if (userId != null && userId.isNotEmpty) {
      secret = await _secureStorage.read(key: 'totp_secret_$userId');
    }
    secret ??= await _secureStorage.read(key: 'totp_secret');
    if (secret == null || secret.isEmpty) {
      final authUserId = await _secureStorage.read(key: 'authenticatorUserId');
      if (authUserId != null && authUserId.isNotEmpty) {
        secret = await _secureStorage.read(key: 'totp_secret_$authUserId');
      }
    }
    return secret;
  }

  @override
  Future<String?> getCertificate() async {
    _ensureInitialized();
    return await _secureStorage.read(key: 'issued_certificate');
  }

  @override
  Future<String?> getCsrPem() async {
    _ensureInitialized();
    return await _csrManager.getCsrPem();
  }

  @override
  Future<Map<String, dynamic>> getEnrollmentNonce([String? userId]) async {
    _ensureInitialized();

    // If a userId is provided, ensure it's persisted as the authenticator ID
    if (userId != null && userId.isNotEmpty) {
      await _getOrCreateAuthenticatorId(userId);
    }

    debugPrint('OneAuth: Fetching enrollment nonce for $_authenticatorUserId...');
    try {
      final response = await dioClient.dio.post(
        '/enrollment/nonce',
        data: {
          'bankId': _authenticatorUserId,
        },
      );

      final data = response.data;
      _sessionToken = data['sessionToken'] ??
          data['data']?['sessionToken'] ??
          data['session_token'];
      _nonceBase64 = data['nonceBase64'] ??
          data['data']?['nonceBase64'] ??
          data['nonce_base64'];

      debugPrint(
          'OneAuth: Enrollment nonce fetched. SessionToken: ${_sessionToken?.substring(0, 5)}...');

      return response.data;
    } on DioException catch (e) {
      final msg = _extractDioErrorMessage(e, 'Failed to fetch enrollment nonce');
      debugPrint('OneAuth: Failed to fetch enrollment nonce: $msg');
      throw OneAuthNetworkException(
        msg,
        statusCode: e.response?.statusCode,
        originalError: e,
      );
    }
  }

  @override
  Future<Map<String, dynamic>> enroll(OneAuthUser user) async {
    _ensureInitialized();
    debugPrint('OneAuth: Starting Enrollment Orchestration...');

    final integrity = await getDeviceIntegrity();
    _validateIntegrity(integrity, 'Enrollment');

    // Step 1: Explicitly fetch a fresh nonce and session
    final nonceData = await getEnrollmentNonce(user.id);
    final freshSessionToken = nonceData['sessionToken'] ?? nonceData['data']?['sessionToken'] ?? nonceData['session_token'];
    final freshNonce = nonceData['nonceBase64'] ?? nonceData['data']?['nonceBase64'] ?? nonceData['nonce_base64'];

    if (freshSessionToken == null || freshNonce == null) {
      throw OneAuthSessionException('Failed to obtain fresh enrollment session');
    }

    // Step 2-4: Pass the fresh data explicitly to submitCsr
    return await submitCsr(user, sessionToken: freshSessionToken, nonceBase64: freshNonce);
  }

  @override
  Future<Map<String, dynamic>> submitCsr(OneAuthUser user, {String? sessionToken, String? nonceBase64}) async {
    debugPrint('OneAuth: Building and submitting CSR...');

    final integrity = await getDeviceIntegrity();
    _validateIntegrity(integrity, 'CSR submission');

    // Fetch a fresh enrollment nonce to guarantee session freshness for CSR submission
    String? effectiveSessionToken = sessionToken;
    String? effectiveNonce = nonceBase64;

    if (effectiveSessionToken == null ||
        effectiveNonce == null ||
        effectiveSessionToken.isEmpty ||
        effectiveNonce.isEmpty) {
      debugPrint('OneAuth: Fetching fresh enrollment nonce...');
      final nonceData = await getEnrollmentNonce(user.id);
      effectiveSessionToken = nonceData['sessionToken'] ??
          nonceData['data']?['sessionToken'] ??
          nonceData['session_token'];
      effectiveNonce = nonceData['nonceBase64'] ??
          nonceData['data']?['nonceBase64'] ??
          nonceData['nonce_base64'];
    }

    if (effectiveSessionToken == null ||
        effectiveNonce == null ||
        effectiveSessionToken.isEmpty ||
        effectiveNonce.isEmpty) {
      throw OneAuthSessionException(
        'No active enrollment session found. Failed to obtain fresh enrollment nonce.',
      );
    }

    try {
      // Ensure we have a persistent formatted ID (Generated if missing)
      final authenticatorUserId = await _getOrCreateAuthenticatorId(user.id);
      final deviceUuid = await OneAuthSecureIdManager.getOrCreateDeviceUuid();
      final appInstanceId = await OneAuthSecureIdManager.getOrCreateAppInstanceId();

      // Validation: Ensure DOB is in YYYY-MM-DD format
      if (user.dob != null && !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(user.dob!)) {
        debugPrint('OneAuth Warning: DOB "${user.dob}" might not match server format YYYY-MM-DD');
      }

      String osVersion = 'Unknown';
      String deviceName = 'Unknown';
      if (Platform.isAndroid) {
        final androidInfo = await DeviceInfoPlugin().androidInfo;
        osVersion =
            'Android ${androidInfo.version.release} / API ${androidInfo.version.sdkInt}';
        final manufacturer = androidInfo.manufacturer;
        final model = androidInfo.model;
        deviceName = model.toLowerCase().startsWith(manufacturer.toLowerCase())
            ? model
            : '$manufacturer $model';
      } else if (Platform.isIOS) {
        final iosInfo = await DeviceInfoPlugin().iosInfo;
        osVersion = 'iOS ${iosInfo.systemVersion}';
        deviceName = iosInfo.name.isNotEmpty ? iosInfo.name : iosInfo.model;
      }

      final csrResult = await _csrManager.generateCsr(
        challenge: effectiveNonce,
        identity: authenticatorUserId ?? '',
        deviceUuid: deviceUuid,
        forceNewKey: true,
      );

      final payload = <String, dynamic>{
        "sessionToken": effectiveSessionToken,
        "customerUniqueKey": authenticatorUserId,
        "deviceUuid": deviceUuid,
        "csrPem": csrResult.csrPem,
        "attestationCertificateChain": csrResult.attestationChain,
        "accountNumber": user.accountNumber,
        "customerName": user.name,
        "nid": user.nid,
        "dob": user.dob,
        "mobile": user.phoneNumber,
        "email": user.email,
        "appInstanceId": appInstanceId,
        "osVersion": osVersion,
        "deviceName": deviceName,
        "preferredAuthenticationType": user.preferredAuthenticationType,
      };

      if (user.preferredAuthenticationType == 'TOTP') {
        payload["totpCode"] = user.totpCode ?? user.pin;
      }
      if (user.preferredAuthenticationType == 'PIN') {
        payload["pinCode"] = user.pin;
      }
      if (user.preferredAuthenticationType == 'NUMBER_MATCHING' ||
          user.preferredAuthenticationType == 'PUSH') {
        final fcmToken = await getOrCreateFcmToken();
        if (fcmToken != null && fcmToken.isNotEmpty) {
          payload["fcmToken"] = fcmToken;
        }
      }

      developer.log('OCSR with payload: $payload', name: 'OneAuth');
      // Log if any value is null
      payload.forEach((key, value) {
        if (value == null) {
          debugPrint('OneAuth Warning: Payload field "$key" is NULL');
        }
      });

      final response = await dioClient.dio.post(
        '/enrollment/csr',
        data: payload,
      );

      developer.log('submitCsr response: ${response.data}', name: 'OneAuth');

      // Clear session after use to ensure freshness on next attempt
      _sessionToken = null;
      _nonceBase64 = null;

      final data = response.data is Map<String, dynamic>
          ? response.data as Map<String, dynamic>
          : (response.data is Map ? Map<String, dynamic>.from(response.data as Map) : <String, dynamic>{});

      if (_isEnrollmentResponseFailure(data)) {
        final msg = _formatApiErrorMessage(data, 'Enrollment failed.');
        debugPrint('OneAuth: CSR response indicated failure: $msg');
        throw OneAuthNetworkException(msg, statusCode: response.statusCode);
      }

      if (effectiveSessionToken.isNotEmpty) {
        data['sessionToken'] ??= effectiveSessionToken;
      }
      await _secureStorage.write(key: 'device_uuid', value: deviceUuid);

      final authType = user.preferredAuthenticationType?.toUpperCase();
      if (authType == 'TOTP' || authType == 'PIN' || authType == 'BIOMETRIC') {
        final rawStatus =
            (data['status'] ?? (data['data'] is Map ? (data['data'] as Map)['status'] : null))
                ?.toString()
                .trim()
                .toUpperCase();
        if (rawStatus == 'PENDING' || !_hasCertificateMaterial(data)) {
          final msg = _formatApiErrorMessage(
            data,
            'Enrollment was not completed. Please try again.',
          );
          debugPrint('OneAuth: Immediate enrollment ($authType) incomplete: $msg');
          throw OneAuthNetworkException(msg, statusCode: response.statusCode);
        }
        await persistEnrollmentResult(data);
        debugPrint('OneAuth: CSR submitted and enrollment persisted for $authType.');
      } else {
        _pendingEnrollmentData = data;
        try {
          await _secureStorage.write(
            key: 'pending_enrollment_data',
            value: jsonEncode(data),
          );
        } catch (e) {
          debugPrint('OneAuth Warning: Failed to save pending_enrollment_data: $e');
        }
        debugPrint('OneAuth: CSR submitted for $authType. Persistence deferred until verification success.');
      }

      return data;
    } on DioException catch (e) {
      final msg = _extractDioErrorMessage(e, 'CSR Submission Failed');
      debugPrint('OneAuth: CSR Submission Failed: $msg');
      throw OneAuthNetworkException(
        msg,
        statusCode: e.response?.statusCode,
        originalError: e,
      );
    }
  }

  @override
  Future<void> persistEnrollmentResult(Map<String, dynamic> responseData) async {
    final data = responseData['data'] is Map<String, dynamic>
        ? responseData['data'] as Map<String, dynamic>
        : responseData;

    final issuedCert = data['certificatePem'] ?? data['certificate_pem'];
    final certificateSerial = data['certificateSerial'] ?? data['certificate_serial'];
    final serverCustomerId = data['authenticatorUserId'] ?? data['authenticator_user_id'];
    final fcmToken = data['fcmToken'] ?? data['fcm_token'];
    final deviceUuid = data['deviceUuid'] ?? data['device_uuid'];

    if (issuedCert != null && issuedCert.toString().isNotEmpty) {
      await _secureStorage.write(key: 'issued_certificate', value: issuedCert.toString());
      debugPrint('OneAuth: Saved issued_certificate to secure storage.');
    }

    if (certificateSerial != null && certificateSerial.toString().isNotEmpty) {
      await _secureStorage.write(key: 'certificate_serial', value: certificateSerial.toString());
      debugPrint('OneAuth: Saved certificate_serial to secure storage.');
    }

    if (serverCustomerId != null && serverCustomerId.toString().isNotEmpty) {
      _authenticatorUserId = serverCustomerId.toString();
      await _secureStorage.write(key: 'authenticatorUserId', value: serverCustomerId.toString());
      debugPrint('OneAuth: Saved authenticatorUserId ($serverCustomerId) to secure storage.');
    }

    if (fcmToken != null && fcmToken.toString().isNotEmpty) {
      await _secureStorage.write(key: 'fcm_token', value: fcmToken.toString());
      debugPrint('OneAuth: Saved fcm_token to secure storage.');
    }

    if (deviceUuid != null && deviceUuid.toString().isNotEmpty) {
      await _secureStorage.write(key: 'device_uuid', value: deviceUuid.toString());
      debugPrint('OneAuth: Saved device_uuid to secure storage.');
    }
  }

  @override
  Future<Map<String, dynamic>> getDeviceIntegrity() async {
    final secState = SecurityService().state;
    return {
      "rootedOrJailbroken": secState.isRooted,
      "emulatorDetected": secState.isEmulator,
      "appTamperDetected": secState.isTampered,
      "hookDetected": secState.isHooked,
      "deviceUntrusted": secState.isUntrusted,
      "vpnActive": secState.isVpnActive,
      "scanActive": SecurityService().isInitialized,
      "attestationToken": null,
    };
  }

  void _validateIntegrity(Map<String, dynamic> integrity, String operation) {
    debugPrint('OneAuth: Validating Device Integrity for $operation...');
    debugPrint('OneAuth: Integrity State: $integrity');

    final List<String> threats = [];

    if (integrity["rootedOrJailbroken"] == true) threats.add('Rooted/Jailbroken');
    if (integrity["emulatorDetected"] == true) threats.add('Emulator');
    if (integrity["appTamperDetected"] == true) threats.add('App Tampering');
    if (integrity["hookDetected"] == true) threats.add('Hooking/Instrumentation');

    if (integrity["deviceUntrusted"] == true) {
      // In development, this is often triggered because the IDE/Debugger is attached.
      if (kDebugMode) {
        debugPrint('OneAuth Warning: Untrusted Environment detected but ignored in kDebugMode.');
      } else {
        threats.add('Untrusted Environment (Debug/Unofficial Store)');
      }
    }

    if (integrity["vpnActive"] == true) threats.add('VPN Active');

    if (threats.isNotEmpty) {
      final message = '$operation blocked due to security threats: ${threats.join(", ")}';
      debugPrint('OneAuth Security Violation: $message');
      throw OneAuthSecurityException(message);
    }

    debugPrint('OneAuth: Device Integrity Validation Passed.');
  }

  void _ensureInitialized() {
    if (!_isInitialized) {
      throw OneAuthValidationException(
        'OneAuth SDK is not initialized. Please call initialize() and wait for it to complete.',
      );
    }
  }

  @override
  Future<Map<String, dynamic>> submitTransactionSignature({
    required String txnId,
    required String txnHash,
    required String pin,
    String? authType,
    String? selectedNumberMatchingCode,
    String? userResponse,
    Map<String, dynamic>? transactionRequest,
  }) async {
    _ensureInitialized();

    final deviceUuid = await _secureStorage.read(key: 'device_uuid');
    final certificateSerial = await _secureStorage.read(key: 'certificate_serial');

    if (deviceUuid == null ||
        deviceUuid.isEmpty ||
        certificateSerial == null ||
        certificateSerial.isEmpty) {
      throw OneAuthValidationException(
        'Device not enrolled. Please complete enrollment first.',
      );
    }

    // Always ensure security before signing
    await _ensureSecurity();

    debugPrint('OneAuth: Signing and submitting transaction $txnId...');

    // Initial check before starting the signing process
    final initialIntegrity = await getDeviceIntegrity();
    _validateIntegrity(initialIntegrity, 'Transaction signing');

    String? signatureBase64;

    if (Platform.isAndroid) {
      try {
        final result = await _cryptoChannel.invokeMethod<String>('signTransactionHash', txnHash);
        if (result != null) {
          signatureBase64 = result;
        }
      } on PlatformException catch (e) {
        debugPrint('OneAuth Native Signing Error: [${e.code}] ${e.message}');
        debugPrint('OneAuth Native Signing Details: ${e.details}');
        throw OneAuthCryptoException(
          'Native signing failed: ${e.message}',
          code: e.code,
          originalError: e,
        );
      } catch (e) {
        debugPrint('OneAuth Unexpected Native Signing Error: $e');
        throw OneAuthCryptoException(
          'Unexpected error during native signing',
          originalError: e,
        );
      }
    }

    if (signatureBase64 == null) {
      throw OneAuthCryptoException('Signature generation not supported or failed on this platform');
    }

    // Final check right before making the network request
    final finalIntegrity = await getDeviceIntegrity();
    _validateIntegrity(finalIntegrity, 'Transaction submission');

    final effectiveTransactionRequest = transactionRequest ?? _lastTransactionRequest;

    final payload = <String, dynamic>{
      "deviceUuid": deviceUuid,
      "certificateSerial": certificateSerial,
      "txnHash": txnHash,
      "signatureBase64": signatureBase64,
      "deviceIntegrity": finalIntegrity,
      if (effectiveTransactionRequest != null)
        "transactionRequest": effectiveTransactionRequest,
    };

    if (authType == 'TOTP' || (authType == null && pin.length == 6)) {
      payload["totpCode"] = pin;
    }
    if (authType == 'PIN' || (authType == null && pin.length == 4)) {
      payload["pinCode"] = pin;
    }
    if (authType == 'NUMBER_MATCHING') {
      payload["numberMatchingCode"] = pin;
    }
    if (userResponse != null && userResponse.isNotEmpty) {
      payload["userResponse"] = userResponse;
    } else if (authType == 'PUSH' || authType == 'BIOMETRIC') {
      payload["userResponse"] = 'true';
    }

    developer.log('submitTransactionSignature request: $payload', name: 'OneAuth');

    String? xSignature;
    if (effectiveTransactionRequest != null) {
      try {
        final req = TransactionChallengeRequest(
          amount: effectiveTransactionRequest['amount'],
          bankTxnId: effectiveTransactionRequest['bankTxnId']?.toString() ?? '',
          customerUniqueKey: effectiveTransactionRequest['customerUniqueKey']?.toString(),
          currency: effectiveTransactionRequest['currency']?.toString() ?? 'BDT',
          fromAccount: effectiveTransactionRequest['fromAccount']?.toString() ?? '',
          toAccount: effectiveTransactionRequest['toAccount']?.toString() ?? '',
        );
        xSignature = TransactionHashService().sha256Hex(req);
      } catch (e) {
        debugPrint('OneAuth: Could not calculate X-SIGNATURE from transactionRequest: $e');
      }
    }
    xSignature ??= txnHash;

    try {
      final response = await dioClient.dio.post(
        '/transactions/$txnId/signature',
        data: payload,
        options: Options(
          headers: {
            if (xSignature.isNotEmpty) 'X-SIGNATURE': xSignature,
          },
        ),
      );
      developer.log('submitTransactionSignature response: ${response.data}', name: 'OneAuth');

      final data = response.data;
      final responseMap = (data is Map<String, dynamic>) ? data : <String, dynamic>{};
      final isDeclined = userResponse == 'false' || userResponse == 'no' || (data != null && data['status'] == 'DECLINED');
      final statusStr = isDeclined ? 'DECLINED' : 'VERIFIED';

      _pushManager.notifyChallengeReceived(
        {
          ...responseMap,
          'status': statusStr,
          'userResponse': userResponse ?? (isDeclined ? 'false' : 'true'),
          'txnId': txnId,
          'authType': authType,
        },
        flowType: OneAuthPushFlowType.transaction,
      );

      if (data != null && data['status'] == 'DECLINED') {
        final reason = data['reason'] ?? 'Transaction Declined';
        debugPrint('OneAuth: Transaction signature declined: $reason');
        throw OneAuthValidationException(reason);
      }

      debugPrint('OneAuth: Transaction signature submitted successfully.');
      return data;
    } on DioException catch (e) {
      final msg = _extractDioErrorMessage(e, 'Transaction signature failed');
      debugPrint('OneAuth: Transaction signature failed: $msg');
      throw OneAuthNetworkException(
        msg,
        statusCode: e.response?.statusCode,
        originalError: e,
      );
    }
  }

  Future<void> _clearLocalEnrollmentData() async {
    debugPrint('OneAuth: Clearing invalid or stale local enrollment data...');
    await _secureStorage.delete(key: 'issued_certificate');
    await _secureStorage.delete(key: 'certificate_serial');
    await _secureStorage.delete(key: 'pending_enrollment_data');
    _pendingEnrollmentData = null;
    await _csrManager.clearCsrData();
  }

  @override
  Future<Map<String, dynamic>> checkEnrollmentStatus([String? userId]) async {
    if (!_isInitialized) {
      try {
        await initialize();
      } catch (_) {
        _isInitialized = true;
      }
    }
    final certificateSerial = await _secureStorage.read(key: 'certificate_serial');

    if (certificateSerial == null || certificateSerial.isEmpty) {
      debugPrint('OneAuth: No certificate serial found locally.');
      return {'valid': false, 'reason': 'CERTIFICATE_NOT_FOUND'};
    }

    final boundUserId = await _secureStorage.read(key: 'authenticatorUserId') ?? _authenticatorUserId;
    if (userId != null && userId.isNotEmpty && boundUserId != null && boundUserId.isNotEmpty && boundUserId != userId) {
      debugPrint('OneAuth: Enrollment user mismatch. Bound user: $boundUserId, requested user: $userId');
      return {'valid': false, 'reason': 'USER_MISMATCH'};
    }

    debugPrint('OneAuth: Checking enrollment status for serial: $certificateSerial');

    try {
      final response = await dioClient.dio.get(
        '/enrollment/status',
        queryParameters: {
          'certificateSerial': certificateSerial,
        },
      );

      final data = response.data;
      debugPrint('OneAuth: Enrollment status check result: $data');
      if (data is Map<String, dynamic> && data['valid'] == false) {
        await _clearLocalEnrollmentData();
      }
      return data;
    } on DioException catch (e) {
      // If it's a 404, we can treat it as not found
      if (e.response?.statusCode == 404) {
        await _clearLocalEnrollmentData();
        return {'valid': false, 'reason': 'CERTIFICATE_NOT_FOUND'};
      }

      final msg = _extractDioErrorMessage(e, 'Failed to check enrollment status');
      debugPrint('OneAuth: Failed to check enrollment status: $msg');
      throw OneAuthNetworkException(
        msg,
        statusCode: e.response?.statusCode,
        originalError: e,
      );
    }
  }

  @override
  Future<Map<String, dynamic>> verifyNumberMatching({
    String? selectedNumber,
    String? messageId,
    String? preferredAuthenticationType,
    String? userResponse,
    String? sessionToken,
  }) async {
    _ensureInitialized();

    final effectiveSessionToken = sessionToken ??
        _sessionToken ??
        _pendingEnrollmentData?['sessionToken'] ??
        _pendingEnrollmentData?['data']?['sessionToken'] ??
        _pendingEnrollmentData?['session_token'];

    String? resolvedToken = effectiveSessionToken;
    if (resolvedToken == null || resolvedToken.isEmpty) {
      final pendingJson = await _secureStorage.read(key: 'pending_enrollment_data');
      if (pendingJson != null && pendingJson.isNotEmpty) {
        try {
          final pendingData = jsonDecode(pendingJson) as Map<String, dynamic>;
          resolvedToken = pendingData['sessionToken'] ??
              pendingData['data']?['sessionToken'] ??
              pendingData['session_token'];
        } catch (e) {
          debugPrint('OneAuth Warning: Failed to parse pending_enrollment_data: $e');
        }
      }
    }

    final deviceUuid = await OneAuthSecureIdManager.getOrCreateDeviceUuid();
    final fcmToken = await getFcmToken();

    final authType = preferredAuthenticationType ?? 'NUMBER_MATCHING';

    final payload = <String, dynamic>{
      "messageId": messageId ?? 'msg_${DateTime.now().millisecondsSinceEpoch}',
      "deviceUuid": deviceUuid,
      "fcmToken": fcmToken,
      "preferredAuthenticationType": authType,
    };

    if (resolvedToken != null && resolvedToken.isNotEmpty) {
      payload["sessionToken"] = resolvedToken;
    }

    if (selectedNumber != null && selectedNumber.isNotEmpty) {
      payload["number"] = selectedNumber;
    }

    if (userResponse != null && userResponse.isNotEmpty) {
      payload["userResponse"] = userResponse;
    } else if (authType == 'PUSH' || authType == 'BIOMETRIC') {
      payload["userResponse"] = 'true';
    }

    debugPrint('OneAuth: Calling /verify with payload: $payload');

    try {
      final response = await dioClient.dio.post(
        '/enrollment/verify',
        data: payload,
        options: await _getDeviceSignatureOptions(resolvedToken),
      );

      debugPrint('OneAuth: /verify response: ${response.data}');

      // Retrieve pending CSR enrollment data if available
      Map<String, dynamic> pendingData = {};
      if (_pendingEnrollmentData != null) {
        pendingData = _pendingEnrollmentData!;
      } else {
        final pendingJson = await _secureStorage.read(key: 'pending_enrollment_data');
        if (pendingJson != null && pendingJson.isNotEmpty) {
          try {
            pendingData = jsonDecode(pendingJson) as Map<String, dynamic>;
          } catch (e) {
            debugPrint('OneAuth Warning: Failed to parse pending_enrollment_data: $e');
          }
        }
      }

      final responseData = response.data is Map<String, dynamic>
          ? response.data as Map<String, dynamic>
          : (response.data is Map ? Map<String, dynamic>.from(response.data as Map) : <String, dynamic>{});

      final isDeclined =
          userResponse?.toLowerCase() == 'false' || userResponse?.toLowerCase() == 'no';

      // Never persist enrollment data if the user declined
      if (isDeclined) {
        _pendingEnrollmentData = null;
        await _secureStorage.delete(key: 'pending_enrollment_data');
        _pushManager.notifyChallengeReceived(
          {
            ...responseData,
            'status': 'DECLINED',
            'userResponse': 'false',
            'messageId': messageId,
            'preferredAuthenticationType': authType,
          },
          flowType: OneAuthPushFlowType.enrollment,
        );
        return responseData;
      }

      final rawStatus = (responseData['status'] ??
              (responseData['data'] is Map ? (responseData['data'] as Map)['status'] : null))
          ?.toString()
          .trim()
          .toUpperCase();

      final dataToPersist = <String, dynamic>{
        ...pendingData,
        ...responseData,
      };

      final isExplicitlySuccess = responseData['verified'] == true ||
          responseData['success'] == true ||
          responseData['enrolled'] == true ||
          rawStatus == 'VERIFIED' ||
          rawStatus == 'ACTIVE' ||
          rawStatus == 'COMPLETED' ||
          rawStatus == 'ENROLLED' ||
          rawStatus == 'SUCCESS' ||
          rawStatus == 'APPROVED';

      if (_isEnrollmentResponseFailure(responseData) ||
          rawStatus == 'PENDING' ||
          (!isExplicitlySuccess && !_hasCertificateMaterial(dataToPersist))) {
        await clearPendingEnrollment();
        final errorMsg = _formatApiErrorMessage(
          responseData,
          'Enrollment verification did not succeed. Please try again.',
        );
        debugPrint('OneAuth: /enrollment/verify did not complete enrollment: $errorMsg');
        _pushManager.notifyChallengeReceived(
          {
            ...responseData,
            'status': 'FAILED',
            'message': errorMsg,
            'messageId': messageId,
            'preferredAuthenticationType': authType,
          },
          flowType: OneAuthPushFlowType.enrollment,
        );
        throw OneAuthNetworkException(errorMsg, statusCode: response.statusCode);
      }

      await persistEnrollmentResult(dataToPersist);
      await clearPendingEnrollment();

      _pushManager.notifyChallengeReceived(
        {
          ...dataToPersist,
          'status': 'VERIFIED',
          '__enrollmentVerified': true,
          'userResponse': userResponse ?? 'true',
          'messageId': messageId,
          'preferredAuthenticationType': authType,
        },
        flowType: OneAuthPushFlowType.enrollment,
      );

      return dataToPersist;
    } on DioException catch (e) {
      await clearPendingEnrollment();
      final msg = _extractDioErrorMessage(e, 'Number matching verification failed');
      debugPrint('OneAuth: /verify failed: $msg');
      throw OneAuthNetworkException(
        msg,
        statusCode: e.response?.statusCode,
        originalError: e,
      );
    }
  }

  @override
  Future<bool?> verifyTransaction(
    BuildContext context, {
    required String txnId,
    required String txnHash,
    required String authType,
    String? token,
    Map<String, dynamic>? transactionRequest,
  }) =>
      _transactionVerificationFlow.start(
        context,
        txnId: txnId,
        txnHash: txnHash,
        authType: authType,
        token: token,
        transactionRequest: transactionRequest,
      );

  @override
  Future<void> startEnrollmentFlow(
    BuildContext context, {
    required OneAuthUser user,
    String? token,
    VoidCallback? onSuccess,
  }) =>
      _enrollmentFlow.start(
        context,
        user: user,
        token: token,
        onSuccess: onSuccess,
      );

  String _normalizePath(String path) {
    final baseUrl = dioClient.dio.options.baseUrl;
    final baseHasApiV1 = baseUrl.endsWith('/api/v1') || baseUrl.endsWith('/api/v1/') || baseUrl.contains('/api/v1/');
    final pathHasApiV1 = path.startsWith('/api/v1');

    if (baseHasApiV1 && pathHasApiV1) {
      return path.substring(7);
    } else if (!baseHasApiV1 && !pathHasApiV1) {
      return '/api/v1$path';
    }
    return path;
  }

  Future<Options> _getDeviceSignatureOptions([String? sessionToken]) async {
    String signature = '';
    final String signTarget = (sessionToken != null && sessionToken.isNotEmpty)
        ? sessionToken
        : (_nonceBase64 != null && _nonceBase64!.isNotEmpty ? _nonceBase64! : '');

    if (signTarget.isNotEmpty) {
      try {
        final result = await _cryptoChannel.invokeMethod<String>('signTransactionHash', signTarget);
        if (result != null && result.isNotEmpty) {
          signature = result;
          debugPrint('OneAuth: Signed signTarget ($signTarget) with _cryptoChannel: $signature');
        }
      } catch (e) {
        debugPrint('OneAuth: Error invoking signTransactionHash on _cryptoChannel: $e');
      }
    }

    if (signature.isEmpty) {
      try {
        signature = await _secureStorage.read(key: 'certificate_serial') ?? '';
      } catch (_) {}
    }

    return Options(
      headers: {
        'X-DEVICE-SIGNATURE': signature,
      },
    );
  }

  @override
  Future<Map<String, dynamic>> initiateAuthTypeChange(String customerUniqueKey) async {
    await _ensureSecurity();
    final path = _normalizePath('/customer/auth-type/change');
    debugPrint('OneAuth: Initiating Auth Type Change for $customerUniqueKey at path $path...');
    try {
      final response = await dioClient.dio.get(
        path,
        queryParameters: {'customerUniqueKey': customerUniqueKey},
        options: await _getDeviceSignatureOptions(),
      );
      final data = response.data;
      if (data != null && data is Map) {
        final nonce = data['nonceBase64'] ?? data['data']?['nonceBase64'] ?? data['nonce_base64'];
        if (nonce != null && nonce is String && nonce.isNotEmpty) {
          _nonceBase64 = nonce;
        }
      }
      return Map<String, dynamic>.from(response.data);
    } on DioException catch (e) {
      final msg = _extractDioErrorMessage(e, 'Failed to initiate auth type change');
      debugPrint('OneAuth: Error initiating auth type change: $msg');
      throw OneAuthNetworkException(
        msg,
        statusCode: e.response?.statusCode,
        originalError: e,
      );
    }
  }

  dynamic _formatUserResponse(dynamic val) {
    if (val == null) return null;
    if (val is bool) return val;
    if (val is String) {
      final lower = val.trim().toLowerCase();
      if (lower == 'true') return true;
      if (lower == 'false') return false;
    }
    return val;
  }

  @override
  Future<Map<String, dynamic>> verifyAuthTypeChange({
    required String sessionToken,
    required String customerUniqueKey,
    String? pinCode,
    String? totpCode,
    dynamic userResponse,
  }) async {
    await _ensureSecurity();
    final path = _normalizePath('/customer/auth-type/change_verify');
    final formattedUserResp = _formatUserResponse(userResponse);
    debugPrint('OneAuth: Verifying Auth Type Change at $path for session $sessionToken (userResponse: $formattedUserResp)...');
    
    final payload = <String, dynamic>{
      'sessionToken': sessionToken,
      'customerUniqueKey': customerUniqueKey,
      if (pinCode != null) 'pinCode': pinCode,
      if (totpCode != null) 'totpCode': totpCode,
      if (formattedUserResp != null) 'userResponse': formattedUserResp,
    };

    try {
      final response = await dioClient.dio.post(
        path,
        data: payload,
        options: await _getDeviceSignatureOptions(sessionToken),
      );
      return Map<String, dynamic>.from(response.data);
    } on DioException catch (e) {
      final msg = _extractDioErrorMessage(e, 'Failed to verify auth type change');
      debugPrint('OneAuth: Error verifying auth type change: $msg');
      throw OneAuthNetworkException(
        msg,
        statusCode: e.response?.statusCode,
        originalError: e,
      );
    }
  }

  @override
  Future<Map<String, dynamic>> confirmAuthTypeChange({
    required String sessionToken,
    required String customerUniqueKey,
    required String preferredAuthenticationType,
    String? pinCode,
    String? totpCode,
    dynamic userResponse,
  }) async {
    await _ensureSecurity();
    final path = _normalizePath('/customer/auth-type/change_confirm');
    final formattedUserResp = _formatUserResponse(userResponse);
    debugPrint('OneAuth: Confirming Auth Type Change at $path to $preferredAuthenticationType (userResponse: $formattedUserResp)...');
    
    final payload = <String, dynamic>{
      'sessionToken': sessionToken,
      'customerUniqueKey': customerUniqueKey,
      'preferredAuthenticationType': preferredAuthenticationType,
      if (pinCode != null) 'pinCode': pinCode,
      if (totpCode != null) 'totpCode': totpCode,
      if (formattedUserResp != null) 'userResponse': formattedUserResp,
    };

    try {
      final response = await dioClient.dio.post(
        path,
        data: payload,
        options: await _getDeviceSignatureOptions(sessionToken),
      );
      return Map<String, dynamic>.from(response.data);
    } on DioException catch (e) {
      final msg = _extractDioErrorMessage(e, 'Failed to confirm auth type change');
      debugPrint('OneAuth: Error confirming auth type change: $msg');
      throw OneAuthNetworkException(
        msg,
        statusCode: e.response?.statusCode,
        originalError: e,
      );
    }
  }

  @override
  Future<Map<String, dynamic>> sendAuthTypeNotification({
    required String sessionToken,
    required String customerUniqueKey,
  }) async {
    await _ensureSecurity();
    final path = _normalizePath('/customer/auth-type/send_notification');
    debugPrint('OneAuth: Sending Auth Type Notification for session $sessionToken at path $path...');
    final payload = <String, dynamic>{
      'sessionToken': sessionToken,
      'customerUniqueKey': customerUniqueKey,
    };

    try {
      final response = await dioClient.dio.post(
        path,
        data: payload,
        options: await _getDeviceSignatureOptions(sessionToken),
      );
      return Map<String, dynamic>.from(response.data);
    } on DioException catch (e) {
      final msg = _extractDioErrorMessage(e, 'Failed to send auth type notification');
      debugPrint('OneAuth: Error sending notification: $msg');
      throw OneAuthNetworkException(
        msg,
        statusCode: e.response?.statusCode,
        originalError: e,
      );
    }
  }

  @override
  Future<Map<String, dynamic>> chooseAuthType({
    required String sessionToken,
    required String customerUniqueKey,
    required String newAuthenticationType,
  }) async {
    await _ensureSecurity();
    final path = _normalizePath('/customer/auth-type/choose_type');
    debugPrint('OneAuth: Choosing Auth Type $newAuthenticationType for session $sessionToken at path $path...');
    final payload = <String, dynamic>{
      'sessionToken': sessionToken,
      'customerUniqueKey': customerUniqueKey,
      'newAuthenticationType': newAuthenticationType,
    };

    try {
      final response = await dioClient.dio.post(
        path,
        data: payload,
        options: await _getDeviceSignatureOptions(sessionToken),
      );
      final data = Map<String, dynamic>.from(response.data);
      final newSecret = data['totpSecret'] ?? data['totp_secret'] ?? data['data']?['totpSecret'];
      if (newSecret != null && newSecret is String && newSecret.isNotEmpty) {
        await setTotpSecret(customerUniqueKey, newSecret);
        debugPrint('OneAuth: Saved new TOTP secret ($newSecret) from choose_type to secure storage.');
      }
      return data;
    } on DioException catch (e) {
      final msg = _extractDioErrorMessage(e, 'Failed to choose auth type');
      debugPrint('OneAuth: Error in choose_type: $msg');
      throw OneAuthNetworkException(
        msg,
        statusCode: e.response?.statusCode,
        originalError: e,
      );
    }
  }

  String _extractDioErrorMessage(DioException e, String fallback) {
    final responseData = e.response?.data;
    if (responseData != null) {
      final msg = _formatApiErrorMessage(responseData, '');
      if (msg.isNotEmpty) {
        return msg;
      }
    }
    if (e.message != null && e.message!.isNotEmpty) {
      return e.message!;
    }
    if (e.error != null && e.error.toString().isNotEmpty) {
      final errStr = e.error.toString();
      return errStr.startsWith('Exception: ') ? errStr.substring(11) : errStr;
    }
    return fallback;
  }

  String _formatApiErrorMessage(dynamic data, [String? fallback]) {
    Map<String, dynamic>? dataMap;

    if (data is Map<String, dynamic>) {
      dataMap = data;
    } else if (data is Map) {
      dataMap = Map<String, dynamic>.from(data);
    } else if (data is String && data.trim().isNotEmpty) {
      try {
        final parsed = jsonDecode(data);
        if (parsed is Map) {
          dataMap = Map<String, dynamic>.from(parsed);
        }
      } catch (_) {}
    }

    if (dataMap != null) {
      String? mainMsg = dataMap['message']?.toString() ??
          dataMap['error']?.toString() ??
          dataMap['reason']?.toString() ??
          dataMap['detail']?.toString();

      String? detailsMsg;
      final detailsRaw = dataMap['details'];

      if (detailsRaw != null) {
        if (detailsRaw is Map) {
          detailsMsg = detailsRaw['message']?.toString() ??
              detailsRaw['error']?.toString() ??
              detailsRaw['reason']?.toString() ??
              detailsRaw['detail']?.toString();
        } else if (detailsRaw is String && detailsRaw.trim().isNotEmpty) {
          try {
            final parsedDetails = jsonDecode(detailsRaw);
            if (parsedDetails is Map) {
              detailsMsg = parsedDetails['message']?.toString() ??
                  parsedDetails['error']?.toString() ??
                  parsedDetails['reason']?.toString() ??
                  parsedDetails['detail']?.toString();
            } else {
              detailsMsg = detailsRaw;
            }
          } catch (_) {
            detailsMsg = detailsRaw;
          }
        }
      }

      if (mainMsg != null && mainMsg.trim().isNotEmpty) {
        final cleanMain = mainMsg.trim();
        if (detailsMsg != null && detailsMsg.trim().isNotEmpty) {
          final cleanDetails = detailsMsg.trim();
          if (cleanDetails != cleanMain && !cleanMain.contains(cleanDetails)) {
            final separator = cleanMain.endsWith('.') || cleanMain.endsWith('!') || cleanMain.endsWith('?')
                ? ' '
                : ': ';
            return '$cleanMain$separator$cleanDetails';
          }
        }
        return cleanMain;
      } else if (detailsMsg != null && detailsMsg.trim().isNotEmpty) {
        return detailsMsg.trim();
      }
    }

    return fallback ?? 'An unexpected network error occurred.';
  }

  @override
  Future<void> startChangeAuthTypeFlow(
    BuildContext context, {
    required OneAuthUser user,
    String? token,
    VoidCallback? onSuccess,
  }) =>
      _changeAuthTypeFlow.start(
        context,
        user: user,
        token: token,
        onSuccess: onSuccess,
      );
}


