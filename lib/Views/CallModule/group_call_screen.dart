import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_ringtone_player/flutter_ringtone_player.dart';
import 'package:qapp/Services/call_feedback_service.dart';
import 'package:qapp/Services/call_manager_service.dart';
import 'package:qapp/Services/chat_socket_service.dart';
import 'package:qapp/Services/zego_calling_service.dart';
import 'package:qapp/Utills/token_storage.dart';
import 'package:qapp/Views/CallModule/model/call_vm.dart';
import 'package:qapp/widgets/q_avatar.dart';

class GroupCallScreen extends StatefulWidget {
  const GroupCallScreen({
    super.key,
    required this.groupName,
    required this.roomId,
    this.callId,
    this.chatId,
    this.callerId,
    this.callerName,
    this.participantIds = const [],
    this.isVideo = true,
    this.token,
    this.isIncoming = false,
    this.resumeActive = false,
    this.initialSeconds = 0,
    this.initialConnected = false,
    this.initialMuted = false,
    this.initialCameraOff = false,
    this.initialSpeaker = true,
  });

  final String groupName;
  final String roomId;
  final String? callId;
  final String? chatId;
  final String? callerId;
  final String? callerName;
  final List<String> participantIds;
  final bool isVideo;
  final String? token;
  final bool isIncoming;
  final bool resumeActive;
  final int initialSeconds;
  final bool initialConnected;
  final bool initialMuted;
  final bool initialCameraOff;
  final bool initialSpeaker;

  @override
  State<GroupCallScreen> createState() => _GroupCallScreenState();
}

class _GroupCallScreenState extends State<GroupCallScreen> {
  Timer? _ticker;
  Timer? _ringTimeoutTimer;
  Timer? _bannerTimer;
  Timer? _heartbeatTimer;
  int _seconds = 0;
  bool _muted = false;
  bool _cameraOff = false;
  bool _speaker = true;
  bool _leaving = false;
  bool _minimized = false;
  bool _hasRemoteJoined = false;
  bool _ringing = false;
  bool _switchingRoom = false;
  String _endedReason = 'ended';
  String _statusText = 'Calling...';
  String? _eventBannerText;
  String _myUserId = '';
  String _myUserName = 'You';
  late String _activeRoomId;

  Widget? _localVideoWidget;
  final GlobalKey _localVideoKey = GlobalKey();
  final Map<String, Widget> _remoteWidgets = {};
  final Map<String, GlobalKey> _remoteVideoKeys = {};
  final Set<String> _creatingStreams = {};
  final Set<String> _playingAudioStreams = {};

  final Set<String> _acceptedUserIds = {};
  final Set<String> _declinedUserIds = {};
  final Map<String, String> _remoteUsers = {}; // userId -> displayName
  final Set<String> _previouslySeenUsers = {};

  StreamSubscription? _streamsSub;
  StreamSubscription? _roomUsersSub;
  StreamSubscription? _endedSub;
  StreamSubscription? _declinedSub;
  StreamSubscription? _acceptedSub;
  StreamSubscription? _joinedSub;
  StreamSubscription? _leftSub;
  StreamSubscription? _deviceSub;

  @override
  void initState() {
    super.initState();
    _activeRoomId = widget.roomId;
    _seconds = widget.resumeActive ? widget.initialSeconds : 0;
    _muted = widget.resumeActive ? widget.initialMuted : false;
    _cameraOff = widget.resumeActive
        ? widget.initialCameraOff
        : !widget.isVideo;
    _speaker = widget.resumeActive ? widget.initialSpeaker : true;

    final existingStreams = ZegoCallingService.instance.remoteStreams;
    final existingUsers = ZegoCallingService.instance.roomUsers;
    _hasRemoteJoined =
        widget.initialConnected ||
        existingStreams.isNotEmpty ||
        existingUsers.isNotEmpty;

    _statusText = _hasRemoteJoined
        ? 'Connected'
        : (widget.isIncoming ? 'Connecting...' : 'Calling...');

    _myUserId = TokenStorage.instance.userId;
    _myUserName = TokenStorage.instance.name.isNotEmpty
        ? TokenStorage.instance.name
        : 'You';

    final personalCallerName = (widget.callerName != null &&
            widget.callerName!.trim().isNotEmpty &&
            widget.callerName!.trim() != widget.groupName.trim())
        ? widget.callerName!.trim()
        : null;

    CallManagerService.instance.registerGroupCall(
      callId: widget.callId ?? _activeRoomId,
      roomId: _activeRoomId,
      groupName: widget.groupName,
      chatId: widget.chatId,
      isVideo: widget.isVideo,
      token: widget.token,
      callerId: widget.isIncoming ? widget.callerId : _myUserId,
      callerName: widget.isIncoming ? personalCallerName : _myUserName,
      invitedIds: widget.participantIds,
      initialJoined: {
        if (_myUserId.isNotEmpty) _myUserId: _myUserName,
        if (widget.isIncoming &&
            widget.callerId != null &&
            widget.callerId!.isNotEmpty)
          widget.callerId!: personalCallerName ??
              CallManagerService.instance.resolveParticipantName(
                widget.callerId!,
              ),
      },
    );

    CallManagerService.instance.startActiveCall(
      callId: widget.callId,
      roomId: _activeRoomId,
      title: widget.groupName,
      isVideo: widget.isVideo,
      isGroup: true,
      chatId: widget.chatId,
      token: widget.token,
      isIncoming: widget.isIncoming,
      participantIds: widget.participantIds,
      isConnected: _hasRemoteJoined,
      elapsedSeconds: _seconds,
    );

    if (!widget.isIncoming && !widget.resumeActive && !_hasRemoteJoined) {
      _playRingingTone();
      _startRingTimeout();
    }

    _listenEvents();
    if (widget.resumeActive && ZegoCallingService.instance.isLoggedIn) {
      _reattachActiveGroupZego();
    } else {
      _initZegoGroupCall();
    }

    if (_hasRemoteJoined) {
      _startTimer();
    }
  }

