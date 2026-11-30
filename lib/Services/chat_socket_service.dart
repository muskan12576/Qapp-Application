import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:socket_io_client/socket_io_client.dart' as io;
import 'package:qapp/Utills/app_constants.dart';
import 'package:qapp/Utills/token_storage.dart';
import 'package:qapp/Services/api_service.dart';
import 'package:qapp/l10n/app_lang.dart';

class ChatSocketService {
  ChatSocketService._() {
    ApiBaseService.onTokenRefreshed = () {
      debugPrint('⚡ [SOCKET] Token refreshed by API, reconnecting socket...');
      reconnect();
    };
    AppLang.instance.addListener(() {
      if (_isConnected) {
        debugPrint('⚡ [SOCKET] App language changed to ${AppLang.instance.code}, reconnecting socket...');
        reconnect();
      }
    });
  }
  static final ChatSocketService instance = ChatSocketService._();
  io.Socket? _socket;
  bool _isConnected = false;
  bool _isConnecting = false;
  bool _isRefreshingToken = false;
  DateTime? _lastRefreshAttempt;
  Timer? _reconnectDebounce;
  final List<String> _recentlyEndedCallIds = [];
  bool Function(String? callId, String? roomId)? isGroupCallChecker;

  bool _isGroupCallPayload(Map<String, dynamic> map) {
    if (map['isGroup'] == true || map['isGroup']?.toString() == 'true') {
      return true;
    }
    final cId = map['callId']?.toString();
    final rId = (map['roomId'] ?? map['channelName'])?.toString();
    return isGroupCallChecker?.call(cId, rId) ?? false;
  }

  void clearEndedCall(String? callId, [String? roomId]) {
    for (final raw in [callId, roomId]) {
      final s = raw?.toString().trim() ?? '';
      if (s.isNotEmpty) {
        _recentlyEndedCallIds.remove(s);
      }
    }
  }

  void _recordEndedCall(dynamic callId, [dynamic roomId]) {
    for (final raw in [callId, roomId]) {
      final s = raw?.toString().trim() ?? '';
      if (s.isNotEmpty && !_recentlyEndedCallIds.contains(s)) {
        _recentlyEndedCallIds.add(s);
        if (_recentlyEndedCallIds.length > 50) {
          _recentlyEndedCallIds.removeAt(0);
        }
      }
    }
  }

  bool isCallEnded(String? callId, [String? roomId]) {
    if (callId != null && callId.isNotEmpty && _recentlyEndedCallIds.contains(callId)) {
      return true;
    }
    if (roomId != null && roomId.isNotEmpty && _recentlyEndedCallIds.contains(roomId)) {
      return true;
    }
    return false;
  }

  bool get isConnected => _isConnected;
  io.Socket? get socket => _socket;

  // Stream controllers for real-time events
  final _messageStream = StreamController<Map<String, dynamic>>.broadcast();
  final _deliveredStream = StreamController<Map<String, dynamic>>.broadcast();
  final _readStream = StreamController<Map<String, dynamic>>.broadcast();
  final _typingStream = StreamController<Map<String, dynamic>>.broadcast();
  final _stopTypingStream = StreamController<Map<String, dynamic>>.broadcast();
  final _userOnlineStream = StreamController<Map<String, dynamic>>.broadcast();
  final _userOfflineStream = StreamController<Map<String, dynamic>>.broadcast();
  final _messageDeletedStream =
      StreamController<Map<String, dynamic>>.broadcast();
  final _messageEditedStream =
      StreamController<Map<String, dynamic>>.broadcast();
  final _messageReactionStream =
      StreamController<Map<String, dynamic>>.broadcast();
  final _activityNotificationStream =
      StreamController<Map<String, dynamic>>.broadcast();
  final _incomingCallStream =
      StreamController<Map<String, dynamic>>.broadcast();
  final _callEndedStream =
      StreamController<Map<String, dynamic>>.broadcast();
  final _callDeclinedStream =
      StreamController<Map<String, dynamic>>.broadcast();
  final _callAcceptedStream =
      StreamController<Map<String, dynamic>>.broadcast();
  final _callBusyStream =
      StreamController<Map<String, dynamic>>.broadcast();
  final _participantJoinedStream =
      StreamController<Map<String, dynamic>>.broadcast();
  final _participantLeftStream =
      StreamController<Map<String, dynamic>>.broadcast();
  final _groupUpdatedStream =
      StreamController<Map<String, dynamic>>.broadcast();
  final _accountSuspendedStream =
      StreamController<Map<String, dynamic>>.broadcast();
  final _systemWarningStream =
      StreamController<Map<String, dynamic>>.broadcast();

