import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_ringtone_player/flutter_ringtone_player.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:qapp/Services/account_moderation_service.dart';
import 'package:qapp/Services/api_service.dart';
import 'package:qapp/Services/call_manager_service.dart';
import 'package:qapp/Services/chat_socket_service.dart';
import 'package:qapp/Utills/app_constants.dart';
import 'package:qapp/Utills/token_storage.dart';
import 'package:qapp/Views/CallModule/model/call_vm.dart';
import 'package:qapp/data/demo_data.dart';
import 'package:qapp/main.dart';
import 'package:qapp/Views/ChatModule/chat_open_screen.dart';
import 'package:qapp/theme/q_route.dart';

const int _incomingCallNotifId = 9001;

const AndroidNotificationChannel _qappCallRingChannel = AndroidNotificationChannel(
  'qapp_call_ring_channel_v2',
  'Incoming Calls',
  description: 'Full-screen incoming voice and video call ringtone alerts',
  importance: Importance.max,
  playSound: true,
  enableVibration: true,
  audioAttributesUsage: AudioAttributesUsage.notificationRingtone,
);

const AndroidNotificationChannel _qappModerationChannel = AndroidNotificationChannel(
  'qapp_moderation_channel',
  'Account Security & Moderation',
  description: 'Ban, temporary restriction, spam warning, and account restoration alerts',
  importance: Importance.max,
  playSound: true,
  enableVibration: true,
);

@pragma('vm:entry-point')
Future<void> _firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  try {
    await Firebase.initializeApp();
  } catch (_) {}
  final data = message.data;
  if (!FirebaseNotificationService.matchesCurrentServerOrigin(data)) {
    debugPrint('🚫 [FCM BG] Ignored push from different server origin');
    return;
  }
  final type = data['type']?.toString() ?? '';
  debugPrint('⚡ [FCM BG] Message received: type=$type id=${message.messageId}');

  if (type == 'call' || type == 'video_call' || type == 'incoming_call') {
    await FirebaseNotificationService.showBackgroundIncomingCall(data);
  } else if (type == 'call_ended' || type == 'call_cancelled' || type == 'call_declined') {
    await FirebaseNotificationService.stopCallRingingAlert();
  } else if (type.startsWith('moderation_')) {
    await FirebaseNotificationService.showModerationAlertNotification(data);
  }
}

class FirebaseNotificationService {
  FirebaseNotificationService._();
  static final FirebaseNotificationService instance =
      FirebaseNotificationService._();

  static String? _handledLaunchMessageId;
  static String? _handledLaunchCallId;

  static String _normalizeOrigin(String? raw) {
    if (raw == null || raw.trim().isEmpty) return '';
    var v = raw.trim();
    if (!v.startsWith('http://') && !v.startsWith('https://')) {
      v = 'http://$v';
    }
    final uri = Uri.tryParse(v);
    if (uri == null || uri.host.isEmpty) {
      return v.replaceAll(RegExp(r'/+$'), '').toLowerCase();
    }
    final port = uri.hasPort
        ? uri.port
        : (uri.scheme.toLowerCase() == 'https' ? 443 : 80);
    return '${uri.scheme.toLowerCase()}://${uri.host.toLowerCase()}:$port';
  }

  static bool matchesCurrentServerOrigin(Map<String, dynamic> data) {
    final current = _normalizeOrigin(AppConstants.baseUrl);
    if (current.isEmpty) return true;

    final rawList = <String>[
      data['activeOrigins']?.toString().trim() ?? '',
      data['serverUrl']?.toString().trim() ?? '',
      data['serverOrigin']?.toString().trim() ?? '',
    ].where((s) => s.isNotEmpty).toList();

    if (rawList.isEmpty) return true;

    final allowed = <String>{};
    for (final raw in rawList) {
      for (final part in raw.split(',')) {
        final norm = _normalizeOrigin(part);
        if (norm.isNotEmpty) allowed.add(norm);
      }
    }
    if (allowed.isEmpty) return true;
    return allowed.contains(current);
  }