  void _playRingingTone() {
    if (_ringing) return;
    _ringing = true;
    try {
      FlutterRingtonePlayer().play(
        fromAsset: 'assets/sounds/telephone_ringback.wav',
        ios: IosSounds.electronic,
        looping: true,
        volume: 1.0,
        asAlarm: true,
      );
    } catch (_) {}
  }

  void _stopRingingTone() {
    if (!_ringing) return;
    _ringing = false;
    try {
      FlutterRingtonePlayer().stop();
    } catch (_) {}
  }

  void _startRingTimeout() {
    _ringTimeoutTimer?.cancel();
    _ringTimeoutTimer = Timer(const Duration(seconds: 40), () {
      if (!mounted || _leaving || _hasRemoteJoined || _acceptedUserIds.isNotEmpty) {
        return;
      }
      _stopRingingTone();
      setState(() => _statusText = 'No Answer');
      HapticFeedback.mediumImpact();
      Future.delayed(const Duration(milliseconds: 900), () {
        if (mounted && !_leaving) _endCall();
      });
    });
  }

  void _showEventBanner(String message) {
    if (!mounted || _leaving) return;
    _bannerTimer?.cancel();
    setState(() => _eventBannerText = message);
    _bannerTimer = Timer(const Duration(seconds: 3), () {
      if (mounted) setState(() => _eventBannerText = null);
    });
  }

  bool _matchesThisCall(Map<String, dynamic> data) {
    final evRoom = (data['roomId'] ?? data['room_id'] ?? data['channelName'])?.toString();
    final evCall = data['callId']?.toString();
    if (evRoom == null && evCall == null) return false;
    if (evRoom != null &&
        (evRoom == _activeRoomId ||
            evRoom == widget.roomId ||
            (widget.callId != null && evRoom == widget.callId))) {
      return true;
    }
    if (evCall != null &&
        ((widget.callId != null && evCall == widget.callId) ||
            evCall == _activeRoomId ||
            evCall == widget.roomId)) {
      return true;
    }
    return false;
  }

  Future<void> _maybeSwitchZegoRoomFromEvent(Map<String, dynamic> data) async {
    if (_leaving || _switchingRoom) return;
    final evRoom = (data['roomId'] ?? data['room_id'] ?? data['channelName'])?.toString().trim();
    if (evRoom == null || evRoom.isEmpty || evRoom == _activeRoomId) return;
    // Only auto-switch if we currently have 0 other users/streams in our Zego room
    final hasZegoPeers = ZegoCallingService.instance.remoteStreams.isNotEmpty ||
        ZegoCallingService.instance.roomUsers.keys.any((id) => id != _myUserId);
    if (hasZegoPeers || !ZegoCallingService.instance.isInitialized) return;

    _switchingRoom = true;
    try {
      debugPrint('🔄 [GroupCall] Syncing Zego roomId $_activeRoomId -> $evRoom');
      _activeRoomId = evRoom;
      CallManagerService.instance.updateActiveCallMeta(roomId: _activeRoomId);
      final ok = await ZegoCallingService.instance.loginRoom(
        roomId: _activeRoomId,
        userId: _myUserId,
        userName: _myUserName,
        isVideo: widget.isVideo,
      );
      if (ok && mounted && !_leaving) {
        await ZegoCallingService.instance.setSpeakerphone(_speaker);
        ChatSocketService.instance.notifyParticipantJoined(
          channelName: _activeRoomId,
          callId: widget.callId ?? _activeRoomId,
          roomId: _activeRoomId,
          userId: _myUserId,
          userName: _myUserName,
          isGroup: true,
        );
      }
    } finally {
      _switchingRoom = false;
    }
  }

  String _resolveUserDisplay(String uid, {String? fallback}) {
    if (uid.isEmpty) return fallback ?? 'Member';
    final cached = _remoteUsers[uid];
    if (cached != null && cached.trim().isNotEmpty) return cached;
    final fromZego = ZegoCallingService.instance.roomUsers[uid];
    if (fromZego != null && fromZego.trim().isNotEmpty) {
      CallManagerService.instance.rememberUserName(uid, fromZego);
      return fromZego;
    }
    return CallManagerService.instance.resolveParticipantName(
      uid,
      fallbackName: fallback,
    );
  }

  void _syncCallManagerParticipants() {
    final map = <String, String>{};
    if (_myUserId.isNotEmpty) {
      map[_myUserId] = _myUserName;
    }
    _remoteUsers.forEach((uid, uname) {
      if (uid.isNotEmpty && uid != _myUserId) {
        map[uid] = uname;
      }
    });
    for (final streamId in ZegoCallingService.instance.remoteStreams) {
      final uid = ZegoCallingService.instance.streamUserId(streamId) ?? streamId;
      if (uid != _myUserId && !map.containsKey(uid)) {
        map[uid] = _resolveUserDisplay(
          uid,
          fallback: ZegoCallingService.instance.streamUserName(streamId),
        );
      }
    }
    CallManagerService.instance.updateGroupCallParticipants(
      callId: widget.callId ?? _activeRoomId,
      roomId: _activeRoomId,
      joinedParticipants: map,
    );
  }

