import 'dart:async';
import 'dart:convert';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'secure_id_manager.dart';
import 'exceptions.dart';
import 'push_flow_type.dart';
import '../api/dio_client.dart';
import '../one_auth_impl.dart';
import 'env.dart';

/// Default Firebase Options configured for OneAuth SDK
const defaultOneAuthFirebaseOptions = FirebaseOptions(
  apiKey: Env.firebaseApiKey,
  appId: Env.firebaseAppId,
  messagingSenderId: Env.firebaseMessagingSenderId,
  projectId: Env.firebaseProjectId,
);

const String _defaultNotificationIcon = 'ic_one_auth_notification';
const String _fallbackNotificationIcon = '@mipmap/ic_launcher';
const String _fcmTokenStorageKey = 'fcm_token';
const String _actionYesId = 'action_yes';
const String _actionNoId = 'action_no';

const AndroidNotificationChannel _highImportanceChannel = AndroidNotificationChannel(
  'one_auth_high_importance_channel_v2',
  'High Importance Notifications',
  description: 'This channel is used for important transaction challenge notifications.',
  importance: Importance.max,
);

const List<AndroidNotificationAction> _pushApprovalActions = <AndroidNotificationAction>[
  AndroidNotificationAction(
    _actionNoId,
    'NO',
    titleColor: Color(0xFFE53935), // Red text
    showsUserInterface: true,
    cancelNotification: true,
  ),
  AndroidNotificationAction(
    _actionYesId,
    'YES',
    titleColor: Color(0xFF0F62FE), // Blue text
    showsUserInterface: true,
    cancelNotification: true,
  ),
];

/// Guards against duplicate concurrent execution when a user taps a notification action repeatedly.
final Set<String> _inFlightActionKeys = <String>{};

void _debugLog(String message) {
  if (kDebugMode) {
    debugPrint(message);
  }
}

/// Logs the complete raw FCM RemoteMessage object
void _logRawRemoteMessage(RemoteMessage message, String source) {
  if (!kDebugMode) return;
  debugPrint('==================== OneAuth Raw FCM Message ($source) ====================');
  debugPrint('Message ID   : ${message.messageId}');
  debugPrint('From         : ${message.from}');
  debugPrint('Sent Time    : ${message.sentTime}');
  debugPrint('Collapse Key : ${message.collapseKey}');
  debugPrint('TTL          : ${message.ttl}');
  debugPrint('Notification : Title="${message.notification?.title}", Body="${message.notification?.body}"');
  debugPrint('Data Payload : ${message.data}');
  debugPrint('===========================================================================');
}

/// Determines whether an incoming data payload represents a YES/NO push-approval challenge.
bool _isPushApproval(Map<String, dynamic> data) {
  // 1. Number matching requests should NEVER show YES/NO action buttons on notification banner
  if (data['authenticationType'] == 'NUMBER_MATCHING' ||
      data['preferredAuthenticationType'] == 'NUMBER_MATCHING' ||
      data['authType'] == 'NUMBER_MATCHING' ||
      data.containsKey('numberMatchingCode') ||
      data.containsKey('number_matching_code')) {
    return false;
  }

  // 2. Return true ONLY for explicit PUSH approval challenges or YES/NO prompts
  final authType = data['authenticationType'] ??
      data['preferredAuthenticationType'] ??
      data['authType'];

  if (authType == 'PUSH' ||
      data['prompt'] == 'YES_NO' ||
      data['options'] == 'YES,NO') {
    return true;
  }

  return false;
}

/// Parses a notification-response payload string into a data map.
Map<String, dynamic> _decodePayload(String? payload) {
  if (payload == null || payload.isEmpty) return {};
  try {
    final decoded = jsonDecode(payload);
    if (decoded is Map<String, dynamic>) {
      return decoded;
    }
    if (decoded is Map) {
      return Map<String, dynamic>.from(decoded);
    }
    return {};
  } catch (_) {
    return {};
  }
}

/// Shared entry point for a tapped YES/NO notification action.
/// Routes strictly to the dedicated handler for the resolved [OneAuthPushFlowType].
Future<void> _handleChallengeAction(String? actionId, String? payload) async {
  final normalized = actionId?.toLowerCase() ?? '';
  if (normalized != _actionYesId && normalized != _actionNoId) return;

  final data = _decodePayload(payload);
  final isYes = normalized == _actionYesId;
  final activeFlow = OneAuth().activePushFlow;
  final flowType = resolveOneAuthPushFlowType(data, activeFlow: activeFlow);

  final dedupKey = '${flowType.name}:${data['txnId'] ?? data['txn_id'] ?? data['messageId'] ?? data['sessionToken'] ?? ''}:$normalized';
  if (!_inFlightActionKeys.add(dedupKey)) {
    _debugLog('OneAuth: Ignoring duplicate in-flight notification action ($dedupKey).');
    return;
  }

  try {
    switch (flowType) {
      case OneAuthPushFlowType.transaction:
        await _handleTransactionPushAction(data, isYes: isYes);
        break;
      case OneAuthPushFlowType.changeAuthType:
        await _handleChangeAuthTypePushAction(data, isYes: isYes);
        break;
      case OneAuthPushFlowType.enrollment:
        await _handleEnrollmentPushAction(data, isYes: isYes);
        break;
    }
  } finally {
    _inFlightActionKeys.remove(dedupKey);
  }
}

