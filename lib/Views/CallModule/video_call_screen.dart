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
import 'package:qapp/l10n/app_lang.dart';
import 'package:qapp/widgets/q_avatar.dart';

class VideoCallScreen extends StatefulWidget {
  const VideoCallScreen({
    super.key,
    required this.name,
    this.colorIndex = 1,
    this.status,
    this.photo,
    this.recipientId,
    this.chatId,
    this.callId,
    this.roomId,
    this.token,
    this.isIncoming = false,
    this.resumeActive = false,
    this.initialSeconds = 0,
    this.initialConnected = false,
    this.initialMuted = false,
    this.initialCameraOff = false,
    this.initialSpeaker = true,
  });

  final String name;
  final int colorIndex;
  final String? status;
  final String? photo;
  final String? recipientId;
  final String? chatId;
  final String? callId;
  final String? roomId;
  final String? token;
  final bool isIncoming;
  final bool resumeActive;
  final int initialSeconds;
  final bool initialConnected;
  final bool initialMuted;
  final bool initialCameraOff;
  final bool initialSpeaker;

  @override
  State<VideoCallScreen> createState() => _VideoCallScreenState();
}

class _VideoCallScreenState extends State<VideoCallScreen> {
  Timer? _ticker;
  int _seconds = 0;
  bool _muted = false;
  bool _cameraOff = false;
  bool _speaker = true;
  bool _isConnected = false;
  bool _callCancelled = false;
  bool _leaving = false;
  bool _minimized = false;
  bool _acceptSynced = false;
  DateTime? _connectedAt;
  String _endedReason = 'ended';
  String? _activeCallId;
  String? _activeRoomId;
  String? _callStatus;

  Widget? _localVideoWidget;
  Widget? _remoteVideoWidget;
  String? _remoteStreamId;

  Offset _pipPosition = const Offset(16, 80);

  StreamSubscription? _remoteSub;
  StreamSubscription? _deviceSub;
  StreamSubscription? _declineSub;
  StreamSubscription? _endedSub;
  StreamSubscription? _busySub;
  StreamSubscription? _acceptedSub;
  StreamSubscription? _peerLeftSub;
  Timer? _ringTimeoutTimer;
  Timer? _statusPollTimer;

  int get _effectiveDuration {
    if (_seconds > 0) return _seconds;
    if (_isConnected && _connectedAt != null) {
      return DateTime.now().difference(_connectedAt!).inSeconds.clamp(1, 86400);
    }
    return _seconds;
  }

  @override
  void initState() {
    super.initState();
    _activeCallId = widget.callId;
    _activeRoomId = widget.roomId;
    _seconds = widget.initialSeconds;
    _isConnected = widget.initialConnected;
    if (_isConnected) _connectedAt = DateTime.now();
    _muted = widget.resumeActive ? widget.initialMuted : false;
    _cameraOff = widget.resumeActive ? widget.initialCameraOff : false;
    _speaker = widget.resumeActive ? widget.initialSpeaker : true;
    _callStatus = widget.resumeActive
        ? (_isConnected ? "Connected" : "Ringing...")
        : (_isConnected
            ? "Connected"
            : (widget.isIncoming ? "Connecting..." : "Calling..."));

    CallManagerService.instance.startActiveCall(
      callId: _activeCallId,
      roomId: _activeRoomId,
      title: widget.name,
      isVideo: true,
      isGroup: false,
      peerId: widget.recipientId,
      chatId: widget.chatId,
      photo: widget.photo,
      token: widget.token,
      isIncoming: widget.isIncoming,
      isConnected: _isConnected,
      elapsedSeconds: _seconds,
    );

    if (!widget.isIncoming && !widget.resumeActive) {
      _playRingingTone();
      _startRingTimeout();
    }

    _listenSockets();
    if (widget.resumeActive && ZegoCallingService.instance.isLoggedIn) {
      _reattachActiveZego();
    } else {
      _initZegoVideoCall();
    }
    if (_isConnected) {
      _startTimer();
    }
  }

  Future<void> _reattachActiveZego() async {
    final localWidget = await ZegoCallingService.instance.createLocalPreviewView();
    if (mounted && !_leaving) {
      setState(() => _localVideoWidget = localWidget);
    }
    if (ZegoCallingService.instance.remoteStreams.isNotEmpty) {
      await _attachRemoteStreams(ZegoCallingService.instance.remoteStreams);
    }
  }

