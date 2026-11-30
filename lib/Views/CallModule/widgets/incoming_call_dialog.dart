import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_ringtone_player/flutter_ringtone_player.dart';
import 'package:qapp/Services/chat_socket_service.dart';
import 'package:qapp/Services/firebase_notification_service.dart';
import 'package:qapp/Views/CallModule/group_call_screen.dart';
import 'package:qapp/Views/CallModule/model/call_vm.dart';
import 'package:qapp/Views/CallModule/video_call_screen.dart';
import 'package:qapp/Views/CallModule/voice_call_screen.dart';
import 'package:qapp/Views/ChatModule/chat_open_screen.dart';
import 'package:qapp/data/demo_data.dart';
import 'package:qapp/theme/q_route.dart';
import 'package:qapp/widgets/q_avatar.dart';

class IncomingCallDialog extends StatefulWidget {
  final Map<String, dynamic> callData;

  const IncomingCallDialog({super.key, required this.callData});

  static String? _activeCallId;
  static VoidCallback? _activeAcceptFn;

  static void triggerActiveAccept(String? callId) {
    if (_activeAcceptFn == null) return;
    if (callId == null || _activeCallId == null || _activeCallId == callId) {
      _activeAcceptFn?.call();
    }
  }

  static Future<void> show(
    BuildContext context,
    Map<String, dynamic> callData, {
    bool instant = false,
  }) {
    return Navigator.of(context, rootNavigator: true).push<void>(
      PageRouteBuilder<void>(
        opaque: true,
        barrierDismissible: false,
        transitionDuration:
            instant ? Duration.zero : const Duration(milliseconds: 180),
        reverseTransitionDuration: const Duration(milliseconds: 150),
        pageBuilder: (ctx, animation, secondaryAnimation) =>
            IncomingCallDialog(callData: callData),
        transitionsBuilder: (ctx, animation, secondaryAnimation, child) {
          return instant
              ? child
              : FadeTransition(opacity: animation, child: child);
        },
      ),
    );
  }

  @override
  State<IncomingCallDialog> createState() => _IncomingCallDialogState();
}

