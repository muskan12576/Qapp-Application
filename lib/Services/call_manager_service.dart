import 'dart:async';
import 'package:flutter/material.dart';
import 'package:qapp/Services/call_feedback_service.dart';
import 'package:qapp/Services/chat_socket_service.dart';
import 'package:qapp/Services/firebase_notification_service.dart';
import 'package:qapp/Services/zego_calling_service.dart';
import 'package:qapp/Utills/token_storage.dart';
import 'package:qapp/Views/CallModule/group_call_screen.dart';
import 'package:qapp/Views/CallModule/model/call_vm.dart';
import 'package:qapp/Views/CallModule/video_call_screen.dart';
import 'package:qapp/Views/CallModule/voice_call_screen.dart';
import 'package:qapp/Views/CallModule/widgets/incoming_call_dialog.dart';
import 'package:qapp/data/demo_data.dart';
import 'package:qapp/main.dart';
import 'package:qapp/theme/q_route.dart';

class LiveGroupCallInfo {
  LiveGroupCallInfo({
    required this.callId,
    required this.roomId,
    required this.groupName,
    this.chatId,
    required this.isVideo,
    this.token,
    this.callerId,
    this.callerName,
    List<String> invitedIds = const [],
    Map<String, String>? joinedParticipants,
    Set<String>? declinedUserIds,
    DateTime? startedAt,
    this.isEnded = false,
  })  : invitedIds = List<String>.from(invitedIds),
        joinedParticipants = Map<String, String>.from(joinedParticipants ?? {}),
        declinedUserIds = Set<String>.from(declinedUserIds ?? {}),
        startedAt = startedAt ?? DateTime.now();

  String callId;
  String roomId;
  String groupName;
  String? chatId;
  bool isVideo;
  String? token;
  String? callerId;
  String? callerName;
  final List<String> invitedIds;
  final Map<String, String> joinedParticipants;
  final Set<String> declinedUserIds;
  final DateTime startedAt;
  bool isEnded;

  String get primaryKey => roomId.isNotEmpty ? roomId : callId;

  List<String> get joinedNames =>
      joinedParticipants.values.where((n) => n.trim().isNotEmpty).toList();
}

class CallManagerService extends ChangeNotifier {
  CallManagerService._();
  static final CallManagerService instance = CallManagerService._();

  StreamSubscription? _incomingCallSub;
  StreamSubscription? _callEndedSub;
  StreamSubscription? _callDeclinedSub;
  StreamSubscription? _callAcceptedSub;
  StreamSubscription? _participantJoinedSub;
  StreamSubscription? _participantLeftSub;
  StreamSubscription? _peerLeftRoomSub;
  bool _isDialogShowing = false;
  String? _dialogCallId;
  String? _dialogRoomId;
  Map<String, dynamic>? _dialogCallData;

  final Map<String, LiveGroupCallInfo> _liveGroupCalls = {};
  final Map<String, String> _knownUserNames = {};

  // Active ongoing / minimized call session state
  bool _hasActiveCall = false;
  bool _isMinimized = false;
  String? _activeCallId;
  String? _activeRoomId;
  String _activeTitle = 'Call';
  bool _activeIsVideo = false;
  bool _activeIsGroup = false;
  String? _activePeerId;
  String? _activeChatId;
  String? _activePhoto;
  String? _activeToken;
  bool _activeIsIncoming = false;
  List<String> _activeParticipantIds = const [];
  int _elapsedSeconds = 0;
  bool _isConnected = false;
  bool _isMuted = false;
  bool _isSpeaker = true;
  bool _isCameraOff = false;
  Timer? _sessionTicker;

  bool get hasActiveCall => _hasActiveCall;
  bool get isMinimized => _isMinimized;
  String get activeTitle => _activeTitle;
  bool get activeIsVideo => _activeIsVideo;
  bool get activeIsGroup => _activeIsGroup;
  String? get activeCallId => _activeCallId;
  String? get activeRoomId => _activeRoomId;
  bool get isConnected => _isConnected;
  bool get isMuted => _isMuted;
  int get elapsedSeconds => _elapsedSeconds;

  List<LiveGroupCallInfo> get activeLiveGroupCalls =>
      _liveGroupCalls.values.where((c) => !c.isEnded).toList()
        ..sort((a, b) => b.startedAt.compareTo(a.startedAt));