/// Dedicated notification-action handler for Transaction Verification (`verifyTransaction`).
Future<void> _handleTransactionPushAction(
  Map<String, dynamic> data, {
  required bool isYes,
}) async {
  final txnId = data['txnId'] ?? data['txn_id'] ?? data['transactionId'];
  final txnHash = data['txnHash'] ?? data['txn_hash'] ?? '';

  if (txnId == null || txnId.toString().isEmpty) {
    _debugLog('OneAuth [Transaction]: Missing txnId in notification payload.');
    OneAuth().notifyChallengeReceived(
      {
        'status': 'FAILED',
        'userResponse': isYes.toString(),
        'message': 'Missing transaction ID in push challenge payload.',
      },
      flowType: OneAuthPushFlowType.transaction,
    );
    return;
  }

  _debugLog(
    'OneAuth [Transaction]: ${isYes ? "YES" : "NO"} tapped for txnId: $txnId. '
    'Invoking submitTransactionSignature...',
  );

  try {
    await OneAuth().submitTransactionSignature(
      txnId: txnId.toString(),
      txnHash: txnHash.toString(),
      pin: isYes ? 'PUSH_APPROVED' : 'PUSH_DECLINED',
      authType: 'PUSH',
      userResponse: isYes.toString(),
    );
    _debugLog('OneAuth [Transaction]: ${isYes ? "YES" : "NO"} action completed successfully.');
  } catch (e) {
    final errorMsg = e is OneAuthException ? e.message : e.toString();
    _debugLog('OneAuth [Transaction]: ${isYes ? "YES" : "NO"} action failed: $errorMsg');
    OneAuth().notifyChallengeReceived(
      {
        'status': isYes ? 'FAILED' : 'DECLINED',
        'userResponse': isYes.toString(),
        'message': errorMsg,
        'txnId': txnId,
      },
      flowType: OneAuthPushFlowType.transaction,
    );
  }
}

/// Dedicated notification-action handler for Enrollment (`startEnrollmentFlow`).
Future<void> _handleEnrollmentPushAction(
  Map<String, dynamic> data, {
  required bool isYes,
}) async {
  final messageId = data['messageId'] ?? data['message_id'] ?? data['customerUniqueKey'];
  final sessionToken = data['sessionToken'] ?? data['session_token'];

  _debugLog(
    'OneAuth [Enrollment]: ${isYes ? "YES" : "NO"} tapped for messageId: $messageId. '
    'Invoking verifyNumberMatching...',
  );

  try {
    await OneAuth().verifyNumberMatching(
      messageId: messageId?.toString(),
      preferredAuthenticationType: 'PUSH',
      userResponse: isYes.toString(),
      sessionToken: sessionToken?.toString(),
    );
    _debugLog('OneAuth [Enrollment]: ${isYes ? "YES" : "NO"} action completed successfully.');
  } catch (e) {
    final errorMsg = e is OneAuthException ? e.message : e.toString();
    _debugLog('OneAuth [Enrollment]: ${isYes ? "YES" : "NO"} action failed: $errorMsg');
    OneAuth().notifyChallengeReceived(
      {
        'status': isYes ? 'FAILED' : 'DECLINED',
        'userResponse': isYes.toString(),
        'message': errorMsg,
        if (messageId != null) 'messageId': messageId,
        if (sessionToken != null) 'sessionToken': sessionToken,
      },
      flowType: OneAuthPushFlowType.enrollment,
    );
  }
}