  static Map<String, dynamic> _buildCallPayload(
    Map<String, dynamic> data, {
    String? fallbackTitle,
    bool autoAccept = false,
  }) {
    final type = data['type']?.toString();
    final fcmRoomId = (data['roomId'] ??
            data['room_id'] ??
            data['channelName'] ??
            data['channel'])
        ?.toString();
    final resolvedRoom = (fcmRoomId != null && fcmRoomId.isNotEmpty)
        ? fcmRoomId
        : data['callId'];
    final callType = data['callType']?.toString();
    final isVideo = type == 'video_call' || callType == 'video';

    dynamic parsedParticipants = data['participantIds'];
    if (parsedParticipants is String && parsedParticipants.trim().isNotEmpty) {
      final trimmed = parsedParticipants.trim();
      if (trimmed.startsWith('[')) {
        try {
          parsedParticipants = jsonDecode(trimmed);
        } catch (_) {}
      } else {
        parsedParticipants = trimmed
            .split(',')
            .map((e) => e.trim())
            .where((e) => e.isNotEmpty)
            .toList();
      }
    }

    return {
      'callId': data['callId'],
      'roomId': resolvedRoom,
      'channelName': resolvedRoom,
      'kind': isVideo ? 'video' : 'voice',
      'callType': (callType != null && callType.isNotEmpty)
          ? callType
          : (isVideo ? 'video' : 'voice'),
      'isGroup': data['isGroup'] == true || data['isGroup']?.toString() == 'true',
      'groupName': data['groupName'],
      'chatId': data['chatId'],
      if (parsedParticipants != null) 'participantIds': parsedParticipants,
      'callerId': data['callerId'] ?? data['senderId'],
      'callerName': data['callerName'] ?? data['title'] ?? fallbackTitle ?? 'Caller',
      'callerPhoto': data['callerPhoto'],
      'token': data['token'],
      if (autoAccept) 'autoAccept': true,
    };
  }

  static Future<Map<String, dynamic>?> extractLaunchCallPayload() async {
    try {
      final plugin = FlutterLocalNotificationsPlugin();
      final launchDetails = await plugin.getNotificationAppLaunchDetails();
      if (launchDetails != null && launchDetails.didNotificationLaunchApp) {
        final resp = launchDetails.notificationResponse;
        final rawPayload = resp?.payload;
        if (rawPayload != null && rawPayload.isNotEmpty) {
          final decoded = jsonDecode(rawPayload);
          if (decoded is Map<String, dynamic> && matchesCurrentServerOrigin(decoded)) {
            final type = decoded['type']?.toString() ?? '';
            if (type == 'call' || type == 'video_call' || type == 'incoming_call') {
              if (resp?.actionId == 'decline_call') {
                await stopCallRingingAlert();
                return null;
              }
              _handledLaunchCallId = decoded['callId']?.toString();
              final autoAccept = resp?.actionId == 'accept_call';
              await cancelIncomingCallNotificationOnly();
              if (autoAccept) {
                try {
                  await FlutterRingtonePlayer().stop();
                } catch (_) {}
              }
              return _buildCallPayload(decoded, autoAccept: autoAccept);
            }
          }
        }
      }
    } catch (_) {}

    try {
      final initialMessage = await FirebaseMessaging.instance.getInitialMessage();
      if (initialMessage != null) {
        final data = initialMessage.data;
        final type = data['type']?.toString() ?? '';
        if ((type == 'call' || type == 'video_call' || type == 'incoming_call') &&
            matchesCurrentServerOrigin(data)) {
          _handledLaunchMessageId = initialMessage.messageId;
          _handledLaunchCallId = data['callId']?.toString();
          await cancelIncomingCallNotificationOnly();
          return _buildCallPayload(
            data,
            fallbackTitle: initialMessage.notification?.title,
          );
        }
      }
    } catch (_) {}

    return null;
  }

  FirebaseMessaging get _fcm => FirebaseMessaging.instance;
  final FlutterLocalNotificationsPlugin _local =
      FlutterLocalNotificationsPlugin();

  static const AndroidNotificationChannel _channel = AndroidNotificationChannel(
    'qapp_high_importance_channel',
    'Qapp Notifications',
    description: 'Messages, voice and video call alerts for Qapp',
    importance: Importance.max,
    playSound: true,
    enableVibration: true,
  );

  static Timer? _bgRingTimeout;

  static Future<FlutterLocalNotificationsPlugin> _initBackgroundPlugin() async {
    final plugin = FlutterLocalNotificationsPlugin();
    const androidInit = AndroidInitializationSettings('@mipmap/ic_launcher');
    const darwinInit = DarwinInitializationSettings();
    await plugin.initialize(
      settings: const InitializationSettings(android: androidInit, iOS: darwinInit),
    );
    final androidPlugin = plugin.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();
    if (androidPlugin != null) {
      await androidPlugin.createNotificationChannel(_qappCallRingChannel);
    }
    return plugin;
  }

