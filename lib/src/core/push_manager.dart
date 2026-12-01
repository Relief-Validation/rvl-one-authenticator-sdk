import 'dart:async';
import 'dart:convert';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:permission_handler/permission_handler.dart';
import 'secure_id_manager.dart';
import 'exceptions.dart';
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

const AndroidNotificationChannel _highImportanceChannel = AndroidNotificationChannel(
  'one_auth_high_importance_channel_v2',
  'High Importance Notifications',
  description: 'This channel is used for important transaction challenge notifications.',
  importance: Importance.max,
);

const List<AndroidNotificationAction> _pushApprovalActions = <AndroidNotificationAction>[
  AndroidNotificationAction(
    'action_no',
    'NO',
    titleColor: Color(0xFFE53935), // Red text
    showsUserInterface: true,
    cancelNotification: true,
  ),
  AndroidNotificationAction(
    'action_yes',
    'YES',
    titleColor: Color(0xFF0F62FE), // Blue text
    showsUserInterface: true,
    cancelNotification: true,
  ),
];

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
    return jsonDecode(payload) as Map<String, dynamic>;
  } catch (_) {
    return {};
  }
}

/// Shared handler for a tapped YES/NO notification action, used by every
/// entry point (foreground, background isolate, and background-tap-to-open).
Future<void> _handleChallengeAction(String? actionId, String? payload) async {
  final normalized = actionId?.toLowerCase() ?? '';
  if (normalized != 'action_yes' && normalized != 'action_no') return;

  final data = _decodePayload(payload);
  final messageId = data['messageId'] ?? data['message_id'] ?? data['customerUniqueKey'];
  final txnId = data['txnId'] ?? data['txn_id'] ?? data['transactionId'];
  final txnHash = data['txnHash'] ?? data['txn_hash'] ?? '';
  final sessionToken = data['sessionToken'] ?? data['session_token'];
  final isYes = normalized == 'action_yes';
  final hasTxn = txnId != null && txnId.toString().isNotEmpty;

  debugPrint(
    'OneAuth: ${isYes ? "YES" : "NO"} tapped for '
        '${hasTxn ? "txnId: $txnId" : "messageId: $messageId"}. '
        'Invoking ${hasTxn ? "submitTransactionSignature" : "verifyNumberMatching"}...',
  );

  try {
    if (hasTxn) {
      await OneAuth().submitTransactionSignature(
        txnId: txnId.toString(),
        txnHash: txnHash.toString(),
        pin: isYes ? 'PUSH_APPROVED' : 'PUSH_DECLINED',
        authType: 'PUSH',
        userResponse: isYes.toString(),
      );
    } else if (sessionToken != null && sessionToken.toString().isNotEmpty) {
      await OneAuth().verifyAuthTypeChange(
        sessionToken: sessionToken.toString(),
        customerUniqueKey: (data['customerUniqueKey'] ?? '').toString(),
        userResponse: isYes.toString(),
      );
    } else {
      await OneAuth().verifyNumberMatching(
        messageId: messageId?.toString(),
        preferredAuthenticationType: 'PUSH',
        userResponse: isYes.toString(),
        sessionToken: sessionToken?.toString(),
      );
    }
    debugPrint('OneAuth: ${isYes ? "YES" : "NO"} action completed successfully.');
  } catch (e) {
    final errorMsg = e is OneAuthException ? e.message : e.toString();
    debugPrint('OneAuth: ${isYes ? "YES" : "NO"} action note: $errorMsg');
    OneAuth().notifyChallengeReceived({
      'status': isYes ? 'APPROVED' : 'DECLINED',
      'userResponse': isYes.toString(),
      'message': errorMsg,
      if (hasTxn) 'txnId': txnId,
      if (messageId != null) 'messageId': messageId,
      if (sessionToken != null) 'sessionToken': sessionToken,
    });
  }
}

/// Calculates a deterministic notification ID based on challenge payload parameters,
/// preventing duplicate stacked notification cards when the server sends multiple FCM messages.
int _getChallengeNotificationId(Map<String, dynamic> data) {
  final key = data['txnId'] ??
      data['txn_id'] ??
      data['customerUniqueKey'] ??
      data['messageId'] ??
      data['action'] ??
      'one_auth_challenge';
  return key.toString().hashCode.abs() % 100000;
}