  void _startRingTimeout() {
    _ringTimeoutTimer?.cancel();
    _ringTimeoutTimer = Timer(const Duration(seconds: 28), () {
      if (!mounted || _isConnected) return;
      _stopRingingTone();
      setState(() => _callStatus = "No Answer");
      HapticFeedback.mediumImpact();
      _endCall();
    });
  }

  void _playRingingTone() {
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
    try {
      FlutterRingtonePlayer().stop();
    } catch (_) {}
  }

  bool _matchesCallEvent(Map<String, dynamic> data) {
    final evCallId = data['callId']?.toString();
    final evRoomId = data['roomId']?.toString();
    if (evCallId == null && evRoomId == null) return true;
    if (_activeCallId != null && (evCallId == _activeCallId || evRoomId == _activeCallId)) return true;
    if (_activeRoomId != null && (evRoomId == _activeRoomId || evCallId == _activeRoomId)) return true;
    return _activeCallId == null && _activeRoomId == null;
  }

  Future<void> _attachRemoteStreams(List<String> streams) async {
    if (!mounted || _leaving) return;
    if (streams.isNotEmpty) {
      _stopRingingTone();
      _ringTimeoutTimer?.cancel();
      if (widget.isIncoming &&
          !_acceptSynced &&
          (_activeCallId ?? _activeRoomId) != null &&
          widget.recipientId != null) {
        _acceptSynced = true;
        CallViewModel.instance.acceptCall(
          callId: (_activeCallId ?? _activeRoomId)!,
          callerId: widget.recipientId!,
          roomId: _activeRoomId,
        );
      }
      final streamId = streams.first;
      if (_remoteStreamId != streamId || _remoteVideoWidget == null) {
        _remoteStreamId = streamId;
        final remoteWidget = await ZegoCallingService.instance.createRemoteVideoView(streamId);
        if (mounted && !_leaving) {
          _connectedAt ??= DateTime.now();
          setState(() {
            _remoteVideoWidget = remoteWidget;
            _isConnected = true;
            _callStatus = "Connected";
          });
          CallManagerService.instance.updateActiveCallMeta(
            callId: _activeCallId,
            roomId: _activeRoomId,
            isConnected: true,
            elapsedSeconds: _seconds,
          );
          if (_ticker == null || !_ticker!.isActive) _startTimer();
        }
      } else if (!_isConnected && mounted) {
        _connectedAt ??= DateTime.now();
        setState(() {
          _isConnected = true;
          _callStatus = "Connected";
        });
        CallManagerService.instance.updateActiveCallMeta(
          callId: _activeCallId,
          roomId: _activeRoomId,
          isConnected: true,
          elapsedSeconds: _seconds,
        );
        if (_ticker == null || !_ticker!.isActive) _startTimer();
      }
    } else if (streams.isEmpty && _isConnected) {
      _stopRingingTone();
      setState(() {
        _remoteVideoWidget = null;
        _remoteStreamId = null;
        _callStatus = "Call Ended";
      });
      Future.delayed(const Duration(milliseconds: 900), () {
        if (mounted) _leaveAndPop();
      });
    }
  }