/// Dedicated notification-action handler for Change Auth Type (`startChangeAuthTypeFlow`).
Future<void> _handleChangeAuthTypePushAction(
  Map<String, dynamic> data, {
  required bool isYes,
}) async {
  final activeCtx = OneAuth().activePushFlowContext;
  final messageId = data['messageId'] ?? data['message_id'];
  final sessionToken = (data['sessionToken'] ??
          data['session_token'] ??
          (activeCtx?.flowType == OneAuthPushFlowType.changeAuthType ? activeCtx?.sessionToken : null))
      ?.toString();
  final customerUniqueKey = (data['customerUniqueKey'] ??
          data['customer_unique_key'] ??
          (activeCtx?.flowType == OneAuthPushFlowType.changeAuthType ? activeCtx?.customerUniqueKey : null))
      ?.toString();
  final preferredAuthType = (data['preferredAuthenticationType'] ??
          data['authenticationType'] ??
          data['authType'] ??
          (activeCtx?.flowType == OneAuthPushFlowType.changeAuthType
              ? activeCtx?.preferredAuthenticationType
              : null) ??
          'PUSH')
      .toString();

  _debugLog(
    'OneAuth [ChangeAuthType]: ${isYes ? "YES" : "NO"} tapped '
    '(hasActiveListener: ${OneAuth().hasChangeAuthTypePushListeners}).',
  );

  // If the Change Auth Type push screen is actively listening, forward the user's decision
  // so OneAuthChangeAuthTypeScreen performs the single /change_confirm API call.
  if (OneAuth().hasChangeAuthTypePushListeners) {
    OneAuth().notifyChallengeReceived(
      {
        'status': isYes ? 'USER_APPROVED' : 'DECLINED',
        'userResponse': isYes.toString(),
        if (messageId != null) 'messageId': messageId,
        if (sessionToken != null) 'sessionToken': sessionToken,
        if (customerUniqueKey != null) 'customerUniqueKey': customerUniqueKey,
        'preferredAuthenticationType': preferredAuthType,
      },
      flowType: OneAuthPushFlowType.changeAuthType,
    );
    return;
  }

  // Fallback when no UI screen is listening: confirm directly if session info is available.
  if (!isYes) {
    OneAuth().notifyChallengeReceived(
      {
        'status': 'DECLINED',
        'userResponse': 'false',
        if (messageId != null) 'messageId': messageId,
        if (sessionToken != null) 'sessionToken': sessionToken,
      },
      flowType: OneAuthPushFlowType.changeAuthType,
    );
    return;
  }

  if (sessionToken == null ||
      sessionToken.isEmpty ||
      customerUniqueKey == null ||
      customerUniqueKey.isEmpty) {
    OneAuth().notifyChallengeReceived(
      {
        'status': 'FAILED',
        'userResponse': isYes.toString(),
        'message': 'Missing active change auth type session context.',
      },
      flowType: OneAuthPushFlowType.changeAuthType,
    );
    return;
  }

  try {
    final res = await OneAuth().confirmAuthTypeChange(
      sessionToken: sessionToken,
      customerUniqueKey: customerUniqueKey,
      preferredAuthenticationType: preferredAuthType,
      userResponse: 'true',
    );
    OneAuth().notifyChallengeReceived(
      {
        ...res,
        'status': 'VERIFIED',
        'userResponse': 'true',
        'sessionToken': sessionToken,
        'preferredAuthenticationType': preferredAuthType,
      },
      flowType: OneAuthPushFlowType.changeAuthType,
    );
  } catch (e) {
    final errorMsg = e is OneAuthException ? e.message : e.toString();
    _debugLog('OneAuth [ChangeAuthType]: confirmAuthTypeChange failed: $errorMsg');
    OneAuth().notifyChallengeReceived(
      {
        'status': 'FAILED',
        'userResponse': isYes.toString(),
        'message': errorMsg,
        'sessionToken': sessionToken,
      },
      flowType: OneAuthPushFlowType.changeAuthType,
    );
  }
}

/// Computes a deterministic 32-bit FNV-1a hash consistent across Dart isolates.
int _deterministicHash(String input) {
  const int fnvPrime = 0x01000193;
  int hash = 0x811c9dc5;
  for (final codeUnit in input.codeUnits) {
    hash ^= codeUnit;
    hash = (hash * fnvPrime) & 0xFFFFFFFF;
  }
  return hash & 0x7FFFFFFF;
}

/// Calculates a deterministic notification ID based on challenge payload parameters,
/// preventing duplicate stacked notification cards across foreground and background isolates.
int _getChallengeNotificationId(Map<String, dynamic> data) {
  final key = data['txnId'] ??
      data['txn_id'] ??
      data['transactionId'] ??
      data['messageId'] ??
      data['message_id'] ??
      data['customerUniqueKey'] ??
      data['action'] ??
      'one_auth_challenge';
  return _deterministicHash(key.toString()) % 100000;
}