  bool isActiveInCall(String? callId, String? roomId) {
    if (!_hasActiveCall) return false;
    if (callId != null && callId.isNotEmpty && (_activeCallId == callId || _activeRoomId == callId)) {
      return true;
    }
    if (roomId != null && roomId.isNotEmpty && (_activeRoomId == roomId || _activeCallId == roomId)) {
      return true;
    }
    return false;
  }

  LiveGroupCallInfo? findLiveGroupCall(String? callId, String? roomId) {
    for (final info in _liveGroupCalls.values) {
      if (callId != null &&
          callId.isNotEmpty &&
          (info.callId == callId || info.roomId == callId)) {
        return info;
      }
      if (roomId != null &&
          roomId.isNotEmpty &&
          (info.roomId == roomId || info.callId == roomId)) {
        return info;
      }
    }
    return null;
  }

  bool isKnownGroupCall(String? callId, String? roomId) {
    if (findLiveGroupCall(callId, roomId) != null) return true;
    if (roomId != null && (roomId.startsWith('group') || roomId.startsWith('qapp_grp_'))) {
      return true;
    }
    return false;
  }

  void rememberUserName(String? userId, String? name) {
    final uid = userId?.trim() ?? '';
    final n = name?.trim() ?? '';
    if (uid.isNotEmpty && n.isNotEmpty) {
      _knownUserNames[uid] = n;
    }
  }

  String resolveParticipantName(String userId, {String? fallbackName}) {
    final uid = userId.trim();
    if (uid.isEmpty) {
      return (fallbackName != null && fallbackName.trim().isNotEmpty)
          ? fallbackName.trim()
          : 'Member';
    }
    final myId = TokenStorage.instance.userId;
    if (myId.isNotEmpty && uid == myId) {
      return TokenStorage.instance.name.isNotEmpty
          ? TokenStorage.instance.name
          : 'You';
    }
    final known = _knownUserNames[uid];
    if (known != null && known.isNotEmpty) return known;

    for (final t in ChatBook.instance.threads) {
      if (!t.isGroup && t.peerId == uid) {
        final name = t.header.isNotEmpty ? t.header : t.name;
        if (name.trim().isNotEmpty) {
          _knownUserNames[uid] = name.trim();
          return name.trim();
        }
      }
    }
    for (final p in ChatBook.instance.peers) {
      final pId = (p['id'] ?? p['userId'])?.toString();
      if (pId == uid) {
        final name = (p['name'] ?? p['displayName'] ?? p['phone'])?.toString() ?? '';
        if (name.trim().isNotEmpty) {
          _knownUserNames[uid] = name.trim();
          return name.trim();
        }
      }
    }
    if (fallbackName != null && fallbackName.trim().isNotEmpty) {
      return fallbackName.trim();
    }
    return 'Member';
  }

  String? resolveParticipantPhoto(String userId) {
    final uid = userId.trim();
    if (uid.isEmpty) return null;
    for (final t in ChatBook.instance.threads) {
      if (!t.isGroup && t.peerId == uid && (t.photo?.isNotEmpty == true)) {
        return t.photo;
      }
    }
    for (final p in ChatBook.instance.peers) {
      final pId = (p['id'] ?? p['userId'])?.toString();
      if (pId == uid) {
        final photo = (p['photoUrl'] ?? p['photo'])?.toString();
        if (photo != null && photo.isNotEmpty) return photo;
      }
    }
    return null;
  }