  Stream<Map<String, dynamic>> get onMessage => _messageStream.stream;
  Stream<Map<String, dynamic>> get onDelivered => _deliveredStream.stream;
  Stream<Map<String, dynamic>> get onRead => _readStream.stream;
  Stream<Map<String, dynamic>> get onTyping => _typingStream.stream;
  Stream<Map<String, dynamic>> get onStopTyping => _stopTypingStream.stream;
  Stream<Map<String, dynamic>> get onUserOnline => _userOnlineStream.stream;
  Stream<Map<String, dynamic>> get onUserOffline => _userOfflineStream.stream;
  Stream<Map<String, dynamic>> get onMessageDeleted =>
      _messageDeletedStream.stream;
  Stream<Map<String, dynamic>> get onMessageEdited =>
      _messageEditedStream.stream;
  Stream<Map<String, dynamic>> get onMessageReaction =>
      _messageReactionStream.stream;
  Stream<Map<String, dynamic>> get onActivityNotification =>
      _activityNotificationStream.stream;
  Stream<Map<String, dynamic>> get onIncomingCall =>
      _incomingCallStream.stream;
  Stream<Map<String, dynamic>> get onCallEnded =>
      _callEndedStream.stream;
  Stream<Map<String, dynamic>> get onCallDeclined =>
      _callDeclinedStream.stream;
  Stream<Map<String, dynamic>> get onCallAccepted =>
      _callAcceptedStream.stream;
  Stream<Map<String, dynamic>> get onCallBusy =>
      _callBusyStream.stream;
  Stream<Map<String, dynamic>> get onParticipantJoined =>
      _participantJoinedStream.stream;
  Stream<Map<String, dynamic>> get onParticipantLeft =>
      _participantLeftStream.stream;
  Stream<Map<String, dynamic>> get onGroupUpdated =>
      _groupUpdatedStream.stream;
  Stream<Map<String, dynamic>> get onAccountSuspended =>
      _accountSuspendedStream.stream;
  Stream<Map<String, dynamic>> get onSystemWarning =>
      _systemWarningStream.stream;

  Future<void> reconnect() async {
    _reconnectDebounce?.cancel();
    final completer = Completer<void>();
    _reconnectDebounce = Timer(const Duration(milliseconds: 300), () async {
      disconnect();
      await connect();
      if (!completer.isCompleted) completer.complete();
    });
    return completer.future;
  }