  static Future<void> showBackgroundIncomingCall(Map<String, dynamic> data) async {
    try {
      final plugin = await _initBackgroundPlugin();
      final isVideo = data['type']?.toString() == 'video_call' ||
          data['callType']?.toString() == 'video';
      final isGroup = data['isGroup'] == true || data['isGroup']?.toString() == 'true';
      final callerName = (isGroup && (data['groupName']?.toString().isNotEmpty == true))
          ? data['groupName'].toString()
          : (data['callerName']?.toString().isNotEmpty == true
              ? data['callerName'].toString()
              : (data['title']?.toString() ?? 'Qapp Caller'));
      final callBody = isVideo
          ? (isGroup ? 'Incoming Group Video Call...' : 'Incoming Video Call...')
          : (isGroup ? 'Incoming Group Voice Call...' : 'Incoming Voice Call...');

      try {
        await FlutterRingtonePlayer().playRingtone(
          looping: true,
          volume: 1.0,
          asAlarm: true,
        );
      } catch (_) {}

      final androidDetails = AndroidNotificationDetails(
        _qappCallRingChannel.id,
        _qappCallRingChannel.name,
        channelDescription: _qappCallRingChannel.description,
        importance: Importance.max,
        priority: Priority.max,
        category: AndroidNotificationCategory.call,
        fullScreenIntent: true,
        ongoing: true,
        autoCancel: true,
        playSound: true,
        enableVibration: true,
        additionalFlags: Int32List.fromList(<int>[4]), // Notification.FLAG_INSISTENT
        audioAttributesUsage: AudioAttributesUsage.notificationRingtone,
        icon: '@mipmap/ic_launcher',
        actions: const <AndroidNotificationAction>[
          AndroidNotificationAction(
            'accept_call',
            'Answer',
            showsUserInterface: true,
            cancelNotification: true,
          ),
          AndroidNotificationAction(
            'decline_call',
            'Decline',
            showsUserInterface: false,
            cancelNotification: true,
          ),
        ],
      );
      const darwinDetails = DarwinNotificationDetails(
        presentAlert: true,
        presentBadge: true,
        presentSound: true,
      );

      await plugin.show(
        id: _incomingCallNotifId,
        title: callerName,
        body: callBody,
        notificationDetails: NotificationDetails(android: androidDetails, iOS: darwinDetails),
        payload: jsonEncode(data),
      );

      _bgRingTimeout?.cancel();
      _bgRingTimeout = Timer(const Duration(seconds: 34), () {
        stopCallRingingAlert();
      });
    } catch (e) {
      debugPrint('⚠️ [FCM BG CALL] Error showing ringing call alert: $e');
    }
  }

  static Future<void> cancelIncomingCallNotificationOnly() async {
    _bgRingTimeout?.cancel();
    try {
      await instance._local.cancel(id: _incomingCallNotifId);
    } catch (_) {}
    try {
      final plugin = FlutterLocalNotificationsPlugin();
      await plugin.cancel(id: _incomingCallNotifId);
    } catch (_) {}
  }

  static Future<void> stopCallRingingAlert() async {
    _bgRingTimeout?.cancel();
    try {
      await FlutterRingtonePlayer().stop();
    } catch (_) {}
    await cancelIncomingCallNotificationOnly();
  }

  bool _initialized = false;