  LiveGroupCallInfo registerGroupCall({
    required String callId,
    required String roomId,
    required String groupName,
    String? chatId,
    bool isVideo = true,
    String? token,
    String? callerId,
    String? callerName,
    List<String> invitedIds = const [],
    Map<String, String>? initialJoined,
  }) {
    final cId = callId.isNotEmpty ? callId : roomId;
    final rId = roomId.isNotEmpty ? roomId : callId;
    ChatSocketService.instance.clearEndedCall(cId, rId);

    var existing = findLiveGroupCall(cId, rId);
    if (existing == null) {
      existing = LiveGroupCallInfo(
        callId: cId,
        roomId: rId,
        groupName: groupName.isNotEmpty ? groupName : 'Group Call',
        chatId: chatId,
        isVideo: isVideo,
        token: token,
        callerId: callerId,
        callerName: callerName,
        invitedIds: invitedIds,
      );
      _liveGroupCalls[existing.primaryKey] = existing;
    } else {
      if (cId.isNotEmpty) existing.callId = cId;
      if (rId.isNotEmpty) existing.roomId = rId;
      if (groupName.isNotEmpty) existing.groupName = groupName;
      if (chatId != null && chatId.isNotEmpty) existing.chatId = chatId;
      if (token != null && token.isNotEmpty) existing.token = token;
      existing.isVideo = isVideo;
      existing.isEnded = false;
      for (final id in invitedIds) {
        if (!existing.invitedIds.contains(id)) existing.invitedIds.add(id);
      }
    }

    if (callerId != null && callerId.isNotEmpty) {
      final safeCallerName =
          (callerName != null && callerName.trim().isNotEmpty && callerName.trim() != groupName.trim())
              ? callerName.trim()
              : null;
      if (safeCallerName != null) {
        rememberUserName(callerId, safeCallerName);
      }
      existing.joinedParticipants[callerId] =
          resolveParticipantName(callerId, fallbackName: safeCallerName);
    }
    if (initialJoined != null) {
      initialJoined.forEach((uid, uname) {
        if (uid.isNotEmpty) {
          rememberUserName(uid, uname);
          existing!.joinedParticipants[uid] =
              resolveParticipantName(uid, fallbackName: uname);
        }
      });
    }
    Future.microtask(notifyListeners);
    return existing;
  }

  void updateGroupCallParticipants({
    String? callId,
    String? roomId,
    required Map<String, String> joinedParticipants,
  }) {
    final info = findLiveGroupCall(callId, roomId);
    if (info == null) return;
    info.joinedParticipants.clear();
    joinedParticipants.forEach((uid, uname) {
      if (uid.isNotEmpty) {
        rememberUserName(uid, uname);
        info.joinedParticipants[uid] =
            resolveParticipantName(uid, fallbackName: uname);
      }
    });
    if (info.joinedParticipants.isNotEmpty) {
      info.isEnded = false;
    }
    Future.microtask(notifyListeners);
  }

  void markLocalLeftGroupCall(
    String? callId,
    String? roomId, {
    bool endedForAll = false,
  }) {
    final info = findLiveGroupCall(callId, roomId);
    if (info == null) return;
    final myId = TokenStorage.instance.userId;
    if (myId.isNotEmpty) {
      info.joinedParticipants.remove(myId);
    }
    if (endedForAll || info.joinedParticipants.isEmpty) {
      info.isEnded = true;
    }
    Future.microtask(notifyListeners);
  }

  void markGroupCallEnded(String? callId, String? roomId) {
    final info = findLiveGroupCall(callId, roomId);
    if (info != null) {
      info.isEnded = true;
      info.joinedParticipants.clear();
      Future.microtask(notifyListeners);
    }
  }