  Future<void> connect() async {
    if (_isConnecting) return;
    if (_socket != null && _isConnected) return;

    _isConnecting = true;
    try {
      final token = await TokenStorage.getAccessToken();
      if (token == null || token.isEmpty) {
        debugPrint('⚡ [SOCKET] Access token not found in storage');
        return;
      }

      disconnect();

      final options = io.OptionBuilder()
          .setTransports(['websocket', 'polling'])
          .enableForceNew()
          .disableMultiplex()
          .enableAutoConnect()
          .enableReconnection()
          .setReconnectionDelay(1500)
          .setReconnectionDelayMax(5000)
          .setReconnectionAttempts(999999)
          .setAuth({'token': token, 'lang': AppLang.instance.code})
          .setQuery({'token': token, 'lang': AppLang.instance.code})
          .build();

      _socket = io.io(AppConstants.baseUrl, options);

      _socket!.onConnect((_) {
        _isConnected = true;
        _isConnecting = false;
        debugPrint(
          '⚡ [SOCKET] Connected successfully to: ${AppConstants.baseUrl}',
        );
        _socket?.emit('user_active', {});
      });

      _socket!.onDisconnect((reason) {
        _isConnected = false;
        _isConnecting = false;
        debugPrint('⚡ [SOCKET] Disconnected: $reason');
      });

      _socket!.onConnectError((err) async {
        _isConnected = false;
        _isConnecting = false;
        debugPrint('⚡ [SOCKET] Connect error: $err');

        final errStr = err.toString().toLowerCase();
        if (errStr.contains('suspended') ||
            errStr.contains('banned') ||
            errStr.contains('blocked')) {
          disconnect();
          _accountSuspendedStream.add({
            'reason': 'Your account has been suspended or blocked.',
          });
          return;
        }
        if (errStr.contains('invalid or expired token') ||
            errStr.contains('jwt expired') ||
            errStr.contains('authentication')) {
          _socket?.disconnect();

          final now = DateTime.now();
          if (_isRefreshingToken ||
              (_lastRefreshAttempt != null &&
                  now.difference(_lastRefreshAttempt!).inSeconds < 10)) {
            debugPrint(
              '⚡ [SOCKET] Refresh already running or in 10s cooldown, skipping.',
            );
            return;
          }

          _isRefreshingToken = true;
          _lastRefreshAttempt = now;
          debugPrint('⚡ [SOCKET] Token expired, requesting refresh...');
          try {
            await ApiBaseService().refreshAccess();
          } catch (e) {
            debugPrint('⚡ [SOCKET] Refresh token failed: $e');
            disconnect();
          } finally {
            _isRefreshingToken = false;
          }
        }
      });

      // Receive message
      _socket!.on('receive_message', (data) {
        debugPrint('⚡ [SOCKET RECV] receive_message: $data');
        if (data is Map) {
          _messageStream.add(Map<String, dynamic>.from(data));
        }
      });

      // Message sent ack
      _socket!.on('message_sent', (data) {
        debugPrint('⚡ [SOCKET RECV] message_sent (Ack): $data');
        if (data is Map && data['message'] is Map) {
          _messageStream.add(Map<String, dynamic>.from(data['message']));
        }
      });

      // Message delivered (Double tick)
      _socket!.on('message_delivered', (data) {
        debugPrint('⚡ [SOCKET RECV] message_delivered (Double Tick): $data');
        if (data is Map) {
          _deliveredStream.add(Map<String, dynamic>.from(data));
        }
      });

      // Message read (Blue double tick)
      _socket!.on('message_read', (data) {
        debugPrint('⚡ [SOCKET RECV] message_read (Blue Tick): $data');
        if (data is Map) {
          _readStream.add(Map<String, dynamic>.from(data));
        }
      });

      // Typing
      _socket!.on('typing', (data) {
        debugPrint('⚡ [SOCKET RECV] typing: $data');
        if (data is Map) {
          _typingStream.add(Map<String, dynamic>.from(data));
        }
      });

      _socket!.on('stop_typing', (data) {
        debugPrint('⚡ [SOCKET RECV] stop_typing: $data');
        if (data is Map) {
          _stopTypingStream.add(Map<String, dynamic>.from(data));
        }
      });

      // User online / offline
      _socket!.on('user_online', (data) {
        debugPrint('⚡ [SOCKET RECV] user_online: $data');
        if (data is Map) {
          _userOnlineStream.add(Map<String, dynamic>.from(data));
        }
      });

      _socket!.on('user_offline', (data) {
        debugPrint('⚡ [SOCKET RECV] user_offline: $data');
        if (data is Map) {
          _userOfflineStream.add(Map<String, dynamic>.from(data));
        }
      });

      // Message delete / edit
      _socket!.on('message_deleted', (data) {
        debugPrint('⚡ [SOCKET RECV] message_deleted: $data');
        if (data is Map) {
          _messageDeletedStream.add(Map<String, dynamic>.from(data));
        }
      });

      _socket!.on('message_edited', (data) {
        debugPrint('⚡ [SOCKET RECV] message_edited: $data');
        if (data is Map) {
          _messageEditedStream.add(Map<String, dynamic>.from(data));
        }
      });

      _socket!.on('message:reaction', (data) {
        debugPrint('⚡ [SOCKET RECV] message:reaction: $data');
        if (data is Map) {
          _messageReactionStream.add(Map<String, dynamic>.from(data));
        }
      });

      _socket!.on('notification:activity', (data) {
        debugPrint('⚡ [SOCKET RECV] notification:activity: $data');
        if (data is Map) {
          _activityNotificationStream.add(Map<String, dynamic>.from(data));
        }
      });

      _socket!.on('account_suspended', (data) {
        debugPrint('⚡ [SOCKET RECV] account_suspended: $data');
        if (data is Map) {
          _accountSuspendedStream.add(Map<String, dynamic>.from(data));
        } else {
          _accountSuspendedStream.add({
            'reason': 'Your account has been suspended or blocked.',
          });
        }
      });

      _socket!.on('system_warning', (data) {
        debugPrint('⚡ [SOCKET RECV] system_warning: $data');
        if (data is Map) {
          _systemWarningStream.add(Map<String, dynamic>.from(data));
        }
      });

      _socket!.on('incoming_call', (data) {
        debugPrint('⚡ [SOCKET RECV] incoming_call: $data');
        if (data is Map) {
          final map = Map<String, dynamic>.from(data);
          final resolvedRoom = (map['roomId'] ?? map['room_id'] ?? map['channelName'] ?? map['channel'])?.toString();
          if (resolvedRoom != null && resolvedRoom.isNotEmpty) {
            map['roomId'] = resolvedRoom;
            map['channelName'] = resolvedRoom;
          }
          _incomingCallStream.add(map);
        }
      });

      _socket!.on('call:incoming', (data) {
        debugPrint('⚡ [SOCKET RECV] call:incoming (Agora): $data');
        if (data is Map) {
          final map = Map<String, dynamic>.from(data);
          final resolvedRoom = (map['roomId'] ?? map['room_id'] ?? map['channelName'] ?? map['channel'])?.toString();
          if (resolvedRoom != null && resolvedRoom.isNotEmpty) {
            map['roomId'] = resolvedRoom;
            map['channelName'] = resolvedRoom;
          }
          _incomingCallStream.add(map);
        }
      });

      _socket!.on('group-call:invite', (data) {
        debugPrint('⚡ [SOCKET RECV] group-call:invite: $data');
        if (data is Map) {
          final map = Map<String, dynamic>.from(data);
          map['isGroup'] = true;
          final resolvedRoom = (map['roomId'] ?? map['room_id'] ?? map['channelName'] ?? map['channel'])?.toString();
          if (resolvedRoom != null && resolvedRoom.isNotEmpty) {
            map['roomId'] = resolvedRoom;
            map['channelName'] = resolvedRoom;
          }
          _incomingCallStream.add(map);
        }
      });

      _socket!.on('call:accept', (data) {
        debugPrint('⚡ [SOCKET RECV] call:accept (Agora): $data');
        if (data is Map) {
          _callAcceptedStream.add(Map<String, dynamic>.from(data));
        }
      });

      _socket!.on('call_accepted', (data) {
        debugPrint('⚡ [SOCKET RECV] call_accepted: $data');
        if (data is Map) {
          _callAcceptedStream.add(Map<String, dynamic>.from(data));
        }
      });

      _socket!.on('call:busy', (data) {
        debugPrint('⚡ [SOCKET RECV] call:busy (Agora): $data');
        if (data is Map) {
          _callBusyStream.add(Map<String, dynamic>.from(data));
        }
      });

      _socket!.on('call:participant-joined', (data) {
        debugPrint('⚡ [SOCKET RECV] call:participant-joined (Agora): $data');
        if (data is Map) {
          _participantJoinedStream.add(Map<String, dynamic>.from(data));
        }
      });

      _socket!.on('group-call:participant-joined', (data) {
        debugPrint('⚡ [SOCKET RECV] group-call:participant-joined: $data');
        if (data is Map) {
          _participantJoinedStream.add(Map<String, dynamic>.from(data));
        }
      });

      _socket!.on('call:participant-left', (data) {
        debugPrint('⚡ [SOCKET RECV] call:participant-left (Agora): $data');
        if (data is Map) {
          _participantLeftStream.add(Map<String, dynamic>.from(data));
        }
      });

      _socket!.on('group-call:participant-left', (data) {
        debugPrint('⚡ [SOCKET RECV] group-call:participant-left: $data');
        if (data is Map) {
          _participantLeftStream.add(Map<String, dynamic>.from(data));
        }
      });

      _socket!.on('call_ended', (data) {
        debugPrint('⚡ [SOCKET RECV] call_ended: $data');
        if (data is Map) {
          final map = Map<String, dynamic>.from(data);
          if (map['participantLeftOnly'] == true || map['leftBy'] != null) {
            _participantLeftStream.add(map);
            return;
          }
          _recordEndedCall(map['callId'], map['roomId'] ?? map['channelName']);
          _callEndedStream.add(map);
        }
      });

      _socket!.on('call:ended', (data) {
        debugPrint('⚡ [SOCKET RECV] call:ended (Agora): $data');
        if (data is Map) {
          final map = Map<String, dynamic>.from(data);
          if (map['participantLeftOnly'] == true || map['leftBy'] != null) {
            _participantLeftStream.add(map);
            return;
          }
          _recordEndedCall(map['callId'], map['roomId'] ?? map['channelName']);
          _callEndedStream.add(map);
        }
      });

      _socket!.on('group-call:ended', (data) {
        debugPrint('⚡ [SOCKET RECV] group-call:ended: $data');
        if (data is Map) {
          final map = Map<String, dynamic>.from(data);
          map['isGroup'] = true;
          _recordEndedCall(map['callId'], map['roomId'] ?? map['channelName']);
          _callEndedStream.add(map);
        }
      });

      _socket!.on('call_rejected', (data) {
        debugPrint('⚡ [SOCKET RECV] call_rejected: $data');
        if (data is Map) {
          final map = Map<String, dynamic>.from(data);
          if (!_isGroupCallPayload(map)) {
            _recordEndedCall(map['callId'], map['roomId']);
          }
          _callDeclinedStream.add(map);
        }
      });

      _socket!.on('call:reject', (data) {
        debugPrint('⚡ [SOCKET RECV] call:reject (Agora): $data');
        if (data is Map) {
          final map = Map<String, dynamic>.from(data);
          if (!_isGroupCallPayload(map)) {
            _recordEndedCall(map['callId'], map['roomId']);
          }
          _callDeclinedStream.add(map);
        }
      });

      _socket!.on('call_declined', (data) {
        debugPrint('⚡ [SOCKET RECV] call_declined: $data');
        if (data is Map) {
          final map = Map<String, dynamic>.from(data);
          if (!_isGroupCallPayload(map)) {
            _recordEndedCall(map['callId'], map['roomId']);
          }
          _callDeclinedStream.add(map);
        }
      });

      for (final evName in [
        'group_created',
        'group_added',
        'group_members_added',
        'group_member_removed',
        'group_member_left',
        'group_role_changed',
        'group_updated',
      ]) {
        _socket!.on(evName, (data) {
          debugPrint('⚡ [SOCKET RECV] $evName: $data');
          if (data is Map) {
            final map = Map<String, dynamic>.from(data);
            map['_event'] = evName;
            _groupUpdatedStream.add(map);
          }
        });
      }
    } catch (e) {
      debugPrint('⚡ [SOCKET] Error during connect: $e');
    } finally {
      _isConnecting = false;
    }
  }

