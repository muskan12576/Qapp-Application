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
import 'package:qapp/theme/app_theme.dart';
import 'package:qapp/widgets/q_avatar.dart';
import 'package:qapp/widgets/q_background.dart';

class VoiceCallScreen extends StatefulWidget {
  const VoiceCallScreen({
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
  final bool initialSpeaker;

  @override
  State<VoiceCallScreen> createState() => _VoiceCallScreenState();
}

class _VoiceCallScreenState extends State<VoiceCallScreen>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulse;
  Timer? _ticker;
  int _seconds = 0;
  bool _muted = false;
  bool _speaker = true;
  bool _isConnected = false;
  bool _callCancelled = false;
  bool _leaving = false;
  bool _minimized = false;
  bool _acceptSynced = false;
  DateTime? _connectedAt;
  String _endedReason = 'ended';
  String? _callStatus;
  String? _activeCallId;
  String? _activeRoomId;
  Timer? _ringTimeoutTimer;
  StreamSubscription? _remoteSub;

  StreamSubscription? _declineSub;
  StreamSubscription? _endedSub;
  StreamSubscription? _busySub;
  StreamSubscription? _acceptedSub;
  StreamSubscription? _peerLeftSub;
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
    _seconds = widget.resumeActive ? widget.initialSeconds : 0;
    _isConnected = widget.initialConnected;
    if (_isConnected) _connectedAt = DateTime.now();
    _muted = widget.resumeActive ? widget.initialMuted : false;
    _speaker = widget.resumeActive ? widget.initialSpeaker : true;
    _callStatus = widget.resumeActive
        ? (_isConnected ? "Connected" : "Ringing...")
        : (_isConnected
            ? "Connected"
            : (widget.isIncoming ? "Connecting..." : "Calling..."));

    _pulse = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    )..repeat();