  String get formattedDuration {
    final m = (_elapsedSeconds ~/ 60).toString().padLeft(2, '0');
    final s = (_elapsedSeconds % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  /// Initialize global listener for incoming voice and video calls
  void initialize() {
    ChatSocketService.instance.isGroupCallChecker = isKnownGroupCall;

    _incomingCallSub?.cancel();
    _incomingCallSub = ChatSocketService.instance.onIncomingCall.listen((
      callData,
    ) {
      debugPrint(
        '📞 [CallManagerService] Incoming call event received: $callData',
      );
      handleIncomingCall(callData);
    });

    _callEndedSub?.cancel();
    _callEndedSub =
        ChatSocketService.instance.onCallEnded.listen(_handleRemoteTerminate);
    _callDeclinedSub?.cancel();
    _callDeclinedSub =
        ChatSocketService.instance.onCallDeclined.listen(_handleRemoteDecline);

    _callAcceptedSub?.cancel();
    _callAcceptedSub =
        ChatSocketService.instance.onCallAccepted.listen(_handleRemoteAccepted);

    _participantJoinedSub?.cancel();
    _participantJoinedSub = ChatSocketService.instance.onParticipantJoined
        .listen(_handleRemoteParticipantJoined);

    _participantLeftSub?.cancel();
    _participantLeftSub = ChatSocketService.instance.onParticipantLeft
        .listen(_handleRemoteParticipantLeft);

    _peerLeftRoomSub?.cancel();
    _peerLeftRoomSub = ZegoCallingService.instance.onPeerLeftRoom.listen((roomId) {
      if (_hasActiveCall && _isMinimized && _activeRoomId == roomId && _isConnected && !_activeIsGroup) {
        _handleRemoteTerminate({'callId': _activeCallId, 'roomId': roomId});
      }
    });

    debugPrint(
      '📞 [CallManagerService] Initialized and listening for incoming calls',
    );
  }

  void _handleRemoteAccepted(Map<String, dynamic> data) {
    final cId = data['callId']?.toString();
    final rId = (data['roomId'] ?? data['channelName'])?.toString();
    final info = findLiveGroupCall(cId, rId);
    if (info == null) return;
    final uid = (data['userId'] ??
            data['acceptedBy'] ??
            data['participantId'] ??
            data['senderId'])
        ?.toString();
    final uname = (data['userName'] ??
            data['acceptedByName'] ??
            data['participantName'] ??
            data['senderName'])
        ?.toString();
    if (uid != null && uid.isNotEmpty) {
      rememberUserName(uid, uname);
      info.declinedUserIds.remove(uid);
      info.joinedParticipants[uid] =
          resolveParticipantName(uid, fallbackName: uname);
      info.isEnded = false;
      notifyListeners();
    }
  }

  void _handleRemoteParticipantJoined(Map<String, dynamic> data) {
    final cId = data['callId']?.toString();
    final rId = (data['roomId'] ?? data['channelName'])?.toString();
    var info = findLiveGroupCall(cId, rId);
    if (info == null &&
        (data['isGroup'] == true ||
            data['isGroup']?.toString() == 'true' ||
            (rId != null && (rId.startsWith('group') || rId.startsWith('qapp_grp_'))))) {
      info = registerGroupCall(
        callId: cId ?? rId ?? '',
        roomId: rId ?? cId ?? '',
        groupName: data['groupName']?.toString() ?? 'Group Call',
        isVideo: data['callType']?.toString() == 'video' || data['kind'] == 'video',
      );
    }
    if (info == null) return;

    final uid = (data['userId'] ?? data['senderId'] ?? data['participantId'])?.toString();
    final uname = (data['userName'] ?? data['senderName'] ?? data['participantName'])?.toString();
    if (uid != null && uid.isNotEmpty) {
      rememberUserName(uid, uname);
      info.declinedUserIds.remove(uid);
      info.joinedParticipants[uid] =
          resolveParticipantName(uid, fallbackName: uname);
    }
    final rawList = data['participants'];
    if (rawList is List) {
      for (final item in rawList) {
        if (item is Map) {
          final pId = (item['userId'] ?? item['id'])?.toString() ?? '';
          final pName = (item['userName'] ?? item['name'])?.toString();
          if (pId.isNotEmpty) {
            rememberUserName(pId, pName);
            info.joinedParticipants[pId] =
                resolveParticipantName(pId, fallbackName: pName);
          }
        } else if (item != null) {
          final pId = item.toString();
          if (pId.isNotEmpty) {
            info.joinedParticipants.putIfAbsent(
              pId,
              () => resolveParticipantName(pId),
            );
          }
        }
      }
    }
    info.isEnded = false;
    notifyListeners();
  }

  void _handleRemoteParticipantLeft(Map<String, dynamic> data) {
    final cId = data['callId']?.toString();
    final rId = (data['roomId'] ?? data['channelName'])?.toString();
    final info = findLiveGroupCall(cId, rId);
    if (info == null) return;
    final uid = (data['userId'] ??
            data['leftBy'] ??
            data['senderId'] ??
            data['participantId'])
        ?.toString();
    if (uid != null && uid.isNotEmpty) {
      info.joinedParticipants.remove(uid);
      if (info.joinedParticipants.isEmpty && !isActiveInCall(info.callId, info.roomId)) {
        info.isEnded = true;
      }
      notifyListeners();
    }
  }

  void _handleRemoteDecline(Map<String, dynamic> data) {
    final evCallId = data['callId']?.toString();
    final evRoomId = (data['roomId'] ?? data['channelName'])?.toString();
    final isGrp = data['isGroup'] == true ||
        data['isGroup']?.toString() == 'true' ||
        isKnownGroupCall(evCallId, evRoomId);

    if (isGrp) {
      final info = findLiveGroupCall(evCallId, evRoomId);
      final uid = (data['rejectedBy'] ??
              data['userId'] ??
              data['declinedBy'] ??
              data['senderId'])
          ?.toString();
      if (info != null && uid != null && uid.isNotEmpty) {
        info.declinedUserIds.add(uid);
        info.joinedParticipants.remove(uid);
        notifyListeners();
      }
      return;
    }
    _handleRemoteTerminate(data);
  }

  void startActiveCall({
    String? callId,
    String? roomId,
    required String title,
    required bool isVideo,
    required bool isGroup,
    String? peerId,
    String? chatId,
    String? photo,
    String? token,
    bool isIncoming = false,
    List<String> participantIds = const [],
    bool isConnected = false,
    int elapsedSeconds = 0,
  }) {
    _hasActiveCall = true;
    _isMinimized = false;
    _activeCallId = callId;
    _activeRoomId = roomId;
    _activeTitle = title;
    _activeIsVideo = isVideo;
    _activeIsGroup = isGroup;
    _activePeerId = peerId;
    _activeChatId = chatId;
    _activePhoto = photo;
    _activeToken = token;
    _activeIsIncoming = isIncoming;
    _activeParticipantIds = List<String>.from(participantIds);
    _isConnected = isConnected;
    _elapsedSeconds = elapsedSeconds;
    _isMuted = ZegoCallingService.instance.isMuted;
    _isSpeaker = ZegoCallingService.instance.isSpeaker;
    _isCameraOff = ZegoCallingService.instance.isCameraOff;
    _ensureTicker();
    Future.microtask(notifyListeners);
  }

  void updateActiveCallMeta({
    String? callId,
    String? roomId,
    String? token,
    bool? isConnected,
    bool? isMuted,
    bool? isSpeaker,
    bool? isCameraOff,
    int? elapsedSeconds,
  }) {
    if (!_hasActiveCall) return;
    if (callId != null) _activeCallId = callId;
    if (roomId != null) _activeRoomId = roomId;
    if (token != null) _activeToken = token;
    if (isConnected != null) _isConnected = isConnected;
    if (isMuted != null) _isMuted = isMuted;
    if (isSpeaker != null) _isSpeaker = isSpeaker;
    if (isCameraOff != null) _isCameraOff = isCameraOff;
    if (elapsedSeconds != null) _elapsedSeconds = elapsedSeconds;
    _ensureTicker();
    notifyListeners();
  }

  void _ensureTicker() {
    if (!_hasActiveCall || !_isConnected) return;
    _sessionTicker?.cancel();
    _sessionTicker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (_hasActiveCall && _isConnected) {
        _elapsedSeconds++;
        notifyListeners();
      }
    });
  }