  Future<bool> ensureConnected({Duration timeout = const Duration(seconds: 2)}) async {
    if (_socket != null && _isConnected) return true;
    await connect();
    final deadline = DateTime.now().add(timeout);
    while (!_isConnected && DateTime.now().isBefore(deadline)) {
      await Future.delayed(const Duration(milliseconds: 100));
    }
    return _isConnected;
  }

  void joinChat(String chatId) {
    debugPrint('⚡ [SOCKET EMIT] join: chatId=$chatId');
    _socket?.emit('join', {'chatId': chatId});
  }

  void sendMessage({
    required String chatId,
    String? recipientId,
    String? clientId,
    String kind = 'text',
    String body = '',
    String? replyTo,
    bool forwarded = false,
    Map<String, dynamic>? file,
  }) {
    final payload = <String, dynamic>{
      'chatId': chatId,
      'kind': kind,
      'body': body,
      'forwarded': forwarded,
    };
    if (recipientId != null) payload['recipientId'] = recipientId;
    if (clientId != null) payload['clientId'] = clientId;
    if (replyTo != null) payload['replyTo'] = replyTo;
    if (file != null) payload['file'] = file;

    debugPrint('⚡ [SOCKET EMIT] send_message: $payload');
    _socket?.emit('send_message', payload);
  }