    CallManagerService.instance.startActiveCall(
      callId: _activeCallId,
      roomId: _activeRoomId,
      title: widget.name,
      isVideo: false,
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
      _attachExistingVoiceCall();
    } else {
      _initZegoVoiceCall();
    }
    if (_isConnected) {
      _startTimer();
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

  Future<void> _playRemoteStreams(List<String> streams) async {
    if (streams.isEmpty) return;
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
    for (final streamId in streams) {
      await ZegoCallingService.instance.startPlayingAudioStream(streamId);
    }
    await ZegoCallingService.instance.setSpeakerphone(_speaker);
    if (mounted) {
      _connectedAt ??= DateTime.now();
      setState(() {
        _isConnected = true;
        _callStatus = "Connected";
      });
      CallManagerService.instance.updateActiveCallMeta(isConnected: true);
      if (_ticker == null || !_ticker!.isActive) _startTimer();
    }
  }

  Future<void> _attachExistingVoiceCall() async {
    _remoteSub?.cancel();
    _remoteSub = ZegoCallingService.instance.onRemoteStreamsChanged.listen((streams) {
      if (!mounted || _leaving) return;
      if (streams.isNotEmpty) {
        _playRemoteStreams(streams);
      } else if (streams.isEmpty && _isConnected) {
        _stopRingingTone();
        setState(() => _callStatus = "Call Ended");
        Future.delayed(const Duration(milliseconds: 900), () {
          if (mounted) _leaveAndPop();
        });
      }
    });
    await ZegoCallingService.instance.setSpeakerphone(_speaker);
    if (ZegoCallingService.instance.remoteStreams.isNotEmpty) {
      _playRemoteStreams(ZegoCallingService.instance.remoteStreams);
    }
  }

  Future<void> _initZegoVoiceCall() async {
    final hasPerm = await ZegoCallingService.instance.requestPermissions(isVideo: false);
    if (!hasPerm) {
      if (mounted) setState(() => _callStatus = "Microphone Permission Required");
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
        final res = await CallViewModel.instance.initiateVoiceCall(
          recipientId: widget.recipientId!,
          chatId: widget.chatId,
        );
        if (_callCancelled || !mounted) {
          if (res != null && res['callId'] != null) {
            CallViewModel.instance.endVoiceCall(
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
        debugPrint('⚠️ [VoiceCall] initiateVoiceCall error: $e');
        if (mounted) {
          setState(() => _callStatus = e.toString().contains('Blocked') ? "Blocked" : "Call Failed");
          Future.delayed(const Duration(milliseconds: 1400), () {
            if (mounted) _leaveAndPop();
          });
        }
        return;
      }
    } else if (widget.isIncoming && roomId != null && (token == null || token.isEmpty)) {
      final res = await CallViewModel.instance.getVoiceToken(roomId);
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
      roomId = 'voice_${widget.chatId ?? widget.recipientId ?? DateTime.now().millisecondsSinceEpoch}';
      _activeRoomId = roomId;
      if (!widget.isIncoming && widget.recipientId != null) {
        ChatSocketService.instance.initiateAgoraCall(
          channelName: roomId,
          callType: 'voice',
          recipientId: widget.recipientId,
          isGroup: false,
          callId: _activeCallId ?? roomId,
        );
      }
    }

    final initialized = await ZegoCallingService.instance.initializeEngine(isVideo: false);
    if (!initialized || _callCancelled || !mounted) {
      if (mounted) setState(() => _callStatus = "Audio Engine Init Failed");
      return;
    }

    _remoteSub?.cancel();
    _remoteSub = ZegoCallingService.instance.onRemoteStreamsChanged.listen((streams) {
      if (!mounted || _leaving) return;
      if (streams.isNotEmpty) {
        _playRemoteStreams(streams);
      } else if (streams.isEmpty && _isConnected) {
        _stopRingingTone();
        setState(() => _callStatus = "Call Ended");
        Future.delayed(const Duration(milliseconds: 900), () {
          if (mounted) _leaveAndPop();
        });
      }
    });

    final loggedIn = await ZegoCallingService.instance.loginRoom(
      roomId: roomId,
      userId: myUserId,
      userName: myUserName,
      token: token,
      isVideo: false,
    );
    if (!loggedIn || _callCancelled || !mounted) {
      if (mounted && !_callCancelled) {
        final code = ZegoCallingService.instance.lastLoginErrorCode;
        setState(() => _callStatus = "Unable to connect ($code)");
      }
      return;
    }

    await ZegoCallingService.instance.setSpeakerphone(_speaker);

    // Play any streams that already exist in room immediately after join
    if (ZegoCallingService.instance.remoteStreams.isNotEmpty) {
      _playRemoteStreams(ZegoCallingService.instance.remoteStreams);
    }
  }

  Future<void> _toggleMute() async {
    HapticFeedback.selectionClick();
    final next = !_muted;
    await ZegoCallingService.instance.setMicrophoneMute(next);
    CallManagerService.instance.updateActiveCallMeta(isMuted: next);
    if (mounted) setState(() => _muted = next);
  }

  Future<void> _toggleSpeaker() async {
    HapticFeedback.selectionClick();
    final next = !_speaker;
    await ZegoCallingService.instance.setSpeakerphone(next);
    CallManagerService.instance.updateActiveCallMeta(isSpeaker: next);
    if (mounted) setState(() => _speaker = next);
  }

  void _minimizeCall() {
    if (_leaving || _minimized) return;
    _minimized = true;
    _ticker?.cancel();
    CallManagerService.instance.minimizeCall(
      callId: _activeCallId,
      roomId: _activeRoomId,
      isConnected: _isConnected,
      elapsedSeconds: _seconds,
      isMuted: _muted,
      isSpeaker: _speaker,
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
        callType: 'voice',
        contactName: widget.name,
        contactPhoto: widget.photo,
        durationSec: durationSec,
        wasConnected: true,
        endedReason: reason,
        technicalMetadata: metrics,
      );
    }
  }

  void _endCall() {
    _endedReason = 'user_ended';
    _callCancelled = true;
    _stopRingingTone();
    _ringTimeoutTimer?.cancel();
    HapticFeedback.heavyImpact();
    final cId = _activeCallId ?? _activeRoomId;
    if (cId != null && cId.isNotEmpty) {
      CallViewModel.instance.endVoiceCall(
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
        CallManagerService.instance.updateActiveCallMeta(isConnected: true);
        if (_ticker == null || !_ticker!.isActive) _startTimer();
      }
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

  void _startTimer() {
    _ticker?.cancel();
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) {
        setState(() => _seconds++);
        CallManagerService.instance.updateActiveCallMeta(
          isConnected: true,
          elapsedSeconds: _seconds,
        );
      }
    });
  }

  @override
  void dispose() {
    _callCancelled = true;
    _stopRingingTone();
    _ringTimeoutTimer?.cancel();
    _remoteSub?.cancel();
    _declineSub?.cancel();
    _endedSub?.cancel();
    _busySub?.cancel();
    _acceptedSub?.cancel();
    _peerLeftSub?.cancel();
    _statusPollTimer?.cancel();
    _ticker?.cancel();
    if (!_leaving && !_minimized) {
      _leaving = true;
      CallManagerService.instance.clearActiveCall();
      ZegoCallingService.instance.leaveRoomAndDestroy(_activeRoomId);
    }
    _pulse.dispose();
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
    final status = widget.status ?? s.callStatus(widget.name);
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !_leaving) _minimizeCall();
      },
      child: Scaffold(
      backgroundColor: AppColors.background,
      body: QBackground(
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 12, 24, 28),
            child: Column(
              children: [
                Align(
                  alignment: Alignment.centerLeft,
                  child: IconButton(
                    onPressed: _minimizeCall,
                    icon: const Icon(
                      Icons.keyboard_arrow_down_rounded,
                      size: 32,
                    ),
                  ),
                ),
                Text(s.voiceCall, style: AppText.subtitle),
                const Spacer(),
                RepaintBoundary(
                  child: AnimatedBuilder(
                    animation: _pulse,
                    builder: (context, child) {
                      final t = _pulse.value;
                      return SizedBox(
                        width: 220,
                        height: 220,
                        child: Stack(
                          alignment: Alignment.center,
                          children: [
                            _ring(148 + t * 56, (1 - t) * 0.35),
                            _ring(120 + t * 30, 0.25),
                            child!,
                          ],
                        ),
                      );
                    },
                    child: QAvatar(
                      name: widget.name,
                      size: 112,
                      colorIndex: widget.colorIndex,
                      photo: widget.photo,
                    ),
                  ),
                ),
                const SizedBox(height: 22),
                Text(
                  widget.name,
                  textAlign: TextAlign.center,
                  style: AppText.title,
                ),
                const SizedBox(height: 6),
                Text(
                  _callStatus ?? status,
                  textAlign: TextAlign.center,
                  style: AppText.subtitle,
                ),
                const SizedBox(height: 8),
                Text(
                  _isConnected ? _clock : (_callStatus ?? s.calling),
                  style: const TextStyle(
                    color: AppColors.accent,
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const Spacer(),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    _round(
                      icon: _muted
                          ? Icons.mic_off_rounded
                          : Icons.mic_none_rounded,
                      label: s.mute,
                      on: _muted,
                      onTap: _toggleMute,
                    ),
                    _end(s.end),
                    _round(
                      icon: _speaker
                          ? Icons.volume_up_rounded
                          : Icons.volume_down_rounded,
                      label: s.speaker,
                      on: _speaker,
                      onTap: _toggleSpeaker,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    ),
    );
  }

  Widget _ring(double size, double opacity) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(
          color: AppColors.accent.withValues(alpha: opacity),
          width: 2,
        ),
      ),
    );
  }

  Widget _round({
    required IconData icon,
    required String label,
    required bool on,
    required VoidCallback onTap,
  }) {
    return Column(
      children: [
        Material(
          color: on ? const Color(0xFF1C8F7C) : AppColors.surface,
          shape: const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onTap,
            child: SizedBox(
              width: 64,
              height: 64,
              child: Icon(icon, color: AppColors.ink),
            ),
          ),
        ),
        const SizedBox(height: 8),
        Text(label, style: TextStyle(color: AppColors.muted, fontSize: 12)),
      ],
    );
  }

  Widget _end(String label) {
    return Column(
      children: [
        Material(
          color: const Color(0xFFE25B5B),
          shape: const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: _endCall,
            child: SizedBox(
              width: 72,
              height: 72,
              child: Icon(
                Icons.call_end_rounded,
                color: AppColors.ink,
                size: 30,
              ),
            ),
          ),
        ),
        const SizedBox(height: 8),
        Text(label, style: TextStyle(color: AppColors.muted, fontSize: 12)),
      ],
    );
  }
}