/// Builds the platform notification details for a challenge push, reusing the
/// shared high-importance channel, BigTextStyleInformation expansion, and YES/NO actions when applicable.
NotificationDetails _buildChallengeNotificationDetails(
  Map<String, dynamic> data, {
  String icon = _defaultNotificationIcon,
  String? title,
  String? body,
}) {
  final contentTitle = title ?? data['title']?.toString() ?? 'Authentication Request';
  final contentBody =
      body ?? data['body']?.toString() ?? data['message']?.toString() ?? 'Please confirm your authentication request.';

  return NotificationDetails(
    android: AndroidNotificationDetails(
      _highImportanceChannel.id,
      _highImportanceChannel.name,
      channelDescription: _highImportanceChannel.description,
      importance: Importance.max,
      priority: Priority.high,
      icon: icon,
      color: const Color(0xFF0D2842),
      actions: _isPushApproval(data) ? _pushApprovalActions : null,
      styleInformation: BigTextStyleInformation(
        contentBody,
        contentTitle: contentTitle,
        summaryText: 'OneAuth Verification',
        htmlFormatContentTitle: false,
        htmlFormatBigText: false,
        htmlFormatSummaryText: false,
      ),
    ),
    iOS: const DarwinNotificationDetails(
      presentAlert: true,
      presentBadge: true,
      presentSound: true,
    ),
  );
}

/// Safely displays a local notification with fallback to @mipmap/ic_launcher
/// if custom ic_one_auth_notification icon is missing in the integrating app.
Future<void> _showNotificationWithFallback(
  FlutterLocalNotificationsPlugin notificationsPlugin,
  int id,
  String title,
  String body,
  Map<String, dynamic> data,
) async {
  final encodedPayload = jsonEncode(data);
  try {
    await notificationsPlugin.show(
      id,
      title,
      body,
      _buildChallengeNotificationDetails(
        data,
        icon: _defaultNotificationIcon,
        title: title,
        body: body,
      ),
      payload: encodedPayload,
    );
  } catch (_) {
    try {
      await notificationsPlugin.show(
        id,
        title,
        body,
        _buildChallengeNotificationDetails(
          data,
          icon: _fallbackNotificationIcon,
          title: title,
          body: body,
        ),
        payload: encodedPayload,
      );
    } catch (err) {
      debugPrint('OneAuth SDK: Local notification error: $err');
    }
  }
}

Future<bool> _initializeLocalNotificationsWithFallback(
  FlutterLocalNotificationsPlugin notificationsPlugin, {
  DidReceiveNotificationResponseCallback? onDidReceiveNotificationResponse,
  DidReceiveBackgroundNotificationResponseCallback? onDidReceiveBackgroundNotificationResponse,
}) async {
  const darwinInitSettings = DarwinInitializationSettings(
    requestAlertPermission: false,
    requestBadgePermission: false,
    requestSoundPermission: false,
  );

  for (final icon in const [_defaultNotificationIcon, _fallbackNotificationIcon]) {
    try {
      final initSettings = InitializationSettings(
        android: AndroidInitializationSettings(icon),
        iOS: darwinInitSettings,
      );
      await notificationsPlugin.initialize(
        initSettings,
        onDidReceiveNotificationResponse: onDidReceiveNotificationResponse,
        onDidReceiveBackgroundNotificationResponse: onDidReceiveBackgroundNotificationResponse,
      );
      final androidPlugin = notificationsPlugin
          .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
      await androidPlugin?.createNotificationChannel(_highImportanceChannel);
      return true;
    } catch (e) {
      _debugLog('OneAuth SDK: Local notification init failed with icon "$icon": $e');
    }
  }
  return false;
}

/// Top-level entry point required by flutter_local_notifications for handling
/// a notification-action tap while the app is backgrounded/terminated.
@pragma('vm:entry-point')
void _oneAuthBackgroundNotificationResponseHandler(NotificationResponse response) {
  unawaited(_handleChallengeAction(response.actionId, response.payload));
}

/// Isolated Top-Level Background Message Handler required by FCM
@pragma('vm:entry-point')
Future<void> _oneAuthBackgroundMessageHandler(RemoteMessage message) async {
  if (Firebase.apps.isEmpty) {
    await Firebase.initializeApp(options: defaultOneAuthFirebaseOptions);
  }
  _logRawRemoteMessage(message, 'Background');

  // Trigger local notification for background data-only payloads
  if (message.notification == null && message.data.isNotEmpty) {
    try {
      final localNotifications = FlutterLocalNotificationsPlugin();
      await _initializeLocalNotificationsWithFallback(
        localNotifications,
        onDidReceiveBackgroundNotificationResponse: _oneAuthBackgroundNotificationResponseHandler,
      );

      final flowType = resolveOneAuthPushFlowType(message.data);
      final enrichedData = <String, dynamic>{
        ...message.data,
        '__oneAuthFlowType': flowType.name,
      };

      final title = message.data['title']?.toString() ?? 'OneAuth Challenge';
      final body = message.data['body']?.toString() ??
          message.data['message']?.toString() ??
          'Approve login request?';

      await _showNotificationWithFallback(
        localNotifications,
        _getChallengeNotificationId(enrichedData),
        title,
        body,
        enrichedData,
      );
    } catch (e) {
      debugPrint('OneAuth SDK: Background Local Notification error: $e');
    }
  }
}