/// Builds the platform notification details for a challenge push, reusing the
/// shared high-importance channel, BigTextStyleInformation expansion, and YES/NO actions when applicable.
NotificationDetails _buildChallengeNotificationDetails(
  Map<String, dynamic> data, {
  String icon = 'ic_one_auth_notification',
  String? title,
  String? body,
}) {
  final contentTitle = title ?? data['title'] ?? 'Authentication Request';
  final contentBody = body ?? data['body'] ?? data['message'] ?? 'Please confirm your authentication request.';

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
        htmlFormatContentTitle: true,
        htmlFormatBigText: true,
        htmlFormatSummaryText: true,
      ),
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
  try {
    await notificationsPlugin.show(
      id,
      title,
      body,
      _buildChallengeNotificationDetails(data, icon: 'ic_one_auth_notification', title: title, body: body),
      payload: jsonEncode(data),
    );
  } catch (e) {
    try {
      await notificationsPlugin.show(
        id,
        title,
        body,
        _buildChallengeNotificationDetails(data, icon: '@mipmap/ic_launcher', title: title, body: body),
        payload: jsonEncode(data),
      );
    } catch (err) {
      debugPrint('OneAuth SDK: Local notification error: $err');
    }
  }
}

/// Top-level entry point required by flutter_local_notifications for handling
/// a notification-action tap while the app is backgrounded/terminated.
@pragma('vm:entry-point')
void _oneAuthBackgroundNotificationResponseHandler(NotificationResponse response) {
  _handleChallengeAction(response.actionId, response.payload);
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
      const androidInitSettings = AndroidInitializationSettings('ic_one_auth_notification');
      const initSettings = InitializationSettings(android: androidInitSettings);
      await localNotifications.initialize(
        initSettings,
        onDidReceiveBackgroundNotificationResponse: _oneAuthBackgroundNotificationResponseHandler,
      );

      final title = message.data['title'] ?? 'OneAuth Challenge';
      final body = message.data['body'] ?? message.data['message'] ?? 'Approve login request?';

      await _showNotificationWithFallback(
        localNotifications,
        _getChallengeNotificationId(message.data),
        title,
        body,
        message.data,
      );
    } catch (e) {
      debugPrint('OneAuth SDK: Background Local Notification error: $e');
    }
  }
}

/// Manages all Firebase Cloud Messaging (FCM) operations for the OneAuth SDK.
class OneAuthPushManager {
  FirebaseMessaging get _fcm => FirebaseMessaging.instance;
  final FlutterSecureStorage _secureStorage = const FlutterSecureStorage();
  final FlutterLocalNotificationsPlugin _localNotifications = FlutterLocalNotificationsPlugin();
  final StreamController<Map<String, dynamic>> _challengeStreamController =
  StreamController<Map<String, dynamic>>.broadcast();

  Map<String, dynamic>? _latestChallengeData;

  /// Stream of incoming transaction challenge push notification payloads
  Stream<Map<String, dynamic>> get onPushChallengeReceived =>
      _challengeStreamController.stream;

  /// Retrieves the most recent push challenge payload received by the SDK.
  Map<String, dynamic>? get latestChallengeData => _latestChallengeData;