  Future<void> initialize() async {
    if (_initialized) return;
    _initialized = true;

    try {
      await Firebase.initializeApp();
    } catch (e) {
      debugPrint('⚠️ [FCM] Firebase.initializeApp() error: $e');
      return;
    }

    // Set background messaging handler
    FirebaseMessaging.onBackgroundMessage(_firebaseMessagingBackgroundHandler);

    // Request permissions
    await _requestPermissions();

    // Setup local notifications
    await _setupLocalNotifications();

    // Sync device token
    await syncDeviceToken();

    // Listen for refreshed token
    // ignore: deprecated_member_use
    _fcm.onTokenRefresh.listen((newToken) {
      debugPrint('⚡ [FCM] Token refreshed: $newToken');
      syncDeviceToken(explicitToken: newToken);
    });

    // Handle foreground notifications
    FirebaseMessaging.onMessage.listen((RemoteMessage message) {
      debugPrint('⚡ [FCM FG] Foreground message received: ${message.notification?.title}');
      final data = message.data;
      if (!matchesCurrentServerOrigin(data)) {
        debugPrint('🚫 [FCM FG] Ignored push from different server origin');
        return;
      }
      final type = data['type']?.toString();
      if (type == 'call_ended' || type == 'call_cancelled' || type == 'call_declined') {
        stopCallRingingAlert();
        ChatSocketService.instance.notifyRemoteCallEnded(Map<String, dynamic>.from(data));
        return;
      }
      if (type == 'call' || type == 'video_call' || type == 'incoming_call') {
        CallManagerService.instance.handleIncomingCall(
          _buildCallPayload(
            data,
            fallbackTitle: message.notification?.title,
          ),
        );
        return;
      }
      if (type != null && type.startsWith('moderation_')) {
        showModerationAlertNotification(data);
        if (type == 'moderation_spam_warning') {
          AccountModerationService.instance.handleLiveWarning(data);
        } else {
          _showInAppModerationDialog(data);
        }
        return;
      }
      _showLocalNotification(message);
    });

    // Handle notification tap when app opened from background
    FirebaseMessaging.onMessageOpenedApp.listen((RemoteMessage message) {
      debugPrint('⚡ [FCM OPEN] App opened from notification: ${message.data}');
      if (!matchesCurrentServerOrigin(message.data)) return;
      _handleNotificationClick(message.data);
    });

    // Handle notification click if app was launched from terminated state
    final initialMessage = await _fcm.getInitialMessage();
    if (initialMessage != null) {
      final isDuplicateCall = (_handledLaunchMessageId != null &&
              initialMessage.messageId == _handledLaunchMessageId) ||
          (_handledLaunchCallId != null &&
              initialMessage.data['callId']?.toString() == _handledLaunchCallId);
      _handledLaunchMessageId = null;
      _handledLaunchCallId = null;
      if (!isDuplicateCall && matchesCurrentServerOrigin(initialMessage.data)) {
        _handleNotificationClick(initialMessage.data);
      }
    }
  }

  Future<void> _requestPermissions() async {
    try {
      final settings = await _fcm.requestPermission(
        alert: true,
        badge: true,
        sound: true,
        provisional: false,
      );
      debugPrint('⚡ [FCM] Authorization status: ${settings.authorizationStatus}');

      await _fcm.setForegroundNotificationPresentationOptions(
        alert: true,
        badge: true,
        sound: true,
      );
    } catch (e) {
      debugPrint('⚠️ [FCM] Permission request error: $e');
    }
  }

  Future<void> _setupLocalNotifications() async {
    const androidInit = AndroidInitializationSettings('@mipmap/ic_launcher');
    const darwinInit = DarwinInitializationSettings(
      requestAlertPermission: false,
      requestBadgePermission: false,
      requestSoundPermission: false,
    );

    const initSettings = InitializationSettings(
      android: androidInit,
      iOS: darwinInit,
    );

    await _local.initialize(
      settings: initSettings,
      onDidReceiveNotificationResponse: (response) {
        if (response.payload != null && response.payload!.isNotEmpty) {
          try {
            final data = jsonDecode(response.payload!) as Map<String, dynamic>;
            if (response.actionId == 'decline_call') {
              stopCallRingingAlert();
              final cId = data['callId']?.toString() ?? '';
              final rId = data['roomId']?.toString();
              final callerId = data['callerId']?.toString() ?? '';
              ChatSocketService.instance.declineCall(
                callId: cId,
                callerId: callerId,
                roomId: rId,
              );
              CallViewModel.instance.rejectCall(
                callId: cId,
                callerId: callerId,
                roomId: rId,
              );
              return;
            }
            cancelIncomingCallNotificationOnly();
            _handleNotificationClick(
              data,
              autoAccept: response.actionId == 'accept_call',
            );
          } catch (_) {}
        }
      },
    );

    final androidPlugin = _local
        .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin>();
    if (androidPlugin != null) {
      await androidPlugin.createNotificationChannel(_channel);
      await androidPlugin.createNotificationChannel(_qappCallRingChannel);
      await androidPlugin.createNotificationChannel(_qappModerationChannel);
      try {
        await androidPlugin.requestNotificationsPermission();
        await androidPlugin.requestFullScreenIntentPermission();
      } catch (_) {}
    }
  }