/// Manages all Firebase Cloud Messaging (FCM) operations for the OneAuth SDK,
/// with isolated routing and streams for Enrollment, Change Auth Type, and Transaction Verification.
class OneAuthPushManager {
  FirebaseMessaging get _fcm => FirebaseMessaging.instance;
  final FlutterSecureStorage _secureStorage = const FlutterSecureStorage();
  final FlutterLocalNotificationsPlugin _localNotifications = FlutterLocalNotificationsPlugin();

  final StreamController<Map<String, dynamic>> _challengeStreamController =
      StreamController<Map<String, dynamic>>.broadcast();
  final StreamController<Map<String, dynamic>> _enrollmentChallengeController =
      StreamController<Map<String, dynamic>>.broadcast();
  final StreamController<Map<String, dynamic>> _changeAuthTypeChallengeController =
      StreamController<Map<String, dynamic>>.broadcast();
  final StreamController<Map<String, dynamic>> _transactionChallengeController =
      StreamController<Map<String, dynamic>>.broadcast();

  StreamSubscription<String>? _tokenRefreshSubscription;
  StreamSubscription<RemoteMessage>? _onMessageSubscription;
  StreamSubscription<RemoteMessage>? _onMessageOpenedAppSubscription;

  bool _isInitialized = false;
  FirebaseOptions? _firebaseOptions;
  OneAuthActivePushFlowContext? _activeFlowContext;

  Map<String, dynamic>? _latestChallengeData;
  Map<String, dynamic>? _latestEnrollmentChallengeData;
  Map<String, dynamic>? _latestChangeAuthTypeChallengeData;
  Map<String, dynamic>? _latestTransactionChallengeData;

  /// Unified stream of incoming push challenge payloads across all flows (kept for backward compatibility).
  Stream<Map<String, dynamic>> get onPushChallengeReceived =>
      _challengeStreamController.stream;

  /// Stream of push challenge payloads routed specifically to the Enrollment flow.
  Stream<Map<String, dynamic>> get onEnrollmentChallengeReceived =>
      _enrollmentChallengeController.stream;

  /// Stream of push challenge payloads routed specifically to the Change Auth Type flow.
  Stream<Map<String, dynamic>> get onChangeAuthTypeChallengeReceived =>
      _changeAuthTypeChallengeController.stream;

  /// Stream of push challenge payloads routed specifically to the Transaction Verification flow.
  Stream<Map<String, dynamic>> get onTransactionChallengeReceived =>
      _transactionChallengeController.stream;

  /// Whether a UI screen is currently subscribed to Change Auth Type push challenges.
  bool get hasChangeAuthTypeListeners => _changeAuthTypeChallengeController.hasListener;

  /// Retrieves the most recent push challenge payload received across any flow.
  Map<String, dynamic>? get latestChallengeData => _latestChallengeData;

  /// Retrieves the most recent push challenge payload for Enrollment.
  Map<String, dynamic>? get latestEnrollmentChallengeData => _latestEnrollmentChallengeData;

  /// Retrieves the most recent push challenge payload for Change Auth Type.
  Map<String, dynamic>? get latestChangeAuthTypeChallengeData => _latestChangeAuthTypeChallengeData;

  /// Retrieves the most recent push challenge payload for Transaction Verification.
  Map<String, dynamic>? get latestTransactionChallengeData => _latestTransactionChallengeData;

  /// Currently active interactive push flow, if any.
  OneAuthPushFlowType? get activeFlow => _activeFlowContext?.flowType;

  /// Full metadata for the currently active interactive push flow, if any.
  OneAuthActivePushFlowContext? get activeFlowContext => _activeFlowContext;

  /// Marks a flow as currently active so ambiguous push payloads route to it cleanly.
  void setActiveFlow(
    OneAuthPushFlowType flowType, {
    String? sessionToken,
    String? customerUniqueKey,
    String? preferredAuthenticationType,
    String? txnId,
  }) {
    _activeFlowContext = OneAuthActivePushFlowContext(
      flowType: flowType,
      sessionToken: sessionToken,
      customerUniqueKey: customerUniqueKey,
      preferredAuthenticationType: preferredAuthenticationType,
      txnId: txnId,
    );
    _debugLog('OneAuth SDK: Active push flow set to ${flowType.name}.');
  }

  /// Clears the active push flow. If [expectedFlow] is provided, only clears if it matches.
  void clearActiveFlow([OneAuthPushFlowType? expectedFlow]) {
    if (expectedFlow == null || _activeFlowContext?.flowType == expectedFlow) {
      _debugLog('OneAuth SDK: Active push flow cleared (${_activeFlowContext?.flowType.name}).');
      _activeFlowContext = null;
    }
  }