  /// Requests notification permissions for FCM and push challenges.
  Future<NotificationSettings> requestNotificationPermission() async {
    try {
      // 1. Ensure Firebase app is initialized first before calling messaging APIs
      if (Firebase.apps.isEmpty) {
        await Firebase.initializeApp(
          options: defaultOneAuthFirebaseOptions,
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
    try {
      // 1. Initialize Firebase if not already initialized by host application
      if (Firebase.apps.isEmpty) {
        await Firebase.initializeApp(
          options: firebaseOptions ?? defaultOneAuthFirebaseOptions,
        );
      }

      // 2. Initialize Local Notifications Plugin & High Importance Channel
      const androidInitSettings = AndroidInitializationSettings('ic_one_auth_notification');
      const initSettings = InitializationSettings(android: androidInitSettings);
      await _localNotifications.initialize(
        initSettings,
        onDidReceiveNotificationResponse: (NotificationResponse response) {
          debugPrint('OneAuth: Local Notification tapped: actionId=${response.actionId}, payload=${response.payload}');
          if (response.actionId != null && response.actionId!.isNotEmpty) {
            _handleChallengeAction(response.actionId, response.payload);
          } else {
            final data = _decodePayload(response.payload);
            if (data.isNotEmpty) {
              OneAuth().notifyChallengeReceived(data);
            }
          }
        },
        onDidReceiveBackgroundNotificationResponse: _oneAuthBackgroundNotificationResponseHandler,
      );

      final androidPlugin = _localNotifications.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();
      await androidPlugin?.createNotificationChannel(_highImportanceChannel);

      // Disable default FCM foreground alert so flutter_local_notifications handles single banner with action buttons
      await _fcm.setForegroundNotificationPresentationOptions(
        alert: false,
        badge: true,
        sound: false,
      );

      // 3. Register Top-Level Background Handler
      FirebaseMessaging.onBackgroundMessage(_oneAuthBackgroundMessageHandler);

      // 4. Sync FCM Token with OneAuth Server
      await syncFcmToken(dioClient);

      // 5. Auto-sync on Token Refresh
      _fcm.onTokenRefresh.listen((newToken) async {
        debugPrint('OneAuth SDK: FCM Token refreshed.');
        await _secureStorage.write(key: 'fcm_token', value: newToken);
        await _uploadToken(dioClient, newToken);
      });

      // 7. Foreground Push Handler (Triggers local heads-up banner)
      FirebaseMessaging.onMessage.listen((RemoteMessage message) async {
        _logRawRemoteMessage(message, 'Foreground');

        final notification = message.notification;
        final title = notification?.title ?? message.data['title'] ?? 'OneAuth Challenge';
        final body = notification?.body ?? message.data['body'] ?? message.data['message'] ?? 'Approve login request?';

        try {
          await _showNotificationWithFallback(
            _localNotifications,
            _getChallengeNotificationId(message.data),
            title,
            body,
            message.data,
          );
          debugPrint('OneAuth SDK: Local notification displayed for message ${message.messageId}.');
        } catch (e) {
          debugPrint('OneAuth SDK: Error displaying local notification in foreground: $e');
        }

        _processPushData(message.data);
      });

      // 8. Background Notification Tap Handler
      FirebaseMessaging.onMessageOpenedApp.listen((RemoteMessage message) {
        _logRawRemoteMessage(message, 'Opened from Background');
        _processPushData(message.data);
      });

      // 9. Terminated App Launch Handler
      final initialMessage = await _fcm.getInitialMessage();
      if (initialMessage != null) {
        _logRawRemoteMessage(initialMessage, 'Launched from Terminated');
        _processPushData(initialMessage.data);
      }
    } catch (e) {
      debugPrint('OneAuth SDK: FCM Push Initialization failed or skipped: $e');
    }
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
        await _secureStorage.write(key: 'fcm_token', value: token);
        return token;
      }
    } catch (e) {
      debugPrint('OneAuth SDK: Failed to get fresh FCM token: $e');
    }
    return await getStoredFcmToken();
  }

  /// Retrieves the stored FCM token from secure storage.
  Future<String?> getStoredFcmToken() async {
    return await _secureStorage.read(key: 'fcm_token');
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
      debugPrint('OneAuth SDK: FCM token synced with server (deviceUuid: $deviceUuid).');
    } catch (e) {
      debugPrint('OneAuth SDK: Failed to sync FCM token to server: $e');
    }
  }

  void _processPushData(Map<String, dynamic> data) {
    if (data.isEmpty) {
      debugPrint('OneAuth SDK: Data payload is empty. If testing from Firebase Console, add Key-Value pairs under "Additional options -> Custom data" (e.g. txnId, txnHash).');
      return;
    }

    if (data.containsKey('txnId') ||
        data.containsKey('txnHash') ||
        data.containsKey('numberMatchingCode') ||
        data.containsKey('action') ||
        data.containsKey('authenticationType')) {
      debugPrint('OneAuth SDK: Emitting FCM Challenge Payload.');
      _latestChallengeData = data;
      _challengeStreamController.add(data);
    }
  }

  void notifyChallengeReceived(Map<String, dynamic> data) {
    debugPrint('OneAuth SDK: Emitting Notification/Verify Payload.');
    _latestChallengeData = data;
    _challengeStreamController.add(data);
  }

  void dispose() {
    _challengeStreamController.close();
  }
}