  void markDelivered(String messageId, String chatId) {
    debugPrint('⚡ [SOCKET EMIT] message_delivered: messageId=$messageId');
    _socket?.emit('message_delivered', {
      'messageId': messageId,
      'chatId': chatId,
    });
  }

  void markRead(String chatId, [List<String>? messageIds]) {
    final payload = <String, dynamic>{'chatId': chatId};
    if (messageIds != null) payload['messageIds'] = messageIds;
    debugPrint('⚡ [SOCKET EMIT] message_read: $payload');
    _socket?.emit('message_read', payload);
  }

  void sendTyping(String chatId, [String? recipientId]) {
    final payload = <String, dynamic>{'chatId': chatId};
    if (recipientId != null) payload['recipientId'] = recipientId;
    _socket?.emit('typing', payload);
  }

  void sendStopTyping(String chatId, [String? recipientId]) {
    final payload = <String, dynamic>{'chatId': chatId};
    if (recipientId != null) payload['recipientId'] = recipientId;
    _socket?.emit('stop_typing', payload);
  }

  void editMessage(String messageId, String chatId, String newBody) {
    debugPrint('⚡ [SOCKET EMIT] message_edited: messageId=$messageId');
    _socket?.emit('message_edited', {
      'messageId': messageId,
      'chatId': chatId,
      'newBody': newBody,
    });
  }