  void minimizeCall({
    String? callId,
    String? roomId,
    bool? isConnected,
    int? elapsedSeconds,
    bool? isMuted,
    bool? isSpeaker,
    bool? isCameraOff,
  }) {
    if (callId != null) _activeCallId = callId;
    if (roomId != null) _activeRoomId = roomId;
    if (isConnected != null) _isConnected = isConnected;
    if (elapsedSeconds != null && elapsedSeconds > _elapsedSeconds) {
      _elapsedSeconds = elapsedSeconds;
    }
    if (isMuted != null) _isMuted = isMuted;
    if (isSpeaker != null) _isSpeaker = isSpeaker;
    if (isCameraOff != null) _isCameraOff = isCameraOff;
    _hasActiveCall = true;
    _isMinimized = true;
    _ensureTicker();
    notifyListeners();
  }

  Future<void> toggleBannerMute() async {
    final next = !_isMuted;
    await ZegoCallingService.instance.setMicrophoneMute(next);
    _isMuted = next;
    notifyListeners();
  }

  void restoreCallScreen() {
    if (!_hasActiveCall) return;
    final nav = GlobalVariable.navState.currentState;
    if (nav == null) return;
    _isMinimized = false;
    notifyListeners();

    Widget page;
    if (_activeIsGroup) {
      page = GroupCallScreen(
        groupName: _activeTitle,
        roomId: _activeRoomId ?? _activeCallId ?? '',
        callId: _activeCallId,
        chatId: _activeChatId,
        participantIds: _activeParticipantIds,
        isVideo: _activeIsVideo,
        token: _activeToken,
        isIncoming: _activeIsIncoming,
        resumeActive: true,
        initialSeconds: _elapsedSeconds,
        initialConnected: _isConnected,
        initialMuted: _isMuted,
        initialCameraOff: _isCameraOff,
        initialSpeaker: _isSpeaker,
      );
    } else if (_activeIsVideo) {
      page = VideoCallScreen(
        name: _activeTitle,
        photo: _activePhoto,
        recipientId: _activePeerId,
        chatId: _activeChatId,
        callId: _activeCallId,
        roomId: _activeRoomId,
        token: _activeToken,
        isIncoming: _activeIsIncoming,
        resumeActive: true,
        initialSeconds: _elapsedSeconds,
        initialConnected: _isConnected,
        initialMuted: _isMuted,
        initialCameraOff: _isCameraOff,
        initialSpeaker: _isSpeaker,
      );
    } else {
      page = VoiceCallScreen(
        name: _activeTitle,
        photo: _activePhoto,
        recipientId: _activePeerId,
        chatId: _activeChatId,
        callId: _activeCallId,
        roomId: _activeRoomId,
        token: _activeToken,
        isIncoming: _activeIsIncoming,
        resumeActive: true,
        initialSeconds: _elapsedSeconds,
        initialConnected: _isConnected,
        initialMuted: _isMuted,
        initialSpeaker: _isSpeaker,
      );
    }
    nav.push(qRoute(page));
  }