  void _listenSockets() {
    _declineSub = ChatSocketService.instance.onCallDeclined.listen((data) {
      if (mounted && !_leaving && _matchesCallEvent(data)) {
        _stopRingingTone();
        _ringTimeoutTimer?.cancel();
        setState(() => _callStatus = "Call Declined");
        HapticFeedback.mediumImpact();
        Future.delayed(const Duration(milliseconds: 350), () {
          if (mounted) _leaveAndPop();
        });
      }
    });

    _endedSub = ChatSocketService.instance.onCallEnded.listen((data) {
      if (mounted && !_leaving && _matchesCallEvent(data)) {
        _endedReason = 'remote_ended';
        _stopRingingTone();
        _ringTimeoutTimer?.cancel();
        setState(() => _callStatus = "Call Ended");
        Future.delayed(const Duration(milliseconds: 250), () {
          if (mounted) _leaveAndPop();
        });
      }
    });

    _busySub = ChatSocketService.instance.onCallBusy.listen((data) {
      if (mounted && !_leaving && _matchesCallEvent(data)) {
        _stopRingingTone();
        _ringTimeoutTimer?.cancel();
        setState(() => _callStatus = "User Busy");
        Future.delayed(const Duration(milliseconds: 1100), () {
          if (mounted) _leaveAndPop();
        });
      }
    });

    _acceptedSub = ChatSocketService.instance.onCallAccepted.listen((data) {
      if (mounted && !_leaving && _matchesCallEvent(data)) {
        _stopRingingTone();
        _ringTimeoutTimer?.cancel();
        _connectedAt ??= DateTime.now();
        setState(() {
          _isConnected = true;
          _callStatus = "Connected";
        });
        CallManagerService.instance.updateActiveCallMeta(
          callId: _activeCallId,
          roomId: _activeRoomId,
          isConnected: true,
          elapsedSeconds: _seconds,
        );
        if (_ticker == null || !_ticker!.isActive) _startTimer();
      }
    });

    _remoteSub = ZegoCallingService.instance.onRemoteStreamsChanged.listen((streams) {
      _attachRemoteStreams(streams);
    });
    _deviceSub = ZegoCallingService.instance.onRemoteDeviceStateChanged.listen((_) {
      if (mounted) setState(() {});
    });

    _peerLeftSub = ZegoCallingService.instance.onPeerLeftRoom.listen((roomId) {
      if (mounted && !_leaving && _isConnected && roomId == _activeRoomId) {
        _endedReason = 'remote_ended';
        _stopRingingTone();
        _ringTimeoutTimer?.cancel();
        setState(() => _callStatus = "Call Ended");
        Future.delayed(const Duration(milliseconds: 200), () {
          if (mounted) _leaveAndPop();
        });
      }
    });

    _statusPollTimer?.cancel();
    _statusPollTimer = Timer.periodic(const Duration(seconds: 3), (_) async {
      if (!mounted || _leaving || _minimized) return;
      final cId = _activeCallId ?? _activeRoomId;
      if (cId == null || cId.isEmpty) return;
      final st = await CallViewModel.instance.getCallStatus(cId);
      if (!mounted || _leaving || _minimized) return;
      if (st == 'ended' || st == 'rejected' || st == 'missed') {
        _endedReason = st == 'ended' ? 'remote_ended' : st!;
        _stopRingingTone();
        _ringTimeoutTimer?.cancel();
        setState(() => _callStatus = st == 'rejected' ? "Call Declined" : "Call Ended");
        _leaveAndPop();
      }
    });
  }