  void _markConnectedIfNeeded() {
    _stopRingingTone();
    _ringTimeoutTimer?.cancel();
    if (!_hasRemoteJoined) {
      _hasRemoteJoined = true;
      _statusText = 'Connected';
      CallManagerService.instance.updateActiveCallMeta(
        callId: widget.callId ?? _activeRoomId,
        roomId: _activeRoomId,
        isConnected: true,
        elapsedSeconds: _seconds,
      );
      if (_ticker == null || !_ticker!.isActive) {
        _startTimer();
      }
    }
  }

  Future<void> _syncRemoteStreams(List<String> streams) async {
    if (!mounted || _leaving) return;

    _remoteWidgets.removeWhere((id, _) => !streams.contains(id));
    _remoteVideoKeys.removeWhere((id, _) => !streams.contains(id));
    _playingAudioStreams.removeWhere((id) => !streams.contains(id));

    for (final streamId in streams) {
      final uid = ZegoCallingService.instance.streamUserId(streamId);
      final uname = ZegoCallingService.instance.streamUserName(streamId);
      if (uid != null && uid.isNotEmpty && uid != _myUserId) {
        final resolved = _resolveUserDisplay(uid, fallback: uname);
        if (!_remoteUsers.containsKey(uid)) {
          _remoteUsers[uid] = resolved;
          if (!_previouslySeenUsers.contains(uid)) {
            _previouslySeenUsers.add(uid);
            _showEventBanner('$resolved joined the call');
          }
        }
        _acceptedUserIds.add(uid);
        _declinedUserIds.remove(uid);
      }

      if (widget.isVideo) {
        if (!_remoteWidgets.containsKey(streamId) &&
            !_creatingStreams.contains(streamId)) {
          _creatingStreams.add(streamId);
          try {
            final widgetView =
                await ZegoCallingService.instance.createRemoteVideoView(streamId);
            if (widgetView != null && mounted && !_leaving) {
              _remoteVideoKeys.putIfAbsent(streamId, () => GlobalKey());
              _remoteWidgets[streamId] = widgetView;
            }
          } finally {
            _creatingStreams.remove(streamId);
          }
        }
      } else {
        if (!_playingAudioStreams.contains(streamId)) {
          _playingAudioStreams.add(streamId);
          await ZegoCallingService.instance.startPlayingAudioStream(streamId);
        }
      }
    }

    if (streams.isNotEmpty) {
      await ZegoCallingService.instance.setSpeakerphone(_speaker);
      _markConnectedIfNeeded();
    }
    _syncCallManagerParticipants();
    if (mounted) setState(() {});
  }

  void _syncZegoRoomUsers(Map<String, String> users) {
    if (!mounted || _leaving) return;
    final next = <String, String>{};
    users.forEach((uid, uname) {
      if (uid.isNotEmpty && uid != _myUserId) {
        final resolved = _resolveUserDisplay(uid, fallback: uname);
        next[uid] = resolved;
        if (!_remoteUsers.containsKey(uid)) {
          _acceptedUserIds.add(uid);
          _declinedUserIds.remove(uid);
          if (!_previouslySeenUsers.contains(uid)) {
            _previouslySeenUsers.add(uid);
            HapticFeedback.lightImpact();
            _showEventBanner('$resolved joined the call');
          }
        }
      }
    });

    // Detect users who left Zego room
    for (final prevEntry in _remoteUsers.entries) {
      if (!next.containsKey(prevEntry.key)) {
        _showEventBanner('${prevEntry.value} left the call');
      }
    }

    _remoteUsers
      ..clear()
      ..addAll(next);

    if (_remoteUsers.isNotEmpty) {
      _markConnectedIfNeeded();
    }
    _syncCallManagerParticipants();
    if (mounted) setState(() {});
  }

  Future<void> _reattachActiveGroupZego() async {
    if (widget.isVideo) {
      final localView = await ZegoCallingService.instance.createLocalPreviewView();
      if (mounted && !_leaving) {
        setState(() => _localVideoWidget = localView);
        await WidgetsBinding.instance.endOfFrame;
      }
    }
    await ZegoCallingService.instance.setSpeakerphone(_speaker);
    if (_hasRemoteJoined) {
      _startTimer();
    }
    if (ZegoCallingService.instance.roomUsers.isNotEmpty) {
      _syncZegoRoomUsers(ZegoCallingService.instance.roomUsers);
    }
    if (ZegoCallingService.instance.remoteStreams.isNotEmpty) {
      await _syncRemoteStreams(ZegoCallingService.instance.remoteStreams);
    }
  }