class _IncomingCallDialogState extends State<IncomingCallDialog>
    with TickerProviderStateMixin {
  late final AnimationController _pulseCtrl;
  late final AnimationController _chevronCtrl;
  Timer? _vibrateTimer;
  Timer? _autoCloseTimer;
  StreamSubscription? _endSub;
  StreamSubscription? _declineSub;
  bool _closed = false;
  bool _silenced = false;
  double _dragOffset = 0.0;

  String? get _roomId {
    for (final raw in [
      widget.callData['roomId'],
      widget.callData['room_id'],
      widget.callData['channelName'],
      widget.callData['channel'],
    ]) {
      final s = raw?.toString().trim() ?? '';
      if (s.isNotEmpty) return s;
    }
    return null;
  }

  List<String> _parseParticipantIds(dynamic raw) {
    if (raw is List) {
      return raw
          .map((e) => e is Map ? (e['userId'] ?? e['id'])?.toString() ?? '' : e.toString())
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toList();
    }
    if (raw is String && raw.trim().isNotEmpty) {
      final t = raw.trim();
      if (t.startsWith('[')) {
        try {
          final decoded = jsonDecode(t);
          if (decoded is List) {
            return decoded.map((e) => e.toString().trim()).where((e) => e.isNotEmpty).toList();
          }
        } catch (_) {}
      }
      return t.split(',').map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
    }
    return const <String>[];
  }

  String get _callId =>
      widget.callData['callId']?.toString() ?? _roomId ?? '';
  String get _callerId => widget.callData['callerId']?.toString() ?? '';
  String get _callerName =>
      widget.callData['groupName']?.toString().isNotEmpty == true
          ? widget.callData['groupName'].toString()
          : (widget.callData['callerName']?.toString().isNotEmpty == true
              ? widget.callData['callerName'].toString()
              : 'Caller');
  String? get _callerPhoto => widget.callData['callerPhoto']?.toString();
  bool get _isVideo =>
      widget.callData['kind'] == 'video' || widget.callData['callType'] == 'video';
  bool get _isGroup =>
      widget.callData['isGroup'] == true ||
      widget.callData['isGroup']?.toString() == 'true';
  String? get _token => widget.callData['token']?.toString();
  bool get _autoAccept =>
      widget.callData['autoAccept'] == true ||
      widget.callData['autoAccept']?.toString() == 'true';

  @override
  void initState() {
    super.initState();
    IncomingCallDialog._activeCallId = _callId;
    IncomingCallDialog._activeAcceptFn = _accept;

    _pulseCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    )..repeat(reverse: true);

    _chevronCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1300),
    )..repeat();

    void checkClose(Map<String, dynamic> data) {
      final evCallId = data['callId']?.toString();
      final evRoomId = data['roomId']?.toString();
      final matches = (evCallId != null &&
              (evCallId == _callId || (_roomId != null && evCallId == _roomId))) ||
          (evRoomId != null && (_roomId == evRoomId || evRoomId == _callId));
      if (matches) _closeDialog();
    }

    _endSub = ChatSocketService.instance.onCallEnded.listen(checkClose);
    _declineSub = ChatSocketService.instance.onCallDeclined.listen((data) {
      if (_isGroup) return; // One invitee declining a group call does not cancel others' ring
      checkClose(data);
    });

    if (ChatSocketService.instance.isCallEnded(_callId, _roomId)) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _closeDialog());
      return;
    }

    if (_autoAccept) {
      _stopRingTone();
      WidgetsBinding.instance.addPostFrameCallback((_) => _accept());
      return;
    }

    try {
      FirebaseNotificationService.cancelIncomingCallNotificationOnly();
      FlutterRingtonePlayer().playRingtone(
        looping: true,
        volume: 1.0,
        asAlarm: true,
      );
    } catch (_) {}

    HapticFeedback.vibrate();
    _vibrateTimer = Timer.periodic(const Duration(milliseconds: 1600), (_) {
      if (!_silenced && !_closed) HapticFeedback.vibrate();
    });

    _autoCloseTimer = Timer(const Duration(seconds: 32), _closeDialog);
  }

  void _silenceRingtone() {
    if (_silenced) return;
    setState(() => _silenced = true);
    _vibrateTimer?.cancel();
    _stopRingTone();
    HapticFeedback.selectionClick();
  }

  void _closeDialog() {
    if (_closed || !mounted) return;
    _closed = true;
    _stopRingTone();
    Navigator.of(context, rootNavigator: true).pop();
  }

  void _stopRingTone() {
    try {
      FirebaseNotificationService.stopCallRingingAlert();
    } catch (_) {}
    try {
      FlutterRingtonePlayer().stop();
    } catch (_) {}
  }

  @override
  void dispose() {
    if (IncomingCallDialog._activeCallId == _callId) {
      IncomingCallDialog._activeCallId = null;
      IncomingCallDialog._activeAcceptFn = null;
    }
    _stopRingTone();
    _vibrateTimer?.cancel();
    _autoCloseTimer?.cancel();
    _endSub?.cancel();
    _declineSub?.cancel();
    _pulseCtrl.dispose();
    _chevronCtrl.dispose();
    super.dispose();
  }

  Future<void> _decline({bool openChatAfter = false}) async {
    if (_closed || !mounted) return;
    final nav = Navigator.of(context, rootNavigator: true);
    _closed = true;
    _stopRingTone();
    HapticFeedback.heavyImpact();
    nav.pop();

    await ChatSocketService.instance.ensureConnected(
      timeout: const Duration(milliseconds: 1200),
    );
    ChatSocketService.instance.declineCall(
      callId: _callId,
      callerId: _callerId,
      roomId: _roomId,
      isGroup: _isGroup,
    );
    CallViewModel.instance.rejectCall(
      callId: _callId,
      callerId: _callerId,
      roomId: _roomId,
    );

    if (openChatAfter && _callerId.isNotEmpty) {
      ChatThread? found;
      for (final t in ChatBook.instance.threads) {
        if (t.peerId == _callerId) {
          found = t;
          break;
        }
      }
      final thread = found ??
          ChatThread(
            chatId: widget.callData['chatId']?.toString(),
            peerId: _callerId,
            name: _callerName,
            header: _callerName,
            time: '',
            preview: '',
            colorIndex: 2,
            phone: '',
            about: '',
            messages: [],
          );
      nav.push(qRoute(ChatOpenScreen(thread: thread)));
    }
  }

  Future<void> _accept() async {
    if (_closed || !mounted) return;
    _closed = true;
    _stopRingTone();
    HapticFeedback.heavyImpact();
    final nav = Navigator.of(context, rootNavigator: true);
    CallViewModel.instance.acceptCall(
      callId: _callId,
      callerId: _callerId,
      roomId: _roomId,
    );
    await ChatSocketService.instance.ensureConnected(
      timeout: const Duration(milliseconds: 1500),
    );
    ChatSocketService.instance.acceptCall(
      callId: _callId,
      callerId: _callerId,
      channelName: _roomId,
      isGroup: _isGroup,
    );
    if (!mounted) return;

    Widget target;
    if (_isGroup) {
      final pIds = _parseParticipantIds(widget.callData['participantIds']);
      final rawCallerName = widget.callData['callerName']?.toString();
      final grpName = widget.callData['groupName']?.toString();
      final personalCallerName =
          (rawCallerName != null && rawCallerName.isNotEmpty && rawCallerName != grpName)
              ? rawCallerName
              : null;
      target = GroupCallScreen(
        groupName: _callerName,
        roomId: _roomId ?? _callId,
        callId: _callId,
        chatId: widget.callData['chatId']?.toString(),
        callerId: _callerId,
        callerName: personalCallerName,
        participantIds: pIds,
        isVideo: _isVideo,
        token: _token,
        isIncoming: true,
      );
    } else if (_isVideo) {
      target = VideoCallScreen(
        name: _callerName,
        photo: _callerPhoto,
        callId: _callId,
        roomId: _roomId,
        token: _token,
        recipientId: _callerId,
        isIncoming: true,
        initialConnected: true,
      );
    } else {
      target = VoiceCallScreen(
        name: _callerName,
        photo: _callerPhoto,
        callId: _callId,
        roomId: _roomId,
        token: _token,
        recipientId: _callerId,
        isIncoming: true,
        initialConnected: true,
      );
    }
    nav.pushReplacement(qRoute(target));
  }

  void _onMessageAction() {
    _decline(openChatAfter: true);
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      child: Scaffold(
        backgroundColor: const Color(0xFF041315),
        body: Container(
          width: double.infinity,
          height: double.infinity,
          decoration: const BoxDecoration(
            gradient: RadialGradient(
              center: Alignment(0, -0.35),
              radius: 1.15,
              colors: [
                Color(0xFF0B3B30),
                Color(0xFF061E22),
                Color(0xFF030D10),
              ],
            ),
          ),
          child: SafeArea(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final maxH = constraints.maxHeight;
                final avatarSize = (maxH * 0.16).clamp(84.0, 122.0);
                return Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 18),
                  child: Column(
                    children: [
                      const SizedBox(height: 8),
                      // Top Header Label
                      AnimatedBuilder(
                        animation: _pulseCtrl,
                        builder: (context, _) {
                          final dotOpacity = 0.45 + 0.55 * _pulseCtrl.value;
                          return Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                _isVideo
                                    ? Icons.videocam_rounded
                                    : Icons.call_rounded,
                                color: const Color(0xFF34D399),
                                size: 17,
                              ),
                              const SizedBox(width: 8),
                              Text(
                                _isGroup
                                    ? (_isVideo
                                        ? 'INCOMING GROUP VIDEO CALL'
                                        : 'INCOMING GROUP VOICE CALL')
                                    : (_isVideo
                                        ? 'INCOMING VIDEO CALL'
                                        : 'INCOMING CALL'),
                                style: const TextStyle(
                                  color: Color(0xFF34D399),
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: 2.0,
                                ),
                              ),
                              const SizedBox(width: 8),
                              Container(
                                width: 8,
                                height: 8,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: const Color(0xFF25D366)
                                      .withValues(alpha: dotOpacity),
                                  boxShadow: [
                                    BoxShadow(
                                      color: const Color(0xFF25D366)
                                          .withValues(alpha: dotOpacity * 0.8),
                                      blurRadius: 8,
                                      spreadRadius: 2,
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          );
                        },
                      ),

                      const Spacer(flex: 2),

                      // Concentric Glowing Avatar Rings (Emerald + Gold)
                      AnimatedBuilder(
                        animation: _pulseCtrl,
                        builder: (context, _) {
                          final p = _pulseCtrl.value;
                          final outerScale = 1.0 + p * 0.14;
                          final innerScale = 1.0 + p * 0.06;
                          return SizedBox(
                            width: avatarSize + 64,
                            height: avatarSize + 64,
                            child: Stack(
                              alignment: Alignment.center,
                              children: [
                                Container(
                                  width: (avatarSize + 44) * outerScale,
                                  height: (avatarSize + 44) * outerScale,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    border: Border.all(
                                      color: const Color(0xFF25D366)
                                          .withValues(alpha: 0.25 + (1 - p) * 0.3),
                                      width: 2.0,
                                    ),
                                    boxShadow: [
                                      BoxShadow(
                                        color: const Color(0xFF25D366)
                                            .withValues(alpha: 0.18),
                                        blurRadius: 28,
                                        spreadRadius: 4,
                                      ),
                                    ],
                                  ),
                                ),
                                Container(
                                  width: (avatarSize + 20) * innerScale,
                                  height: (avatarSize + 20) * innerScale,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    border: Border.all(
                                      color: const Color(0xFFF59E0B)
                                          .withValues(alpha: 0.55),
                                      width: 2.2,
                                    ),
                                  ),
                                ),
                                QAvatar(
                                  name: _callerName,
                                  photo: _callerPhoto,
                                  colorIndex: 2,
                                  size: avatarSize,
                                ),
                              ],
                            ),
                          );
                        },
                      ),

                      const SizedBox(height: 22),

                      // Caller Name
                      Text(
                        _callerName,
                        textAlign: TextAlign.center,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 30,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.3,
                        ),
                      ),
                      const SizedBox(height: 8),

                      // Subtitle "Calling..." + pulsing dots
                      AnimatedBuilder(
                        animation: _chevronCtrl,
                        builder: (context, _) {
                          final v = _chevronCtrl.value;
                          return Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                _silenced
                                    ? 'Ringing muted'
                                    : (_isVideo ? 'Video calling...' : 'Calling...'),
                                style: TextStyle(
                                  color: Colors.white.withValues(alpha: 0.72),
                                  fontSize: 16,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                              if (!_silenced) ...[
                                const SizedBox(width: 8),
                                for (int i = 0; i < 3; i++)
                                  Padding(
                                    padding: const EdgeInsets.only(right: 4),
                                    child: Container(
                                      width: 6,
                                      height: 6,
                                      decoration: BoxDecoration(
                                        shape: BoxShape.circle,
                                        color: const Color(0xFF34D399).withValues(
                                          alpha: ((v * 3 - i) % 3) < 1.2 ? 0.95 : 0.25,
                                        ),
                                      ),
                                    ),
                                  ),
                              ],
                            ],
                          );
                        },
                      ),

                      const Spacer(flex: 3),

                      // Quick Actions Row (Message & Silence)
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                        children: [
                          _QuickCircleAction(
                            icon: Icons.chat_bubble_rounded,
                            label: 'Message',
                            onTap: _onMessageAction,
                          ),
                          _QuickCircleAction(
                            icon: _silenced
                                ? Icons.notifications_off_rounded
                                : Icons.notifications_active_rounded,
                            label: _silenced ? 'Silenced' : 'Silence',
                            active: _silenced,
                            onTap: _silenceRingtone,
                          ),
                        ],
                      ),

                      const SizedBox(height: 28),

                      // Bottom Swipe-to-Answer / Decline Pill Bar
                      _buildSwipeCallSlider(),

                      const SizedBox(height: 10),
                    ],
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSwipeCallSlider() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            final trackWidth = constraints.maxWidth.clamp(250.0, 380.0);
            const handleSize = 58.0;
            final maxShift = (trackWidth - handleSize * 2 - 24).clamp(40.0, 180.0);
            final threshold = maxShift * 0.55;

            return Center(
              child: GestureDetector(
                onHorizontalDragUpdate: (details) {
                  setState(() {
                    _dragOffset = (_dragOffset + details.delta.dx)
                        .clamp(-maxShift, maxShift);
                  });
                },
                onHorizontalDragEnd: (_) {
                  if (_dragOffset >= threshold) {
                    _accept();
                  } else if (_dragOffset <= -threshold) {
                    _decline();
                  } else {
                    setState(() => _dragOffset = 0.0);
                  }
                },
                onHorizontalDragCancel: () {
                  if (mounted) setState(() => _dragOffset = 0.0);
                },
                child: Container(
                  width: trackWidth,
                  height: 74,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(42),
                    gradient: LinearGradient(
                      colors: [
                        const Color(0xFFEF4444).withValues(alpha: 0.24),
                        const Color(0xFF1F2937).withValues(alpha: 0.55),
                        const Color(0xFF22C55E).withValues(alpha: 0.30),
                      ],
                    ),
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.16),
                      width: 1.2,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: const Color(0xFF22C55E).withValues(alpha: 0.16),
                        blurRadius: 24,
                        spreadRadius: 1,
                      ),
                    ],
                  ),
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      // Animated Chevrons + "Swipe to Answer"
                      Transform.translate(
                        offset: Offset(_dragOffset * 0.45, 0),
                        child: AnimatedBuilder(
                          animation: _chevronCtrl,
                          builder: (context, _) {
                            return Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: List.generate(4, (i) {
                                    final phase = ((_chevronCtrl.value * 4) - i) % 4;
                                    final alpha = phase < 1.3 ? 0.95 : 0.28;
                                    return Icon(
                                      Icons.chevron_right_rounded,
                                      size: 16,
                                      color: const Color(0xFF6EE7B7)
                                          .withValues(alpha: alpha),
                                    );
                                  }),
                                ),
                                const SizedBox(height: 1),
                                Text(
                                  _dragOffset < -20
                                      ? 'Release to Decline'
                                      : (_dragOffset > 20
                                          ? 'Release to Answer'
                                          : 'Swipe to Answer'),
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: 0.3,
                                  ),
                                ),
                              ],
                            );
                          },
                        ),
                      ),

                      // Left Red Decline Knob (tap OR slide left)
                      Align(
                        alignment: Alignment.centerLeft,
                        child: Transform.translate(
                          offset: Offset(_dragOffset < 0 ? _dragOffset * 0.25 : 0, 0),
                          child: GestureDetector(
                            onTap: _decline,
                            child: Container(
                              width: handleSize,
                              height: handleSize,
                              decoration: const BoxDecoration(
                                shape: BoxShape.circle,
                                color: Color(0xFFEF4444),
                                boxShadow: [
                                  BoxShadow(
                                    color: Color(0x88EF4444),
                                    blurRadius: 18,
                                    spreadRadius: 2,
                                  ),
                                ],
                              ),
                              child: const Icon(
                                Icons.call_end_rounded,
                                color: Colors.white,
                                size: 28,
                              ),
                            ),
                          ),
                        ),
                      ),

                      // Right Green Accept Knob (tap OR slide right)
                      Align(
                        alignment: Alignment.centerRight,
                        child: Transform.translate(
                          offset: Offset(_dragOffset > 0 ? _dragOffset * 0.25 : 0, 0),
                          child: GestureDetector(
                            onTap: _accept,
                            child: Container(
                              width: handleSize,
                              height: handleSize,
                              decoration: const BoxDecoration(
                                shape: BoxShape.circle,
                                color: Color(0xFF22C55E),
                                boxShadow: [
                                  BoxShadow(
                                    color: Color(0x8822C55E),
                                    blurRadius: 18,
                                    spreadRadius: 2,
                                  ),
                                ],
                              ),
                              child: Icon(
                                _isVideo
                                    ? Icons.videocam_rounded
                                    : Icons.call_rounded,
                                color: Colors.white,
                                size: 28,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
        const SizedBox(height: 10),
        SizedBox(
          width: 340,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'Decline',
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.72),
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(
                  'Accept',
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.72),
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _QuickCircleAction extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool active;

  const _QuickCircleAction({
    required this.icon,
    required this.label,
    required this.onTap,
    this.active = false,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 52,
            height: 52,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: active
                  ? const Color(0xFF25D366).withValues(alpha: 0.22)
                  : Colors.white.withValues(alpha: 0.12),
              border: Border.all(
                color: active
                    ? const Color(0xFF34D399)
                    : Colors.white.withValues(alpha: 0.16),
              ),
            ),
            child: Icon(
              icon,
              color: active ? const Color(0xFF34D399) : Colors.white,
              size: 22,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            label,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.78),
              fontSize: 12.5,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }
}