  Future<void> endActiveCallFromBanner() async {
    final cId = _activeCallId ?? _activeRoomId;
    final roomId = _activeRoomId;
    final isVid = _activeIsVideo;
    final peerId = _activePeerId;
    final pIds = _activeParticipantIds;
    final dur = _elapsedSeconds;
    final wasConnected = _isConnected;
    final title = _activeTitle;
    final photo = _activePhoto;
    final isGroup = _activeIsGroup;
    final metrics = wasConnected
        ? ZegoCallingService.instance.getCollectedQualityMetrics()
        : null;

    final myId = TokenStorage.instance.userId;
    final isIncoming = _activeIsIncoming;
    final hasOtherActiveInGroup = isGroup &&
        (ZegoCallingService.instance.remoteStreams.isNotEmpty ||
            ZegoCallingService.instance.roomUsers.keys.any((id) => id != myId) ||
            (isIncoming && !wasConnected));

    clearActiveCall();
    ZegoCallingService.instance.leaveRoomAndDestroy(roomId);
    if (cId != null && cId.isNotEmpty) {
      if (isGroup && hasOtherActiveInGroup) {
        // Only THIS user leaves the group call; everyone else stays connected!
        markLocalLeftGroupCall(cId, roomId, endedForAll: false);
        ChatSocketService.instance.notifyParticipantLeft(
          channelName: roomId ?? cId,
          callId: cId,
          roomId: roomId,
          userId: myId,
          userName: TokenStorage.instance.name,
          isGroup: true,
        );
      } else {
        if (isGroup) {
          markLocalLeftGroupCall(cId, roomId, endedForAll: true);
        }
        if (isVid && !isGroup) {
          CallViewModel.instance.endVideoCall(
            callId: cId,
            durationSec: dur,
            recipientId: peerId,
            roomId: roomId,
            endedReason: 'user_ended',
          );
        } else {
          CallViewModel.instance.endVoiceCall(
            callId: cId,
            durationSec: dur,
            recipientId: peerId,
            roomId: roomId,
            targetIds: pIds.isNotEmpty ? pIds : null,
            endedReason: 'user_ended',
          );
        }
        ChatSocketService.instance.endCall(
          callId: cId,
          recipientId: peerId,
          roomId: roomId,
          targetIds: pIds.isNotEmpty ? pIds : null,
        );
      }
    }
    if (wasConnected) {
      CallFeedbackService.instance.onCallClosed(
        callId: cId,
        roomId: roomId,
        callType: isVid ? 'video' : 'voice',
        contactName: title,
        contactPhoto: photo,
        durationSec: dur,
        wasConnected: true,
        isGroup: isGroup,
        endedReason: 'user_ended',
        technicalMetadata: metrics,
      );
    }
  }

  void clearActiveCall() {
    _sessionTicker?.cancel();
    _sessionTicker = null;
    _hasActiveCall = false;
    _isMinimized = false;
    _activeCallId = null;
    _activeRoomId = null;
    _isConnected = false;
    _elapsedSeconds = 0;
    notifyListeners();
  }