  void _listenEvents() {
    _acceptedSub = ChatSocketService.instance.onCallAccepted.listen((data) {
      if (!mounted || _leaving || !_matchesThisCall(data)) return;
      _maybeSwitchZegoRoomFromEvent(data);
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
      if (uid != null && uid.isNotEmpty && uid != _myUserId) {
        final name = _resolveUserDisplay(uid, fallback: uname);
        _acceptedUserIds.add(uid);
        _declinedUserIds.remove(uid);
        _remoteUsers.putIfAbsent(uid, () => name);
        HapticFeedback.mediumImpact();
        _showEventBanner('$name picked up');
        _markConnectedIfNeeded();
        _syncCallManagerParticipants();
        if (mounted) setState(() {});
      }
    });

    _joinedSub = ChatSocketService.instance.onParticipantJoined.listen((data) {
      if (!mounted || _leaving || !_matchesThisCall(data)) return;
      _maybeSwitchZegoRoomFromEvent(data);
      final uid = (data['userId'] ?? data['senderId'] ?? data['participantId'])
          ?.toString();
      final uname =
          (data['userName'] ?? data['senderName'] ?? data['participantName'])
              ?.toString();
      if (uid != null && uid.isNotEmpty && uid != _myUserId) {
        final name = _resolveUserDisplay(uid, fallback: uname);
        _acceptedUserIds.add(uid);
        _declinedUserIds.remove(uid);
        if (!_remoteUsers.containsKey(uid)) {
          _remoteUsers[uid] = name;
          if (!_previouslySeenUsers.contains(uid)) {
            _previouslySeenUsers.add(uid);
            HapticFeedback.lightImpact();
            _showEventBanner('$name joined the call');
          }
        }
        _markConnectedIfNeeded();
        _syncCallManagerParticipants();
        if (mounted) setState(() {});
      }
    });

    _leftSub = ChatSocketService.instance.onParticipantLeft.listen((data) {
      if (!mounted || _leaving || !_matchesThisCall(data)) return;
      final uid = (data['userId'] ??
              data['leftBy'] ??
              data['senderId'] ??
              data['participantId'])
          ?.toString();
      if (uid != null && uid.isNotEmpty && uid != _myUserId) {
        final leftName = _remoteUsers.remove(uid) ??
            _resolveUserDisplay(uid, fallback: data['userName']?.toString());
        _acceptedUserIds.remove(uid);
        _showEventBanner('$leftName left the call');
        _syncCallManagerParticipants();
        if (mounted) setState(() {});
      }
    });

    _declinedSub = ChatSocketService.instance.onCallDeclined.listen((data) {
      if (!mounted || _leaving || !_matchesThisCall(data)) return;
      final uid = (data['rejectedBy'] ??
              data['userId'] ??
              data['declinedBy'] ??
              data['senderId'])
          ?.toString();
      if (uid != null && uid.isNotEmpty && uid != _myUserId) {
        final name = _resolveUserDisplay(uid, fallback: data['userName']?.toString());
        _declinedUserIds.add(uid);
        _acceptedUserIds.remove(uid);
        _remoteUsers.remove(uid);
        _showEventBanner('$name declined');
        if (mounted) setState(() {});

        // Only auto-end if caller invited known list, NOBODY joined/accepted, and EVERYONE declined
        if (!widget.isIncoming &&
            !_hasRemoteJoined &&
            _acceptedUserIds.isEmpty &&
            widget.participantIds.isNotEmpty &&
            widget.participantIds.every((id) => _declinedUserIds.contains(id))) {
          _stopRingingTone();
          _ringTimeoutTimer?.cancel();
          setState(() => _statusText = 'All Declined');
          Future.delayed(const Duration(milliseconds: 1200), () {
            if (mounted && !_leaving) _endCall();
          });
        }
      }
    });

    _endedSub = ChatSocketService.instance.onCallEnded.listen((data) {
      if (!mounted || _leaving || !_matchesThisCall(data)) return;
      final hasOthersInZego = ZegoCallingService.instance.remoteStreams.isNotEmpty ||
          ZegoCallingService.instance.roomUsers.keys.any((id) => id != _myUserId);
      if (hasOthersInZego) {
        // Other participants are still active in this Zego room — NEVER cut the group call!
        return;
      }
      _endedReason = 'remote_ended';
      _stopRingingTone();
      _ringTimeoutTimer?.cancel();
      CallManagerService.instance.markGroupCallEnded(widget.callId, _activeRoomId);
      _leaveAndPop();
    });

    _streamsSub = ZegoCallingService.instance.onRemoteStreamsChanged.listen((streams) {
      _syncRemoteStreams(streams);
    });

    _roomUsersSub = ZegoCallingService.instance.onRoomUsersChanged.listen((users) {
      _syncZegoRoomUsers(users);
    });

    _deviceSub = ZegoCallingService.instance.onRemoteDeviceStateChanged.listen((_) {
      if (mounted && !_leaving) setState(() {});
    });
  }