  /// Clears cached latest challenge data for a specific flow or all flows.
  void clearLatestChallengeData([OneAuthPushFlowType? flowType]) {
    if (flowType == null) {
      _latestChallengeData = null;
      _latestEnrollmentChallengeData = null;
      _latestChangeAuthTypeChallengeData = null;
      _latestTransactionChallengeData = null;
      return;
    }
    switch (flowType) {
      case OneAuthPushFlowType.enrollment:
        _latestEnrollmentChallengeData = null;
        break;
      case OneAuthPushFlowType.changeAuthType:
        _latestChangeAuthTypeChallengeData = null;
        break;
      case OneAuthPushFlowType.transaction:
        _latestTransactionChallengeData = null;
        break;
    }
  }

  /// Requests notification permissions for FCM and push challenges.
  Future<NotificationSettings> requestNotificationPermission() async {
    try {
      // 1. Ensure Firebase app is initialized first before calling messaging APIs
      if (Firebase.apps.isEmpty) {
        await Firebase.initializeApp(
          options: _firebaseOptions ?? defaultOneAuthFirebaseOptions,
        );
      }

      // 2. Request FCM messaging permission
      final settings = await _fcm.requestPermission(
        alert: true,
        badge: true,
        sound: true,
      );
      if (settings.authorizationStatus == AuthorizationStatus.authorized) {
        debugPrint('OneAuth SDK: Push notification permissions granted.');
      } else {
        debugPrint('OneAuth SDK: Push notification permissions not granted.');
      }
      return settings;
    } catch (e) {
      debugPrint('OneAuth SDK: Error requesting notification permissions: $e');
      rethrow;
    }
  }

  /// Initializes FCM and sets up notification listeners internally.
  Future<void> initialize({
    required DioClient dioClient,
    FirebaseOptions? firebaseOptions,
  }) async {
    if (_isInitialized) {
      _debugLog('OneAuth SDK: PushManager already initialized.');
      return;
    }
    _firebaseOptions = firebaseOptions ?? _firebaseOptions;

    try {
      // 1. Initialize Firebase if not already initialized by host application
      if (Firebase.apps.isEmpty) {
        await Firebase.initializeApp(
          options: _firebaseOptions ?? defaultOneAuthFirebaseOptions,
        );
      }

      // 2. Initialize Local Notifications Plugin & High Importance Channel (isolated so FCM still works on failure)
      final localNotificationsReady = await _initializeLocalNotificationsWithFallback(
        _localNotifications,
        onDidReceiveNotificationResponse: _handleLocalNotificationResponse,
        onDidReceiveBackgroundNotificationResponse: _oneAuthBackgroundNotificationResponseHandler,
      );

      // 3. Handle cold-start launch triggered by tapping a local notification or its action button
      if (localNotificationsReady) {
        try {
          final launchDetails = await _localNotifications.getNotificationAppLaunchDetails();
          if (launchDetails?.didNotificationLaunchApp == true &&
              launchDetails?.notificationResponse != null) {
            _handleLocalNotificationResponse(launchDetails!.notificationResponse!);
          }
        } catch (e) {
          _debugLog('OneAuth SDK: Error reading notification launch details: $e');
        }
      }

      // Disable default FCM foreground alert so flutter_local_notifications handles single banner with action buttons
      await _fcm.setForegroundNotificationPresentationOptions(
        alert: false,
        badge: true,
        sound: false,
      );

      // 4. Register Top-Level Background Handler
      FirebaseMessaging.onBackgroundMessage(_oneAuthBackgroundMessageHandler);

      // 5. Sync FCM Token with OneAuth Server
      await syncFcmToken(dioClient);

      // 6. Auto-sync on Token Refresh
      await _tokenRefreshSubscription?.cancel();
      _tokenRefreshSubscription = _fcm.onTokenRefresh.listen((newToken) async {
        debugPrint('OneAuth SDK: FCM Token refreshed.');
        await _secureStorage.write(key: _fcmTokenStorageKey, value: newToken);
        await _uploadToken(dioClient, newToken);
      });

      // 7. Foreground Push Handler (Triggers local heads-up banner & routes to flow stream)
      await _onMessageSubscription?.cancel();
      _onMessageSubscription = FirebaseMessaging.onMessage.listen((RemoteMessage message) async {
        _logRawRemoteMessage(message, 'Foreground');

        final flowType = resolveOneAuthPushFlowType(
          message.data,
          activeFlow: _activeFlowContext?.flowType,
        );
        final enrichedData = _enrichPayloadForFlow(message.data, flowType);

        final notification = message.notification;
        final title = notification?.title ?? enrichedData['title']?.toString() ?? 'OneAuth Challenge';
        final body = notification?.body ??
            enrichedData['body']?.toString() ??
            enrichedData['message']?.toString() ??
            'Approve login request?';

        if (localNotificationsReady) {
          try {
            await _showNotificationWithFallback(
              _localNotifications,
              _getChallengeNotificationId(enrichedData),
              title,
              body,
              enrichedData,
            );
            _debugLog('OneAuth SDK: Local notification displayed for message ${message.messageId} (${flowType.name}).');
          } catch (e) {
            debugPrint('OneAuth SDK: Error displaying local notification in foreground: $e');
          }
        }

        _processPushData(enrichedData, flowType: flowType);
      });

      // 8. Background Notification Tap Handler
      await _onMessageOpenedAppSubscription?.cancel();
      _onMessageOpenedAppSubscription = FirebaseMessaging.onMessageOpenedApp.listen((RemoteMessage message) {
        _logRawRemoteMessage(message, 'Opened from Background');
        final flowType = resolveOneAuthPushFlowType(
          message.data,
          activeFlow: _activeFlowContext?.flowType,
        );
        _processPushData(_enrichPayloadForFlow(message.data, flowType), flowType: flowType);
      });

      // 9. Terminated App Launch Handler
      final initialMessage = await _fcm.getInitialMessage();
      if (initialMessage != null) {
        _logRawRemoteMessage(initialMessage, 'Launched from Terminated');
        final flowType = resolveOneAuthPushFlowType(
          initialMessage.data,
          activeFlow: _activeFlowContext?.flowType,
        );
        _processPushData(_enrichPayloadForFlow(initialMessage.data, flowType), flowType: flowType);
      }

      _isInitialized = true;
    } catch (e) {
      debugPrint('OneAuth SDK: FCM Push Initialization failed or skipped: $e');
    }
  }