  Future<String?> getCurrentToken() async {
    try {
      return await _fcm.getToken();
    } catch (_) {
      return null;
    }
  }

  /// Distinct color-coded system notification for Ban / Temp Ban / Spam Warning / Unban
  static Future<void> showModerationAlertNotification(
    Map<String, dynamic> data,
  ) async {
    try {
      final plugin = FlutterLocalNotificationsPlugin();
      const androidInit = AndroidInitializationSettings('@mipmap/ic_launcher');
      const iosInit = DarwinInitializationSettings();
      await plugin.initialize(
        settings: const InitializationSettings(
          android: androidInit,
          iOS: iosInit,
        ),
      );

      final androidPlugin = plugin.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();
      await androidPlugin?.createNotificationChannel(_qappModerationChannel);

      final type = data['type']?.toString() ?? 'moderation_spam_warning';
      final title = data['title']?.toString() ?? 'Qapp Security Notice';
      final body = data['body']?.toString() ??
          data['reason']?.toString() ??
          'There is an important moderation update on your Qapp account.';

      Color accentColor = const Color(0xFFF59E0B); // Amber for spam/warning
      String subText = 'Qapp Spam & Safety Alert';
      if (type == 'moderation_ban') {
        accentColor = const Color(0xFFDC2626); // Red for permanent ban
        subText = 'Account Banned • Security';
      } else if (type == 'moderation_temp_ban' || type == 'moderation_block') {
        accentColor = const Color(0xFFEA580C); // Deep Orange for temp ban/block
        subText = 'Account Restricted • Security';
      } else if (type == 'moderation_unban') {
        accentColor = const Color(0xFF10B981); // Emerald Green for unban
        subText = 'Account Restored • Qapp';
      }

      final androidDetails = AndroidNotificationDetails(
        _qappModerationChannel.id,
        _qappModerationChannel.name,
        channelDescription: _qappModerationChannel.description,
        importance: Importance.max,
        priority: Priority.max,
        color: accentColor,
        colorized: true,
        subText: subText,
        category: AndroidNotificationCategory.status,
        styleInformation: BigTextStyleInformation(
          body,
          contentTitle: title,
          summaryText: subText,
        ),
        icon: '@mipmap/ic_launcher',
      );

      final notifId = 8000 + (DateTime.now().millisecondsSinceEpoch % 900);
      await plugin.show(
        id: notifId,
        title: title,
        body: body,
        notificationDetails: NotificationDetails(
          android: androidDetails,
          iOS: const DarwinNotificationDetails(
            presentAlert: true,
            presentBadge: true,
            presentSound: true,
          ),
        ),
        payload: jsonEncode(data),
      );
    } catch (e) {
      debugPrint('⚠️ [FCM] showModerationAlertNotification error: $e');
    }
  }