  Future<void> _initZegoVideoCall() async {
    final hasPerm = await ZegoCallingService.instance.requestPermissions(isVideo: true);
    if (!hasPerm) {
      if (mounted) {
        setState(() => _callStatus = "Camera & Mic Permission Required");
      }
      return;
    }

    await ChatSocketService.instance.ensureConnected(
      timeout: const Duration(milliseconds: 1500),
    );
    await TokenStorage.instance.load();
    final myUserId = TokenStorage.instance.userId.isNotEmpty
        ? TokenStorage.instance.userId
        : 'user_${DateTime.now().millisecondsSinceEpoch}';
    final myUserName = TokenStorage.instance.name.isNotEmpty
        ? TokenStorage.instance.name
        : 'User';

    String? token = widget.token;
    String? roomId = widget.roomId;

    if (!widget.isIncoming && widget.recipientId != null) {
      try {
        final res = await CallViewModel.instance.initiateVideoCall(
          recipientId: widget.recipientId!,
          chatId: widget.chatId,
        );
        if (_callCancelled || !mounted) {
          if (res != null && res['callId'] != null) {
            CallViewModel.instance.endVideoCall(
              callId: res['callId'].toString(),
              durationSec: 0,
              recipientId: widget.recipientId,
              roomId: res['roomId']?.toString(),
            );
            ChatSocketService.instance.endCall(
              callId: res['callId'].toString(),
              recipientId: widget.recipientId,
              roomId: res['roomId']?.toString(),
            );
          }
          return;
        }
        if (res != null) {
          _activeCallId = res['callId']?.toString() ?? _activeCallId;
          roomId = res['roomId']?.toString();
          token = res['token']?.toString();
          _activeRoomId = roomId;
          CallManagerService.instance.updateActiveCallMeta(
            callId: _activeCallId,
            roomId: _activeRoomId,
            token: token,
          );
        }
      } catch (e) {
        debugPrint('⚠️ [VideoCall] initiateVideoCall error: $e');
        if (mounted) {
          setState(() => _callStatus = e.toString().contains('Blocked') ? "Blocked" : "Call Failed");
          Future.delayed(const Duration(milliseconds: 1400), () {
            if (mounted) _leaveAndPop();
          });
        }
        return;
      }
    } else if (widget.isIncoming && roomId != null && (token == null || token.isEmpty)) {
      final res = await CallViewModel.instance.getVideoToken(roomId);
      if (res != null) {
        token = res['token']?.toString();
      }
    }

    if (_callCancelled ||
        !mounted ||
        ChatSocketService.instance.isCallEnded(_activeCallId, roomId)) {
      if (mounted && !_leaving) _leaveAndPop();
      return;
    }

    if (roomId == null || roomId.isEmpty) {
      roomId = 'video_${widget.chatId ?? widget.recipientId ?? DateTime.now().millisecondsSinceEpoch}';
      _activeRoomId = roomId;
    }

    final initialized = await ZegoCallingService.instance.initializeEngine(isVideo: true);
    if (!initialized || _callCancelled || !mounted) {
      if (mounted && !_callCancelled) setState(() => _callStatus = "Engine Init Failed");
      return;
    }

    final localWidget = await ZegoCallingService.instance.createLocalPreviewView();
    if (mounted && !_callCancelled) {
      setState(() => _localVideoWidget = localWidget);
      await WidgetsBinding.instance.endOfFrame;
    }

    if (_callCancelled || !mounted) return;

    final loggedIn = await ZegoCallingService.instance.loginRoom(
      roomId: roomId,
      userId: myUserId,
      userName: myUserName,
      token: token,
      isVideo: true,
    );

    if (!loggedIn || _callCancelled || !mounted) {
      if (mounted && !_callCancelled) setState(() => _callStatus = "Failed to join room");
      return;
    }

    await ZegoCallingService.instance.setSpeakerphone(true);

    if (mounted && !_isConnected) {
      setState(() {
        _callStatus = widget.isIncoming ? "Connecting..." : "Ringing...";
      });
    }

    if (ZegoCallingService.instance.remoteStreams.isNotEmpty) {
      await _attachRemoteStreams(ZegoCallingService.instance.remoteStreams);
    }
  }