  Future<void> _initZegoGroupCall() async {
    final hasPerm = await ZegoCallingService.instance.requestPermissions(
      isVideo: widget.isVideo,
    );
    if (!hasPerm) {
      if (mounted) {
        setState(() => _statusText = 'Permission Required');
      }
      return;
    }

    await ChatSocketService.instance.ensureConnected(
      timeout: const Duration(milliseconds: 1500),
    );
    await TokenStorage.instance.load();
    _myUserId = TokenStorage.instance.userId.isNotEmpty
        ? TokenStorage.instance.userId
        : 'user_${DateTime.now().millisecondsSinceEpoch}';
    _myUserName = TokenStorage.instance.name.isNotEmpty
        ? TokenStorage.instance.name
        : 'User';

    // Sync authoritative roomId from backend call status if available
    if (widget.callId != null && widget.callId!.isNotEmpty) {
      try {
        final details = await CallViewModel.instance
            .getCallDetails(widget.callId!)
            .timeout(const Duration(milliseconds: 1500));
        final authRoom = (details?['roomId'] ??
                details?['room_id'] ??
                details?['channelName'] ??
                details?['channel'])
            ?.toString()
            .trim();
        if (authRoom != null && authRoom.isNotEmpty && authRoom != _activeRoomId) {
          debugPrint('🔄 [GroupCall] Using authoritative roomId from server: $authRoom (was $_activeRoomId)');
          _activeRoomId = authRoom;
          CallManagerService.instance.updateActiveCallMeta(roomId: _activeRoomId);
        }
      } catch (_) {}
    }

    String? token = widget.token;
    if (token == null || token.isEmpty) {
      try {
        final res = widget.isVideo
            ? await CallViewModel.instance
                .getVideoToken(_activeRoomId)
                .timeout(const Duration(seconds: 3))
            : await CallViewModel.instance
                .getVoiceToken(_activeRoomId)
                .timeout(const Duration(seconds: 3));
        token = res?['token']?.toString();
      } catch (e) {
        debugPrint('⚠️ [GroupCall] Token fetch failed, falling back to AppSign: $e');
        token = null;
      }
    }

    final initialized = await ZegoCallingService.instance.initializeEngine(
      isVideo: widget.isVideo,
    );
    if (!initialized || !mounted || _leaving) {
      if (mounted && !_leaving) {
        setState(() => _statusText = 'Engine Init Failed');
      }
      return;
    }

    if (widget.isVideo) {
      final localView = await ZegoCallingService.instance.createLocalPreviewView();
      if (mounted && !_leaving) {
        setState(() => _localVideoWidget = localView);
        await WidgetsBinding.instance.endOfFrame;
      }
    }

    if (!mounted || _leaving) return;

    var loggedIn = await ZegoCallingService.instance.loginRoom(
      roomId: _activeRoomId,
      userId: _myUserId,
      userName: _myUserName,
      token: token,
      isVideo: widget.isVideo,
    );

    if (!loggedIn && mounted && !_leaving) {
      await Future.delayed(const Duration(milliseconds: 500));
      if (!mounted || _leaving) return;
      loggedIn = await ZegoCallingService.instance.loginRoom(
        roomId: _activeRoomId,
        userId: _myUserId,
        userName: _myUserName,
        token: null,
        isVideo: widget.isVideo,
      );
    }

    if (!loggedIn || !mounted || _leaving) {
      if (mounted && !_leaving) {
        final errCode = ZegoCallingService.instance.lastLoginErrorCode;
        setState(() => _statusText = 'Room error ($errCode)');
      }
      return;
    }

    await ZegoCallingService.instance.setSpeakerphone(_speaker);
    if (!_hasRemoteJoined && mounted) {
      setState(() {
        _statusText = widget.isIncoming ? 'Waiting for others...' : 'Ringing...';
      });
    }

    void emitJoinSignal() {
      ChatSocketService.instance.notifyParticipantJoined(
        channelName: _activeRoomId,
        callId: widget.callId ?? _activeRoomId,
        roomId: _activeRoomId,
        userId: _myUserId,
        userName: _myUserName,
        isGroup: true,
      );
    }

    emitJoinSignal();
    _heartbeatTimer?.cancel();
    _heartbeatTimer = Timer.periodic(const Duration(seconds: 4), (_) {
      if (!mounted || _leaving || _hasRemoteJoined) {
        _heartbeatTimer?.cancel();
        return;
      }
      emitJoinSignal();
    });
    _syncCallManagerParticipants();

    if (ZegoCallingService.instance.roomUsers.isNotEmpty) {
      _syncZegoRoomUsers(ZegoCallingService.instance.roomUsers);
    }
    if (ZegoCallingService.instance.remoteStreams.isNotEmpty) {
      await _syncRemoteStreams(ZegoCallingService.instance.remoteStreams);
    }
  }