  void deleteMessage(
    String messageId,
    String chatId, {
    bool deleteForEveryone = false,
  }) {
    debugPrint('⚡ [SOCKET EMIT] message_deleted: messageId=$messageId');
    _socket?.emit('message_deleted', {
      'messageId': messageId,
      'chatId': chatId,
      'deleteForEveryone': deleteForEveryone,
    });
  }

  void acceptCall({
    required String callId,
    required String callerId,
    String? channelName,
    String? userId,
    String? userName,
    bool isGroup = false,
  }) {
    final uid = (userId != null && userId.isNotEmpty)
        ? userId
        : TokenStorage.instance.userId;
    final uname = (userName != null && userName.isNotEmpty)
        ? userName
        : TokenStorage.instance.name;
    debugPrint('⚡ [SOCKET EMIT] call_accepted & call:accept: callId=$callId, callerId=$callerId, userId=$uid');
    _socket?.emit('call_accepted', {
      'callId': callId,
      'callerId': callerId,
      if (uid.isNotEmpty) 'userId': uid,
      if (uname.isNotEmpty) 'userName': uname,
      if (isGroup) 'isGroup': true,
      if (channelName != null) 'roomId': channelName,
      if (channelName != null) 'channelName': channelName,
    });
    if (channelName != null) {
      _socket?.emit('call:accept', {
        'callId': callId,
        'callerId': callerId,
        if (uid.isNotEmpty) 'userId': uid,
        if (uname.isNotEmpty) 'userName': uname,
        if (isGroup) 'isGroup': true,
        'channelName': channelName,
        'roomId': channelName,
      });
    }
  }

  void declineCall({
    required String callId,
    required String callerId,
    String? roomId,
    bool isGroup = false,
  }) {
    debugPrint('⚡ [SOCKET EMIT] decline_call & call:reject: callId=$callId, callerId=$callerId, isGroup=$isGroup');
    if (!isGroup && !isGroupCallCheckerSafe(callId, roomId)) {
      _recordEndedCall(callId, roomId);
    }
    _socket?.emit('decline_call', {
      'callId': callId,
      'callerId': callerId,
      if (roomId != null) 'roomId': roomId,
      if (isGroup) 'isGroup': true,
    });
    _socket?.emit('call:reject', {
      'callId': callId,
      'callerId': callerId,
      if (roomId != null) 'roomId': roomId,
      if (isGroup) 'isGroup': true,
    });
  }

  bool isGroupCallCheckerSafe(String? callId, String? roomId) {
    return isGroupCallChecker?.call(callId, roomId) ?? false;
  }

  void notifyRemoteCallEnded(Map<String, dynamic> data) {
    _recordEndedCall(data['callId'], data['roomId']);
    _callEndedStream.add(data);
  }