  void _startTimer() {
    _ticker?.cancel();
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) {
        setState(() => _seconds++);
        CallManagerService.instance.updateActiveCallMeta(
          isConnected: _isConnected,
          elapsedSeconds: _seconds,
        );
      }
    });
  }

  void _minimizeCall() {
    if (_leaving || _minimized) return;
    _minimized = true;
    _stopRingingTone();
    CallManagerService.instance.minimizeCall(
      callId: _activeCallId,
      roomId: _activeRoomId,
      isConnected: _isConnected,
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
    _callCancelled = true;
    final wasConnected = _isConnected;
    final durationSec = _effectiveDuration;
    final callId = _activeCallId ?? _activeRoomId;
    final roomId = _activeRoomId;
    final reason = _endedReason;
    final metrics = wasConnected
        ? ZegoCallingService.instance.getCollectedQualityMetrics()
        : null;
    _stopRingingTone();
    _ringTimeoutTimer?.cancel();
    _ticker?.cancel();
    CallManagerService.instance.clearActiveCall();
    ZegoCallingService.instance.leaveRoomAndDestroy(roomId);
    if (mounted && Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
    }
    if (wasConnected) {
      CallFeedbackService.instance.onCallClosed(
        callId: callId,
        roomId: roomId,
        callType: 'video',
        contactName: widget.name,
        contactPhoto: widget.photo,
        durationSec: durationSec,
        wasConnected: true,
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
    await ZegoCallingService.instance.setCameraEnabled(!next);
    CallManagerService.instance.updateActiveCallMeta(isCameraOff: next);
    if (mounted) setState(() => _cameraOff = next);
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
    _callCancelled = true;
    _stopRingingTone();
    _ringTimeoutTimer?.cancel();
    HapticFeedback.heavyImpact();
    final cId = _activeCallId ?? _activeRoomId;
    if (cId != null && cId.isNotEmpty) {
      CallViewModel.instance.endVideoCall(
        callId: cId,
        durationSec: _effectiveDuration,
        recipientId: widget.recipientId,
        roomId: _activeRoomId,
        endedReason: 'user_ended',
      );
      ChatSocketService.instance.endCall(
        callId: cId,
        recipientId: widget.recipientId,
        roomId: _activeRoomId,
      );
    }
    _leaveAndPop();
  }

  @override
  void dispose() {
    _callCancelled = true;
    _stopRingingTone();
    _ringTimeoutTimer?.cancel();
    _ticker?.cancel();
    _remoteSub?.cancel();
    _deviceSub?.cancel();
    _declineSub?.cancel();
    _endedSub?.cancel();
    _busySub?.cancel();
    _acceptedSub?.cancel();
    _peerLeftSub?.cancel();
    _statusPollTimer?.cancel();
    if (!_leaving && !_minimized) {
      _leaving = true;
      CallManagerService.instance.clearActiveCall();
      ZegoCallingService.instance.leaveRoomAndDestroy(_activeRoomId);
    }
    super.dispose();
  }

  String get _clock {
    final m = (_seconds ~/ 60).toString().padLeft(2, '0');
    final s = (_seconds % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final statusText = _callStatus ?? widget.status ?? s.callStatus(widget.name);
    final remoteCamOn = _remoteStreamId == null
        ? true
        : ZegoCallingService.instance.isRemoteCameraOn(_remoteStreamId!);
    final hasRemote = _isConnected && _remoteVideoWidget != null;
    final size = MediaQuery.sizeOf(context);

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !_leaving && !_minimized) _minimizeCall();
      },
      child: Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        children: [
          // 1. Background / Remote Full-Screen Video
          Positioned.fill(
            child: hasRemote
                ? Stack(
                    fit: StackFit.expand,
                    children: [
                      KeyedSubtree(
                        key: ValueKey('remote_$_remoteStreamId'),
                        child: _remoteVideoWidget!,
                      ),
                      if (!remoteCamOn)
                        Container(
                          color: const Color(0xFF0F172A),
                          child: Center(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                QAvatar(
                                  name: widget.name,
                                  size: 110,
                                  colorIndex: widget.colorIndex,
                                  photo: widget.photo,
                                ),
                                const SizedBox(height: 12),
                                const Text(
                                  'Camera is off',
                                  style: TextStyle(color: Colors.white70, fontSize: 14),
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  )
                : Container(
                    color: const Color(0xFF0F172A),
                    child: Center(
                      child: QAvatar(
                        name: widget.name,
                        size: 110,
                        colorIndex: widget.colorIndex,
                        photo: widget.photo,
                      ),
                    ),
                  ),
          ),

          // 2. Single Stable Slot for Local Camera Preview (Full-screen when waiting, PIP when remote video arrives)
          if (_localVideoWidget != null)
            Positioned(
              key: const ValueKey('stable_local_preview_slot'),
              top: hasRemote ? _pipPosition.dy : 0,
              right: hasRemote ? _pipPosition.dx : 0,
              left: hasRemote ? null : 0,
              bottom: hasRemote ? null : 0,
              width: hasRemote ? 114 : null,
              height: hasRemote ? 156 : null,
              child: GestureDetector(
                onPanUpdate: hasRemote
                    ? (details) {
                        setState(() {
                          _pipPosition = Offset(
                            (_pipPosition.dx - details.delta.dx).clamp(10.0, size.width - 124),
                            (_pipPosition.dy + details.delta.dy).clamp(40.0, size.height - 260),
                          );
                        });
                      }
                    : null,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(hasRemote ? 16 : 0),
                  child: Container(
                    decoration: hasRemote
                        ? BoxDecoration(
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(color: Colors.white30, width: 2),
                            boxShadow: const [
                              BoxShadow(
                                color: Colors.black45,
                                blurRadius: 12,
                                spreadRadius: 2,
                              ),
                            ],
                          )
                        : null,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        _localVideoWidget!,
                        if (_cameraOff)
                          Container(
                            color: const Color(0xFF0F172A),
                            child: Center(
                              child: hasRemote
                                  ? const Icon(Icons.videocam_off_rounded, color: Colors.white54, size: 30)
                                  : QAvatar(
                                      name: widget.name,
                                      size: 110,
                                      colorIndex: widget.colorIndex,
                                      photo: widget.photo,
                                    ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),

          // 3. Caller Info overlay when waiting for remote stream
          if (!hasRemote)
            Positioned(
              top: 70,
              left: 20,
              right: 20,
              child: Column(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                    decoration: BoxDecoration(
                      color: Colors.black54,
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.videocam_rounded, color: Color(0xFF25D366), size: 16),
                        const SizedBox(width: 6),
                        Text(
                          "Qapp Video Call",
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.8),
                            fontSize: 13,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    widget.name,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 26,
                      fontWeight: FontWeight.bold,
                      shadows: [Shadow(color: Colors.black54, blurRadius: 10)],
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    statusText,
                    style: TextStyle(
                      color: statusText.contains("Declined") || statusText.contains("Failed")
                          ? const Color(0xFFEF4444)
                          : Colors.white70,
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      shadows: const [Shadow(color: Colors.black54, blurRadius: 8)],
                    ),
                  ),
                ],
              ),
            ),

          // 4. Top Call Duration pill when connected
          if (_isConnected)
            Positioned(
              top: 50,
              left: 20,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                decoration: BoxDecoration(
                  color: Colors.black54,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: Colors.white24),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 8,
                      height: 8,
                      decoration: const BoxDecoration(
                        color: Color(0xFF25D366),
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      _clock,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 14,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ),
              ),
            ),

          // 4b. Top-right Minimize Arrow (back to chats without ending call)
          Positioned(
            top: 46,
            right: 16,
            child: Material(
              color: Colors.black54,
              shape: const CircleBorder(),
              child: IconButton(
                onPressed: _minimizeCall,
                tooltip: 'Minimize call',
                icon: const Icon(
                  Icons.keyboard_arrow_down_rounded,
                  color: Colors.white,
                  size: 26,
                ),
              ),
            ),
          ),

          // 5. Bottom Call Controls Bar
          Positioned(
            left: 16,
            right: 16,
            bottom: 36,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
              decoration: BoxDecoration(
                color: const Color(0xFF1E293B).withValues(alpha: 0.88),
                borderRadius: BorderRadius.circular(32),
                border: Border.all(color: Colors.white.withValues(alpha: 0.1)),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.4),
                    blurRadius: 20,
                    spreadRadius: 2,
                  ),
                ],
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  _actionButton(
                    icon: Icons.flip_camera_ios_rounded,
                    label: "Flip",
                    active: false,
                    onTap: _flipCamera,
                  ),
                  _actionButton(
                    icon: _cameraOff ? Icons.videocam_off_rounded : Icons.videocam_rounded,
                    label: _cameraOff ? "Cam On" : "Cam Off",
                    active: _cameraOff,
                    onTap: _toggleCamera,
                  ),
                  _endButton(),
                  _actionButton(
                    icon: _muted ? Icons.mic_off_rounded : Icons.mic_rounded,
                    label: _muted ? "Unmute" : "Mute",
                    active: _muted,
                    onTap: _toggleMute,
                  ),
                  _actionButton(
                    icon: _speaker ? Icons.volume_up_rounded : Icons.volume_down_rounded,
                    label: _speaker ? "Speaker" : "Earpiece",
                    active: !_speaker,
                    onTap: _toggleSpeaker,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    ),
    );
  }

  Widget _actionButton({
    required IconData icon,
    required String label,
    required bool active,
    required VoidCallback onTap,
  }) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Material(
          color: active ? Colors.white : Colors.white.withValues(alpha: 0.15),
          shape: const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onTap,
            child: SizedBox(
              width: 48,
              height: 48,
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
            fontSize: 10.5,
            fontWeight: FontWeight.w500,
          ),
        ),
      ],
    );
  }

  Widget _endButton() {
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
          "End",
          style: TextStyle(
            color: Color(0xFFEF4444),
            fontSize: 10.5,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }
}