  void _handleRemoteTerminate(Map<String, dynamic> data) {
    FirebaseNotificationService.stopCallRingingAlert();
    final evCallId = data['callId']?.toString();
    final evRoomId = (data['roomId'] ?? data['channelName'])?.toString();

    final isGrpEvent = data['isGroup'] == true ||
        data['isGroup']?.toString() == 'true' ||
        isKnownGroupCall(evCallId, evRoomId);

    if (isGrpEvent) {
      final myId = TokenStorage.instance.userId;
      final hasOthersInZego = _hasActiveCall &&
          _activeIsGroup &&
          ((evCallId != null && (_activeCallId == evCallId || _activeRoomId == evCallId)) ||
              (evRoomId != null && (_activeRoomId == evRoomId || _activeCallId == evRoomId))) &&
          (ZegoCallingService.instance.remoteStreams.isNotEmpty ||
              ZegoCallingService.instance.roomUsers.keys.any((id) => id != myId));
      if (!hasOthersInZego) {
        markGroupCallEnded(evCallId, evRoomId);
      }
    }

    if (_hasActiveCall && _isMinimized) {
      final matchesActive = (evCallId != null &&
              (_activeCallId == evCallId || _activeRoomId == evCallId)) ||
          (evRoomId != null &&
              (_activeRoomId == evRoomId || _activeCallId == evRoomId));
      if (matchesActive) {
        final myId = TokenStorage.instance.userId;
        final hasOthersInGroup = _activeIsGroup &&
            (ZegoCallingService.instance.remoteStreams.isNotEmpty ||
                ZegoCallingService.instance.roomUsers.keys.any((id) => id != myId));
        if (hasOthersInGroup) {
          // Do not drop minimized group call while other participants are still in the room
          return;
        }
        final cId = _activeCallId ?? _activeRoomId;
        final rId = _activeRoomId;
        final wasConnected = _isConnected;
        final isVid = _activeIsVideo;
        final title = _activeTitle;
        final photo = _activePhoto;
        final isGroup = _activeIsGroup;
        final dur = _elapsedSeconds;
        final metrics = wasConnected
            ? ZegoCallingService.instance.getCollectedQualityMetrics()
            : null;
        clearActiveCall();
        ZegoCallingService.instance.leaveRoomAndDestroy(rId);
        if (wasConnected) {
          CallFeedbackService.instance.onCallClosed(
            callId: cId,
            roomId: rId,
            callType: isVid ? 'video' : 'voice',
            contactName: title,
            contactPhoto: photo,
            durationSec: dur,
            wasConnected: true,
            isGroup: isGroup,
            endedReason: 'remote_ended',
            technicalMetadata: metrics,
          );
        }
      }
    }

    if (!_isDialogShowing) return;
    final matchesDialog = (evCallId != null &&
            (_dialogCallId == evCallId || _dialogRoomId == evCallId)) ||
        (evRoomId != null &&
            (_dialogRoomId == evRoomId || _dialogCallId == evRoomId));
    if (!matchesDialog) return;
    final context = GlobalVariable.navState.currentContext;
    if (context != null) {
      _isDialogShowing = false;
      _dialogCallId = null;
      _dialogRoomId = null;
      _dialogCallData = null;
      Navigator.of(context, rootNavigator: true).maybePop();
    }
  }

  bool get isDialogShowing => _isDialogShowing;