  Future<void> endCall({required String callId, String? recipientId, String? callerId, String? roomId, List<String>? targetIds}) async {
    debugPrint('⚡ [SOCKET EMIT] end_call & call:ended: callId=$callId, roomId=$roomId');
    _recordEndedCall(callId, roomId);
    final payload = {
      'callId': callId,
      'recipientId': recipientId,
      'callerId': callerId,
      'roomId': roomId,
      'targetIds': targetIds,
    };
    if (!_isConnected || _socket == null) {
      await ensureConnected(timeout: const Duration(milliseconds: 900));
    }
    _socket?.emit('end_call', payload);
    _socket?.emit('call:ended', payload);
  }

  void initiateAgoraCall({
    required String channelName,
    required String callType, // 'voice' or 'video'
    String? recipientId,
    List<String>? recipientIds,
    bool isGroup = false,
    String? callId,
  }) {
    final payload = <String, dynamic>{
      'channelName': channelName,
      'callType': callType,
      'isGroup': isGroup,
      'callId': callId ?? 'call_${DateTime.now().millisecondsSinceEpoch}',
    };
    if (recipientId != null) payload['recipientId'] = recipientId;
    if (recipientIds != null) payload['recipientIds'] = recipientIds;

    debugPrint('⚡ [SOCKET EMIT] call:initiate: $payload');
    _socket?.emit('call:initiate', payload);
  }

  void cancelAgoraCall({
    required String callId,
    String? recipientId,
    List<String>? recipientIds,
  }) {
    debugPrint('⚡ [SOCKET EMIT] call:cancel: callId=$callId');
    _socket?.emit('call:cancel', {
      'callId': callId,
      'recipientId': recipientId,
      'recipientIds': recipientIds,
    });
  }

  void busyAgoraCall({required String callId, required String callerId}) {
    debugPrint('⚡ [SOCKET EMIT] call:busy: callId=$callId, callerId=$callerId');
    _socket?.emit('call:busy', {
      'callId': callId,
      'callerId': callerId,
    });
  }

  void notifyParticipantJoined({
    required String channelName,
    int uid = 0,
    String? userName,
    String? userId,
    String? callId,
    String? roomId,
    bool isGroup = true,
    List<String>? participants,
  }) {
    final payload = <String, dynamic>{
      'channelName': channelName,
      'roomId': roomId ?? channelName,
      if (callId != null && callId.isNotEmpty) 'callId': callId,
      'uid': uid,
      if (userId != null && userId.isNotEmpty) 'userId': userId,
      if (userName != null && userName.isNotEmpty) 'userName': userName,
      'isGroup': isGroup,
      'participants': participants ?? [],
    };
    debugPrint('⚡ [SOCKET EMIT] call:participant-joined: $payload');
    _socket?.emit('call:participant-joined', payload);
  }

  void notifyParticipantLeft({
    required String channelName,
    int uid = 0,
    String? userName,
    String? userId,
    String? callId,
    String? roomId,
    bool isGroup = true,
    List<String>? participants,
  }) {
    final payload = <String, dynamic>{
      'channelName': channelName,
      'roomId': roomId ?? channelName,
      if (callId != null && callId.isNotEmpty) 'callId': callId,
      'uid': uid,
      if (userId != null && userId.isNotEmpty) 'userId': userId,
      if (userName != null && userName.isNotEmpty) 'userName': userName,
      'isGroup': isGroup,
      'participants': participants ?? [],
    };
    debugPrint('⚡ [SOCKET EMIT] call:participant-left: $payload');
    _socket?.emit('call:participant-left', payload);
  }

  void notifyBackground() {
    debugPrint('⚡ [SOCKET EMIT] user_inactive');
    _socket?.emit('user_inactive', {});
  }

  void notifyForeground() {
    debugPrint('⚡ [SOCKET EMIT] user_active');
    if (_socket != null && _isConnected) {
      _socket?.emit('user_active', {});
    } else {
      connect();
    }
  }

  void disconnect() {
    _reconnectDebounce?.cancel();
    _isConnected = false;
    _isConnecting = false;
    if (_socket != null) {
      try {
        _socket?.disconnect();
        _socket?.dispose();
      } catch (_) {}
      _socket = null;
    }
  }
}