  void _startTimer() {
    _ticker?.cancel();
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) {
        setState(() => _seconds++);
        CallManagerService.instance.updateActiveCallMeta(
          isConnected: _hasRemoteJoined,
          elapsedSeconds: _seconds,
        );
      }
    });
  }

  String get _clock {
    final m = (_seconds ~/ 60).toString().padLeft(2, '0');
    final s = (_seconds % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  void _minimizeCall() {
    if (_leaving || _minimized) return;
    _minimized = true;
    _stopRingingTone();
    _ticker?.cancel();
    CallManagerService.instance.minimizeCall(
      callId: widget.callId,
      roomId: _activeRoomId,
      isConnected: _hasRemoteJoined,
      elapsedSeconds: _seconds,
      isMuted: _muted,
      isSpeaker: _speaker,
      isCameraOff: _cameraOff,
    );
    if (mounted && Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
    }
  }

  void _leaveAndPop() {
    if (_leaving) return;
    _leaving = true;
    final wasConnected = _hasRemoteJoined;
    final durationSec = _seconds;
    final callId = widget.callId ?? _activeRoomId;
    final reason = _endedReason;
    final metrics = wasConnected
        ? ZegoCallingService.instance.getCollectedQualityMetrics()
        : null;
    _stopRingingTone();
    _ringTimeoutTimer?.cancel();
    _bannerTimer?.cancel();
    _heartbeatTimer?.cancel();
    _ticker?.cancel();
    CallManagerService.instance.clearActiveCall();
    ZegoCallingService.instance.leaveRoomAndDestroy(_activeRoomId);
    if (mounted && Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
    }
    if (wasConnected) {
      CallFeedbackService.instance.onCallClosed(
        callId: callId,
        roomId: _activeRoomId,
        callType: widget.isVideo ? 'video' : 'voice',
        contactName: widget.groupName,
        durationSec: durationSec,
        wasConnected: true,
        isGroup: true,
        endedReason: reason,
        technicalMetadata: metrics,
      );
    }
  }

  Future<void> _toggleMute() async {
    HapticFeedback.selectionClick();
    final next = !_muted;
    await ZegoCallingService.instance.setMicrophoneMute(next);
    CallManagerService.instance.updateActiveCallMeta(isMuted: next);
    if (mounted) setState(() => _muted = next);
  }

  Future<void> _toggleCamera() async {
    HapticFeedback.selectionClick();
    final next = !_cameraOff;
    if (mounted) setState(() => _cameraOff = next);
    CallManagerService.instance.updateActiveCallMeta(isCameraOff: next);
    await ZegoCallingService.instance.setCameraEnabled(!next);
  }

  Future<void> _flipCamera() async {
    HapticFeedback.selectionClick();
    await ZegoCallingService.instance.switchCamera();
  }

  Future<void> _toggleSpeaker() async {
    HapticFeedback.selectionClick();
    final next = !_speaker;
    await ZegoCallingService.instance.setSpeakerphone(next);
    CallManagerService.instance.updateActiveCallMeta(isSpeaker: next);
    if (mounted) setState(() => _speaker = next);
  }

  void _endCall() {
    _endedReason = 'user_ended';
    _stopRingingTone();
    _ringTimeoutTimer?.cancel();
    _heartbeatTimer?.cancel();
    HapticFeedback.heavyImpact();
    final cId = widget.callId ?? _activeRoomId;

    final otherStreams = ZegoCallingService.instance.remoteStreams.isNotEmpty;
    final otherUsers = _remoteUsers.keys.any((id) => id != _myUserId) ||
        ZegoCallingService.instance.roomUsers.keys.any((id) => id != _myUserId);
    final hasOtherActiveParticipants = otherStreams || otherUsers;

    // An invitee (isIncoming) should ONLY end the call for everyone if they genuinely
    // saw others join and then ALL of those others already left (last person standing).
    final isLastInviteeAfterCall = widget.isIncoming &&
        _hasRemoteJoined &&
        _previouslySeenUsers.isNotEmpty &&
        !hasOtherActiveParticipants;

    final shouldEndForAll = widget.isIncoming
        ? isLastInviteeAfterCall
        : (!hasOtherActiveParticipants && _acceptedUserIds.isEmpty);

    if (!shouldEndForAll) {
      // Only THIS participant leaves; remaining people stay on the group call!
      CallManagerService.instance.markLocalLeftGroupCall(
        widget.callId,
        _activeRoomId,
        endedForAll: false,
      );
      ChatSocketService.instance.notifyParticipantLeft(
        channelName: _activeRoomId,
        callId: cId,
        roomId: _activeRoomId,
        userId: _myUserId,
        userName: _myUserName,
        isGroup: true,
        participants: _remoteUsers.keys.toList(),
      );
    } else {
      // Nobody else is in the call: either cancelling unanswered call or last person leaving
      final isCancelUnanswered =
          !_hasRemoteJoined && _acceptedUserIds.isEmpty && !widget.isIncoming;
      CallManagerService.instance.markLocalLeftGroupCall(
        widget.callId,
        _activeRoomId,
        endedForAll: true,
      );
      CallViewModel.instance.endVoiceCall(
        callId: cId,
        durationSec: _seconds,
        roomId: _activeRoomId,
        targetIds: widget.participantIds.isNotEmpty ? widget.participantIds : null,
        endedReason: isCancelUnanswered ? 'cancelled' : 'user_ended',
      );
      ChatSocketService.instance.endCall(
        callId: cId,
        roomId: _activeRoomId,
        targetIds: widget.participantIds.isNotEmpty ? widget.participantIds : null,
      );
      if (isCancelUnanswered) {
        ChatSocketService.instance.cancelAgoraCall(
          callId: cId,
          recipientIds: widget.participantIds,
        );
      }
    }
    _leaveAndPop();
  }

  @override
  void dispose() {
    _stopRingingTone();
    _ringTimeoutTimer?.cancel();
    _bannerTimer?.cancel();
    _heartbeatTimer?.cancel();
    _ticker?.cancel();
    _streamsSub?.cancel();
    _roomUsersSub?.cancel();
    _endedSub?.cancel();
    _declinedSub?.cancel();
    _acceptedSub?.cancel();
    _joinedSub?.cancel();
    _leftSub?.cancel();
    _deviceSub?.cancel();
    if (!_leaving && !_minimized) {
      _leaving = true;
      CallManagerService.instance.clearActiveCall();
      ZegoCallingService.instance.leaveRoomAndDestroy(_activeRoomId);
    }
    super.dispose();
  }

  List<_GroupTileData> _buildTileList(List<String> remoteStreams) {
    final tiles = <_GroupTileData>[];
    final representedUserIds = <String>{};

    // 1. Remote active Zego streams
    for (final streamId in remoteStreams) {
      final uid = ZegoCallingService.instance.streamUserId(streamId) ?? streamId;
      representedUserIds.add(uid);
      final name = _resolveUserDisplay(
        uid,
        fallback: ZegoCallingService.instance.streamUserName(streamId),
      );
      tiles.add(
        _GroupTileData(
          id: 'stream_$streamId',
          userId: uid,
          title: name,
          videoWidget: widget.isVideo ? _remoteWidgets[streamId] : null,
          videoKey: _remoteVideoKeys[streamId],
          cameraOn: widget.isVideo &&
              ZegoCallingService.instance.isRemoteCameraOn(streamId),
          micOn: ZegoCallingService.instance.isRemoteMicOn(streamId),
          subtitleTag: null,
        ),
      );
    }

    // 2. Remote users in Zego room / accepted via socket without a video stream yet
    for (final entry in _remoteUsers.entries) {
      if (entry.key == _myUserId || representedUserIds.contains(entry.key)) {
        continue;
      }
      representedUserIds.add(entry.key);
      final isConnecting = !ZegoCallingService.instance.roomUsers.containsKey(entry.key);
      tiles.add(
        _GroupTileData(
          id: 'user_${entry.key}',
          userId: entry.key,
          title: entry.value,
          videoWidget: null,
          cameraOn: false,
          micOn: true,
          subtitleTag: isConnecting ? 'Picked up • Connecting...' : 'Joined',
        ),
      );
    }

    return tiles;
  }

  @override
  Widget build(BuildContext context) {
    final remoteStreams = ZegoCallingService.instance.remoteStreams;
    final remoteTiles = _buildTileList(remoteStreams);
    final totalParticipants = 1 + remoteTiles.length;
    final headerSubtitle = _hasRemoteJoined
        ? '$_clock • $totalParticipants participants'
        : _statusText;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !_leaving) _minimizeCall();
      },
      child: Scaffold(
        backgroundColor: const Color(0xFF0F172A),
        body: SafeArea(
          child: Stack(
            children: [
              Positioned(
                top: 10,
                left: 16,
                right: 16,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    IconButton(
                      onPressed: _minimizeCall,
                      icon: const Icon(
                        Icons.keyboard_arrow_down_rounded,
                        color: Colors.white,
                        size: 30,
                      ),
                    ),
                    Expanded(
                      child: Column(
                        children: [
                          Text(
                            widget.groupName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 18,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                width: 7,
                                height: 7,
                                decoration: BoxDecoration(
                                  color: _hasRemoteJoined
                                      ? const Color(0xFF25D366)
                                      : const Color(0xFFF59E0B),
                                  shape: BoxShape.circle,
                                ),
                              ),
                              const SizedBox(width: 6),
                              Flexible(
                                child: Text(
                                  headerSubtitle,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: Colors.white.withValues(alpha: 0.78),
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 48),
                  ],
                ),
              ),

              // Invited status chips while ringing/waiting
              if (widget.participantIds.isNotEmpty && remoteTiles.length < widget.participantIds.length)
                Positioned(
                  top: 66,
                  left: 14,
                  right: 14,
                  child: _buildInvitedStatusStrip(),
                ),

              Positioned.fill(
                top: (widget.participantIds.isNotEmpty &&
                        remoteTiles.length < widget.participantIds.length)
                    ? 106
                    : 72,
                bottom: 104,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: _buildStableGrid(remoteTiles),
                ),
              ),

              // Live join / pickup / leave banner pill
              if (_eventBannerText != null)
                Positioned(
                  top: 70,
                  left: 24,
                  right: 24,
                  child: Center(
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 220),
                      child: Container(
                        key: ValueKey(_eventBannerText),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 7,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xFF065F46).withValues(alpha: 0.94),
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(
                            color: const Color(0xFF34D399).withValues(alpha: 0.55),
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.35),
                              blurRadius: 10,
                            ),
                          ],
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.notifications_active_rounded,
                              color: Color(0xFF6EE7B7),
                              size: 15,
                            ),
                            const SizedBox(width: 7),
                            Flexible(
                              child: Text(
                                _eventBannerText!,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),

              Positioned(
                left: 16,
                right: 16,
                bottom: 24,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 12,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFF1E293B).withValues(alpha: 0.92),
                    borderRadius: BorderRadius.circular(32),
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.1),
                    ),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      if (widget.isVideo) ...[
                        _actionBtn(
                          icon: Icons.flip_camera_ios_rounded,
                          label: 'Flip',
                          onTap: _flipCamera,
                        ),
                        _actionBtn(
                          icon: _cameraOff
                              ? Icons.videocam_off_rounded
                              : Icons.videocam_rounded,
                          label: _cameraOff ? 'Cam On' : 'Cam Off',
                          active: _cameraOff,
                          onTap: _toggleCamera,
                        ),
                      ],
                      _endBtn(),
                      _actionBtn(
                        icon: _muted ? Icons.mic_off_rounded : Icons.mic_rounded,
                        label: _muted ? 'Unmute' : 'Mute',
                        active: _muted,
                        onTap: _toggleMute,
                      ),
                      _actionBtn(
                        icon: _speaker
                            ? Icons.volume_up_rounded
                            : Icons.volume_down_rounded,
                        label: _speaker ? 'Speaker' : 'Earpiece',
                        active: _speaker,
                        onTap: _toggleSpeaker,
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildInvitedStatusStrip() {
    final pendingIds = widget.participantIds
        .where((id) => id != _myUserId && !_remoteUsers.containsKey(id))
        .toList();
    if (pendingIds.isEmpty) return const SizedBox.shrink();

    return SizedBox(
      height: 32,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: pendingIds.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, idx) {
          final uid = pendingIds[idx];
          var name = _resolveUserDisplay(uid);
          if (name.trim() == widget.groupName.trim()) {
            name = (widget.isIncoming && uid == widget.callerId)
                ? 'Host'
                : 'Member ${idx + 1}';
          }
          final isDeclined = _declinedUserIds.contains(uid);
          final isAccepted = _acceptedUserIds.contains(uid) ||
              (widget.isIncoming && uid == widget.callerId);
          final label = isDeclined
              ? '$name • Declined'
              : (isAccepted ? '$name • Connecting' : '$name • Ringing');
          final color = isDeclined
              ? const Color(0xFFEF4444)
              : (isAccepted
                  ? const Color(0xFF25D366)
                  : const Color(0xFFF59E0B));

          return Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: color.withValues(alpha: 0.45)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 6,
                  height: 6,
                  decoration: BoxDecoration(color: color, shape: BoxShape.circle),
                ),
                const SizedBox(width: 6),
                Text(
                  label,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _buildLocalTile({String? waitingBanner}) {
    return _participantCard(
      videoWidget: widget.isVideo && _localVideoWidget != null
          ? KeyedSubtree(key: _localVideoKey, child: _localVideoWidget!)
          : null,
      cameraOn: widget.isVideo && !_cameraOff,
      micOn: !_muted,
      title: 'You',
      subtitleTag: waitingBanner,
      colorIndex: 1,
    );
  }

  Widget _buildRemoteTile(_GroupTileData data) {
    return _participantCard(
      videoWidget: data.videoWidget != null
          ? KeyedSubtree(
              key: data.videoKey ?? ValueKey(data.id),
              child: data.videoWidget!,
            )
          : null,
      cameraOn: data.cameraOn,
      micOn: data.micOn,
      title: data.title,
      subtitleTag: data.subtitleTag,
      colorIndex: data.title.hashCode.abs() % 5,
    );
  }

  Widget _buildStableGrid(List<_GroupTileData> remoteTiles) {
    if (remoteTiles.isEmpty) {
      return Center(
        child: SizedBox(
          width: double.infinity,
          height: 410,
          child: _buildLocalTile(
            waitingBanner: widget.isIncoming
                ? 'Waiting for participants...'
                : 'Ringing others... waiting to pick up',
          ),
        ),
      );
    }

    if (remoteTiles.length == 1) {
      return Column(
        children: [
          Expanded(child: _buildRemoteTile(remoteTiles.first)),
          const SizedBox(height: 8),
          Expanded(child: _buildLocalTile()),
        ],
      );
    }

    // 2+ remote participants: non-lazy 2-column grid so GlobalKey PlatformViews are never recycled!
    final allCards = <Widget>[
      _buildLocalTile(),
      for (final t in remoteTiles) _buildRemoteTile(t),
    ];

    final rows = <Widget>[];
    for (int i = 0; i < allCards.length; i += 2) {
      final hasSecond = i + 1 < allCards.length;
      rows.add(
        Expanded(
          child: Row(
            children: [
              Expanded(child: allCards[i]),
              if (hasSecond) ...[
                const SizedBox(width: 8),
                Expanded(child: allCards[i + 1]),
              ] else
                const Spacer(),
            ],
          ),
        ),
      );
      if (i + 2 < allCards.length) {
        rows.add(const SizedBox(height: 8));
      }
    }

    return Column(children: rows);
  }

  Widget _participantCard({
    Widget? videoWidget,
    bool cameraOn = true,
    bool micOn = true,
    required String title,
    String? subtitleTag,
    int colorIndex = 2,
  }) {
    final showVideo = videoWidget != null && cameraOn;
    return ClipRRect(
      borderRadius: BorderRadius.circular(16),
      child: Container(
        color: const Color(0xFF1E293B),
        child: Stack(
          fit: StackFit.expand,
          alignment: Alignment.center,
          children: [
            if (videoWidget != null) Positioned.fill(child: videoWidget),
            if (!showVideo)
              Container(
                color: const Color(0xFF1E293B),
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      QAvatar(name: title, size: 64, colorIndex: colorIndex),
                      if (subtitleTag != null) ...[
                        const SizedBox(height: 10),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.black45,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Text(
                            subtitleTag,
                            style: const TextStyle(
                              color: Colors.white70,
                              fontSize: 11.5,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                      ] else if (widget.isVideo && !cameraOn) ...[
                        const SizedBox(height: 8),
                        const Text(
                          'Camera off',
                          style: TextStyle(color: Colors.white70, fontSize: 12),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            if (showVideo && subtitleTag != null)
              Positioned(
                bottom: 42,
                left: 12,
                right: 12,
                child: Center(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.black54,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Text(
                      subtitleTag,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 12.5,
                      ),
                    ),
                  ),
                ),
              ),
            Positioned(
              left: 8,
              bottom: 8,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: Colors.black54,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 11.5,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    if (!micOn) ...[
                      const SizedBox(width: 4),
                      const Icon(
                        Icons.mic_off_rounded,
                        color: Color(0xFFFCA5A5),
                        size: 12,
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _actionBtn({
    required IconData icon,
    required String label,
    bool active = false,
    required VoidCallback onTap,
  }) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Material(
          color: active ? Colors.white : Colors.white.withValues(alpha: 0.14),
          shape: const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onTap,
            child: SizedBox(
              width: 44,
              height: 44,
              child: Icon(
                icon,
                color: active ? Colors.black : Colors.white,
                size: 22,
              ),
            ),
          ),
        ),
        const SizedBox(height: 4),
        Text(
          label,
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.7),
            fontSize: 11,
          ),
        ),
      ],
    );
  }

  Widget _endBtn() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Material(
          color: const Color(0xFFEF4444),
          shape: const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: _endCall,
            child: const SizedBox(
              width: 58,
              height: 58,
              child: Icon(
                Icons.call_end_rounded,
                color: Colors.white,
                size: 28,
              ),
            ),
          ),
        ),
        const SizedBox(height: 4),
        const Text(
          'Leave',
          style: TextStyle(
            color: Color(0xFFEF4444),
            fontSize: 11,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }
}

class _GroupTileData {
  _GroupTileData({
    required this.id,
    required this.userId,
    required this.title,
    this.videoWidget,
    this.videoKey,
    this.cameraOn = true,
    this.micOn = true,
    this.subtitleTag,
  });

  final String id;
  final String userId;
  final String title;
  final Widget? videoWidget;
  final GlobalKey? videoKey;
  final bool cameraOn;
  final bool micOn;
  final String? subtitleTag;
}