  void _handleLocalNotificationResponse(NotificationResponse response) {
    _debugLog('OneAuth: Local Notification tapped: actionId=${response.actionId}');
    if (response.actionId != null && response.actionId!.isNotEmpty) {
      unawaited(_handleChallengeAction(response.actionId, response.payload));
      return;
    }

    final data = _decodePayload(response.payload);
    if (data.isNotEmpty) {
      final flowType = resolveOneAuthPushFlowType(data, activeFlow: _activeFlowContext?.flowType);
      // Avoid re-emitting if the exact foreground screen for this flow is already active
      if (_activeFlowContext?.flowType == flowType) {
        _debugLog('OneAuth: Notification banner tapped while ${flowType.name} flow is already active.');
        return;
      }
      notifyChallengeReceived(data, flowType: flowType);
    }
  }

  Map<String, dynamic> _enrichPayloadForFlow(
    Map<String, dynamic> rawData,
    OneAuthPushFlowType flowType,
  ) {
    final enriched = <String, dynamic>{
      ...rawData,
      '__oneAuthFlowType': flowType.name,
      'flowType': rawData['flowType'] ?? flowType.name,
    };

    final activeCtx = _activeFlowContext;
    if (activeCtx != null && activeCtx.flowType == flowType) {
      if (flowType == OneAuthPushFlowType.changeAuthType) {
        if (enriched['sessionToken'] == null &&
            enriched['session_token'] == null &&
            activeCtx.sessionToken != null) {
          enriched['sessionToken'] = activeCtx.sessionToken;
        }
        if (enriched['customerUniqueKey'] == null &&
            enriched['customer_unique_key'] == null &&
            activeCtx.customerUniqueKey != null) {
          enriched['customerUniqueKey'] = activeCtx.customerUniqueKey;
        }
        if (enriched['preferredAuthenticationType'] == null &&
            enriched['authenticationType'] == null &&
            enriched['authType'] == null &&
            activeCtx.preferredAuthenticationType != null) {
          enriched['preferredAuthenticationType'] = activeCtx.preferredAuthenticationType;
        }
      }
    }
    return enriched;
  }

  /// Retrieves the stored FCM token or fetches a fresh one from Firebase Messaging and stores it.
  @Deprecated('Use getFcmToken() instead.')
  Future<String?> getOrCreateFcmToken() async => getFcmToken();

  /// Retrieves current FCM Token from FCM and stores it securely for later use.
  /// Falls back to the last stored token if a fresh fetch fails.
  Future<String?> getFcmToken() async {
    try {
      final token = await _fcm.getToken();
      if (token != null && token.isNotEmpty) {
        await _secureStorage.write(key: _fcmTokenStorageKey, value: token);
        return token;
      }
    } catch (e) {
      debugPrint('OneAuth SDK: Failed to get fresh FCM token: $e');
    }
    return await getStoredFcmToken();
  }