  /// Handle incoming call payload from socket or push notification
  void handleIncomingCall(
    Map<String, dynamic> callData, {
    bool instant = false,
  }) {
    final callId = (callData['callId'] ?? callData['call_id'])?.toString();
    final roomId = (callData['roomId'] ??
            callData['room_id'] ??
            callData['channelName'] ??
            callData['channel'])
        ?.toString();
    final isGroup = callData['isGroup'] == true ||
        callData['isGroup']?.toString() == 'true';

    if (isGroup) {
      final callerId = callData['callerId']?.toString();
      final callerName = callData['callerName']?.toString();
      final grpName = callData['groupName']?.toString().isNotEmpty == true
          ? callData['groupName'].toString()
          : (callerName?.isNotEmpty == true ? callerName! : 'Group Call');
      final isVid = callData['kind'] == 'video' || callData['callType'] == 'video';
      final rawP = callData['participantIds'];
      final pIds = rawP is List
          ? rawP
              .map((e) => e is Map ? (e['userId'] ?? e['id'])?.toString() ?? '' : e.toString())
              .where((e) => e.isNotEmpty)
              .toList()
          : (rawP is String && rawP.trim().isNotEmpty
              ? rawP
                  .replaceAll('[', '')
                  .replaceAll(']', '')
                  .replaceAll('"', '')
                  .split(',')
                  .map((e) => e.trim())
                  .where((e) => e.isNotEmpty)
                  .toList()
              : const <String>[]);
      registerGroupCall(
        callId: callId ?? roomId ?? '',
        roomId: roomId ?? callId ?? '',
        groupName: grpName,
        chatId: callData['chatId']?.toString(),
        isVideo: isVid,
        token: callData['token']?.toString(),
        callerId: callerId,
        callerName: callerName,
        invitedIds: pIds,
      );
    }

    if (isActiveInCall(callId, roomId)) {
      debugPrint(
        '📞 [CallManagerService] Ignoring incoming call while already active in callId=$callId roomId=$roomId',
      );
      return;
    }

    if (ChatSocketService.instance.isCallEnded(callId, roomId)) {
      debugPrint(
        '📞 [CallManagerService] Ignoring already-ended callId=$callId roomId=$roomId',
      );
      return;
    }
    if (_isDialogShowing && _dialogCallId == callId) {
      // If richer socket payload arrived after FCM push, merge roomId/token into live dialog map!
      if (_dialogCallData != null) {
        if (roomId != null && roomId.isNotEmpty) {
          _dialogCallData!['roomId'] = roomId;
          _dialogCallData!['channelName'] = roomId;
          _dialogRoomId = roomId;
        }
        final tok = callData['token']?.toString();
        if (tok != null && tok.isNotEmpty) {
          _dialogCallData!['token'] = tok;
        }
        if (callData['isGroup'] != null) {
          _dialogCallData!['isGroup'] = callData['isGroup'];
        }
        if (callData['participantIds'] != null) {
          _dialogCallData!['participantIds'] = callData['participantIds'];
        }
      }
      if (callData['autoAccept'] == true || callData['autoAccept']?.toString() == 'true') {
        IncomingCallDialog.triggerActiveAccept(callId);
      }
      debugPrint(
        '📞 [CallManagerService] Call dialog already visible for callId: $callId, merged fields',
      );
      return;
    }

    final context = GlobalVariable.navState.currentContext;
    if (context == null) {
      debugPrint(
        '⚠️ [CallManagerService] Cannot show incoming call dialog: navState.currentContext is null, retrying...',
      );
      Future.delayed(const Duration(milliseconds: 600), () {
        if (!_isDialogShowing &&
            !ChatSocketService.instance.isCallEnded(callId, roomId) &&
            GlobalVariable.navState.currentContext != null) {
          handleIncomingCall(callData);
        }
      });
      return;
    }

    final mutableData = Map<String, dynamic>.from(callData);
    _isDialogShowing = true;
    _dialogCallId = callId;
    _dialogRoomId = roomId;
    _dialogCallData = mutableData;

    IncomingCallDialog.show(context, mutableData, instant: instant)
        .then((_) {
          _isDialogShowing = false;
          _dialogCallId = null;
          _dialogRoomId = null;
          _dialogCallData = null;
        })
        .catchError((err) {
          debugPrint('⚠️ [CallManagerService] Error showing dialog: $err');
          _isDialogShowing = false;
          _dialogCallId = null;
          _dialogRoomId = null;
          _dialogCallData = null;
        });
  }

  @override
  void dispose() {
    _incomingCallSub?.cancel();
    _incomingCallSub = null;
    _callEndedSub?.cancel();
    _callEndedSub = null;
    _callDeclinedSub?.cancel();
    _callDeclinedSub = null;
    _callAcceptedSub?.cancel();
    _callAcceptedSub = null;
    _participantJoinedSub?.cancel();
    _participantJoinedSub = null;
    _participantLeftSub?.cancel();
    _participantLeftSub = null;
    _peerLeftRoomSub?.cancel();
    _peerLeftRoomSub = null;
    _sessionTicker?.cancel();
    _sessionTicker = null;
    _isDialogShowing = false;
    _dialogCallId = null;
    _dialogRoomId = null;
    _dialogCallData = null;
    super.dispose();
  }
}