  static void _showInAppModerationDialog(Map<String, dynamic> data) {
    final ctx = GlobalVariable.navState.currentContext;
    if (ctx == null) return;
    final type = data['type']?.toString() ?? 'moderation_spam_warning';
    final title = data['title']?.toString() ?? 'Account Security Notice';
    final body = data['body']?.toString() ??
        data['reason']?.toString() ??
        'An admin moderation action was applied to your account.';

    Color badgeColor = const Color(0xFFF59E0B);
    IconData icon = Icons.warning_amber_rounded;
    if (type == 'moderation_ban') {
      badgeColor = const Color(0xFFDC2626);
      icon = Icons.gpp_bad_rounded;
    } else if (type == 'moderation_temp_ban' || type == 'moderation_block') {
      badgeColor = const Color(0xFFEA580C);
      icon = Icons.timer_off_rounded;
    } else if (type == 'moderation_unban') {
      badgeColor = const Color(0xFF10B981);
      icon = Icons.verified_user_rounded;
    }

    showDialog<void>(
      context: ctx,
      barrierDismissible: type != 'moderation_ban',
      builder: (dCtx) => AlertDialog(
        backgroundColor: const Color(0xFF111B21),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(color: badgeColor.withValues(alpha: 0.6), width: 1.5),
        ),
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: badgeColor.withValues(alpha: 0.16),
                shape: BoxShape.circle,
              ),
              child: Icon(icon, color: badgeColor, size: 24),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                title,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ],
        ),
        content: Text(
          body,
          style: const TextStyle(
            color: Colors.white70,
            fontSize: 13.5,
            height: 1.45,
          ),
        ),
        actions: [
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: badgeColor,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            onPressed: () => Navigator.of(dCtx).pop(),
            child: const Text('OK', style: TextStyle(fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );
  }

  Future<void> syncDeviceToken({String? explicitToken}) async {
    try {
      // ignore: deprecated_member_use
      final token = explicitToken ?? await _fcm.getToken();
      if (token == null || token.isEmpty) return;

      debugPrint('⚡ [FCM] Device Token: $token');

      final accessToken = await TokenStorage.getAccessToken();
      if (accessToken == null || accessToken.isEmpty) {
        // Will be synced once user logs in
        return;
      }

      final platform = Platform.isIOS ? 'ios' : 'android';
      await ApiBaseService().postRequest(
        AppConstants.deviceTokenApi,
        {
          'token': token,
          'platform': platform,
          'serverUrl': AppConstants.baseUrl,
        },
      );
      debugPrint('📲 [FCM] Device token registered successfully with backend!');
    } catch (e) {
      debugPrint('⚠️ [FCM] Error syncing device token: $e');
    }
  }

  void _showLocalNotification(RemoteMessage message) async {
    final data = message.data;
    final type = data['type']?.toString() ?? 'chat_message';
    final isCall = type == 'call' || type == 'video_call' || type == 'incoming_call';

    // Check if user disabled notifications in profile settings (calls bypass mute)
    try {
      final prefs = await SharedPreferences.getInstance();
      final enabled = prefs.getBool('app_notifications_enabled') ?? true;
      if (!enabled && !isCall) {
        debugPrint('🔇 [FCM] Notification suppressed by user app settings');
        return;
      }

      final chatId = data['chatId']?.toString();
      final senderId = data['senderId']?.toString();

      final blockedList = prefs.getStringList('qapp_blocked_users') ?? [];
      if ((chatId != null && blockedList.contains(chatId)) ||
          (senderId != null && blockedList.contains(senderId))) {
        debugPrint('🚫 [FCM] Notification suppressed because user is blocked in prefs');
        return;
      }

      final mutedList = prefs.getStringList('qapp_muted_threads') ?? [];
      if (!isCall && ((chatId != null && mutedList.contains(chatId)) ||
          (senderId != null && mutedList.contains(senderId)))) {
        debugPrint('🔇 [FCM] Notification suppressed because chat thread is muted in prefs');
        return;
      }
    } catch (_) {}

    final notification = message.notification;

    final chatId = data['chatId']?.toString();
    final senderId = data['senderId']?.toString();

    // Suppress notification if user is actively in this chat screen
    if (ChatOpenScreen.activeChatId != null &&
        (ChatOpenScreen.activeChatId == chatId || ChatOpenScreen.activeChatId == senderId)) {
      debugPrint('🔇 [FCM] Notification suppressed because user is currently inside this chat');
      return;
    }

    // Suppress notification if thread is blocked or muted
    if (chatId != null || senderId != null) {
      final isBlockedOrMuted = ChatBook.instance.threads.any((t) =>
          ((chatId != null && t.chatId == chatId) ||
           (senderId != null && t.peerId == senderId)) &&
          (t.blocked || t.blockedByPeer || (!isCall && t.muted)));
      if (isBlockedOrMuted) {
        debugPrint('🚫 [FCM] Notification suppressed because chat thread is blocked or muted');
        return;
      }
    }

    final title = notification?.title ?? data['senderName'] ?? 'Qapp';
    String body = notification?.body ?? data['body'] ?? 'New message';

    final kind = data['kind']?.toString() ?? 'text';

    if (type == 'call') {
      body = '📞 Incoming voice call...';
    } else if (type == 'video_call') {
      body = '📹 Incoming video call...';
    } else if (type == 'status_like') {
      body = notification?.body ?? data['body'] ?? 'Liked your status ❤️';
    } else if (type == 'message_reaction') {
      body = notification?.body ?? data['body'] ?? 'Reacted to your message';
    } else if (kind == 'image') {
      body = '📷 Photo';
    } else if (kind == 'video') {
      body = '🎥 Video';
    } else if (kind == 'audio') {
      body = '🎵 Voice message';
    } else if (kind == 'pdf' || kind == 'doc') {
      body = '📄 Document';
    }

    final androidDetails = AndroidNotificationDetails(
      _channel.id,
      _channel.name,
      channelDescription: _channel.description,
      importance: Importance.max,
      priority: Priority.high,
      playSound: true,
      enableVibration: true,
      icon: '@mipmap/ic_launcher',
    );

    const darwinDetails = DarwinNotificationDetails(
      presentAlert: true,
      presentBadge: true,
      presentSound: true,
    );

    final details = NotificationDetails(
      android: androidDetails,
      iOS: darwinDetails,
    );

    final notificationId = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    _local.show(
      id: notificationId,
      title: title,
      body: body,
      notificationDetails: details,
      payload: jsonEncode(data),
    );
  }

  Future<void> showNotificationFromData(Map<String, dynamic> data) async {
    if (!matchesCurrentServerOrigin(data)) {
      debugPrint('🚫 [FCM] Suppressed notification from different server origin');
      return;
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      final enabled = prefs.getBool('app_notifications_enabled') ?? true;
      if (!enabled) return;

      final chatId = data['chatId']?.toString();
      final senderId = data['senderId']?.toString();

      // Suppress notification if user is actively in this chat screen
      if (ChatOpenScreen.activeChatId != null &&
          (ChatOpenScreen.activeChatId == chatId || ChatOpenScreen.activeChatId == senderId)) {
        return;
      }

      final blockedList = prefs.getStringList('qapp_blocked_users') ?? [];
      if ((chatId != null && blockedList.contains(chatId)) ||
          (senderId != null && blockedList.contains(senderId))) {
        return;
      }

      if (chatId != null || senderId != null) {
        final isBlocked = ChatBook.instance.threads.any((t) =>
            ((chatId != null && t.chatId == chatId) ||
             (senderId != null && t.peerId == senderId)) &&
            (t.blocked || t.blockedByPeer));
        if (isBlocked) return;
      }

      final mutedList = prefs.getStringList('qapp_muted_threads') ?? [];
      if ((chatId != null && mutedList.contains(chatId)) ||
          (senderId != null && mutedList.contains(senderId))) {
        return;
      }

      final title = data['title']?.toString() ?? data['senderName']?.toString() ?? 'Qapp';
      final body = data['body']?.toString() ?? 'New notification';

      final androidDetails = AndroidNotificationDetails(
        _channel.id,
        _channel.name,
        channelDescription: _channel.description,
        importance: Importance.max,
        priority: Priority.high,
        playSound: true,
        enableVibration: true,
        icon: '@mipmap/ic_launcher',
      );

      const darwinDetails = DarwinNotificationDetails(
        presentAlert: true,
        presentBadge: true,
        presentSound: true,
      );

      final details = NotificationDetails(
        android: androidDetails,
        iOS: darwinDetails,
      );

      final notificationId = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      await _local.show(
        id: notificationId,
        title: title,
        body: body,
        notificationDetails: details,
        payload: jsonEncode(data),
      );
    } catch (_) {}
  }

  void _handleNotificationClick(
    Map<String, dynamic> data, {
    bool autoAccept = false,
  }) {
    debugPrint('⚡ [FCM CLICK] Navigating for data: $data');
    if (!matchesCurrentServerOrigin(data)) return;
    final type = data['type']?.toString();
    if (type == 'call' || type == 'video_call' || type == 'incoming_call') {
      CallManagerService.instance.handleIncomingCall(
        _buildCallPayload(data, autoAccept: autoAccept),
      );
      return;
    }
    if (type != null && type.startsWith('moderation_')) {
      AccountModerationService.instance.checkPendingWarnings();
      return;
    }

    final chatId = data['chatId']?.toString();
    final senderId = data['senderId']?.toString();
    final senderName = data['senderName']?.toString() ?? data['title']?.toString() ?? 'Chat';

    if (chatId == null && senderId == null) return;

    ChatThread? found;
    for (final t in ChatBook.instance.threads) {
      if ((chatId != null && t.chatId == chatId) ||
          (senderId != null && t.peerId == senderId)) {
        found = t;
        break;
      }
    }

    final thread = found ??
        ChatThread(
          chatId: chatId,
          peerId: senderId,
          name: senderName,
          header: senderName,
          time: '',
          preview: '',
          colorIndex: 2,
          phone: '',
          about: '',
          messages: [],
        );

    GlobalVariable.navState.currentState?.push(qRoute(ChatOpenScreen(thread: thread)));
  }
}