  /// Retrieves the stored FCM token from secure storage.
  Future<String?> getStoredFcmToken() async {
    return await _secureStorage.read(key: _fcmTokenStorageKey);
  }

  Future<void> syncFcmToken(DioClient dioClient) async {
    final token = await getFcmToken();
    if (token != null && token.isNotEmpty) {
      await _uploadToken(dioClient, token);
    }
  }

  Future<void> _uploadToken(DioClient dioClient, String fcmToken) async {
    try {
      final deviceUuid = await OneAuthSecureIdManager.getOrCreateDeviceUuid();
      await dioClient.dio.post(
        '/auth/device/fcm-token',
        data: {
          'fcmToken': fcmToken,
          'deviceUuid': deviceUuid,
        },
      );
      _debugLog('OneAuth SDK: FCM token synced with server.');
    } catch (e) {
      debugPrint('OneAuth SDK: Failed to sync FCM token to server: $e');
    }
  }

  bool _isChallengePayload(Map<String, dynamic> data) {
    return data.containsKey('txnId') ||
        data.containsKey('txn_id') ||
        data.containsKey('transactionId') ||
        data.containsKey('txnHash') ||
        data.containsKey('txn_hash') ||
        data.containsKey('numberMatchingCode') ||
        data.containsKey('number_matching_code') ||
        data.containsKey('action') ||
        data.containsKey('authenticationType') ||
        data.containsKey('preferredAuthenticationType') ||
        data.containsKey('authType') ||
        data.containsKey('messageId') ||
        data.containsKey('message_id') ||
        data.containsKey('sessionToken') ||
        data.containsKey('session_token') ||
        data.containsKey('status');
  }

  void _processPushData(
    Map<String, dynamic> data, {
    OneAuthPushFlowType? flowType,
  }) {
    if (data.isEmpty) {
      _debugLog(
        'OneAuth SDK: Data payload is empty. If testing from Firebase Console, '
        'add Key-Value pairs under "Additional options -> Custom data" (e.g. txnId, txnHash).',
      );
      return;
    }

    if (_isChallengePayload(data)) {
      final resolvedFlow =
          flowType ?? resolveOneAuthPushFlowType(data, activeFlow: _activeFlowContext?.flowType);
      _debugLog('OneAuth SDK: Emitting FCM Challenge Payload for flow ${resolvedFlow.name}.');
      _emitToFlow(data, resolvedFlow);
    }
  }

  void notifyChallengeReceived(
    Map<String, dynamic> data, {
    OneAuthPushFlowType? flowType,
  }) {
    final resolvedFlow =
        flowType ?? resolveOneAuthPushFlowType(data, activeFlow: _activeFlowContext?.flowType);
    _debugLog('OneAuth SDK: Emitting Notification/Verify Payload for flow ${resolvedFlow.name}.');
    _emitToFlow(data, resolvedFlow);
  }

  void _emitToFlow(Map<String, dynamic> data, OneAuthPushFlowType flowType) {
    final taggedData = <String, dynamic>{
      ...data,
      '__oneAuthFlowType': flowType.name,
      'flowType': data['flowType'] ?? flowType.name,
    };

    _latestChallengeData = taggedData;
    if (!_challengeStreamController.isClosed) {
      _challengeStreamController.add(taggedData);
    }

    switch (flowType) {
      case OneAuthPushFlowType.enrollment:
        _latestEnrollmentChallengeData = taggedData;
        if (!_enrollmentChallengeController.isClosed) {
          _enrollmentChallengeController.add(taggedData);
        }
        break;
      case OneAuthPushFlowType.changeAuthType:
        _latestChangeAuthTypeChallengeData = taggedData;
        if (!_changeAuthTypeChallengeController.isClosed) {
          _changeAuthTypeChallengeController.add(taggedData);
        }
        break;
      case OneAuthPushFlowType.transaction:
        _latestTransactionChallengeData = taggedData;
        if (!_transactionChallengeController.isClosed) {
          _transactionChallengeController.add(taggedData);
        }
        break;
    }
  }

  void dispose() {
    _tokenRefreshSubscription?.cancel();
    _onMessageSubscription?.cancel();
    _onMessageOpenedAppSubscription?.cancel();
    _tokenRefreshSubscription = null;
    _onMessageSubscription = null;
    _onMessageOpenedAppSubscription = null;
    _isInitialized = false;
    _activeFlowContext = null;

    if (!_challengeStreamController.isClosed) _challengeStreamController.close();
    if (!_enrollmentChallengeController.isClosed) _enrollmentChallengeController.close();
    if (!_changeAuthTypeChallengeController.isClosed) _changeAuthTypeChallengeController.close();
    if (!_transactionChallengeController.isClosed) _transactionChallengeController.close();
  }
}
