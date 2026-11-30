import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:zego_express_engine/zego_express_engine.dart';

class ZegoCallingService {
  ZegoCallingService._();
  static final ZegoCallingService instance = ZegoCallingService._();
  static const _audioRouteChannel = MethodChannel('qapp/audio_route');

  static const int appId = 10954316;
  static const String appSign =
      'f456e6b083e737f9a75b9a703898587a9f57642dacbe90b4852371d617ab2833';

  bool _isInitialized = false;
  bool _engineIsVideo = false;
  bool _isLoggedIn = false;
  String? _currentRoomId;
  bool _isMuted = false;
  bool _isCameraOff = false;
  bool _isSpeaker = false;
  bool _useFront = true;
  int _lastLoginErrorCode = 0;

  int? _lastRttMs;
  double? _lastPacketLossPct;
  double? _lastAudioKbps;
  double? _lastVideoKbps;
  double? _lastVideoFps;
  String? _lastNetworkQuality;
  int _reconnectCount = 0;
  bool _hasConnectedStream = false;

  Future<void> _opChain = Future.value();

  int? _localPreviewViewId;
  final Map<String, int> _remoteViewIds = {};
  final Map<String, bool> _remoteCameraStates = {};
  final Map<String, bool> _remoteMicStates = {};
  final Map<String, String> _roomUsers = {};
  final Map<String, String> _streamUserIds = {};
  final Map<String, String> _streamUserNames = {};

  bool get isInitialized => _isInitialized;
  bool get isLoggedIn => _isLoggedIn;
  String? get currentRoomId => _currentRoomId;
  int get lastLoginErrorCode => _lastLoginErrorCode;
  Map<String, String> get roomUsers => Map.unmodifiable(_roomUsers);

  String? streamUserId(String streamId) {
    final direct = _streamUserIds[streamId];
    if (direct != null && direct.isNotEmpty) return direct;
    final room = _currentRoomId;
    if (room != null && room.isNotEmpty) {
      final prefix = 's_${room}_';
      if (streamId.startsWith(prefix)) {
        return streamId.substring(prefix.length);
      }
      final safeRoom = room.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
      final safePrefix = 's_${safeRoom}_';
      if (streamId.startsWith(safePrefix)) {
        return streamId.substring(safePrefix.length);
      }
    }
    return null;
  }

  String? streamUserName(String streamId) {
    final direct = _streamUserNames[streamId];
    if (direct != null && direct.isNotEmpty) return direct;
    final uid = streamUserId(streamId);
    if (uid != null) {
      final fromRoom = _roomUsers[uid];
      if (fromRoom != null && fromRoom.isNotEmpty) return fromRoom;
    }
    return null;
  }

  Map<String, dynamic>? getCollectedQualityMetrics() {
    final map = <String, dynamic>{};
    if (_lastNetworkQuality != null) map['networkQuality'] = _lastNetworkQuality;
    if (_lastRttMs != null) map['rttMs'] = _lastRttMs;
    if (_lastPacketLossPct != null) map['packetLossPercent'] = _lastPacketLossPct;
    if (_lastAudioKbps != null) map['audioBitrateKbps'] = _lastAudioKbps;
    if (_lastVideoKbps != null) map['videoBitrateKbps'] = _lastVideoKbps;
    if (_lastVideoFps != null) map['videoFps'] = _lastVideoFps;
    if (_reconnectCount > 0) map['reconnectCount'] = _reconnectCount;
    return map.isEmpty ? null : map;
  }

  void _resetQualityMetrics() {
    _lastRttMs = null;
    _lastPacketLossPct = null;
    _lastAudioKbps = null;
    _lastVideoKbps = null;
    _lastVideoFps = null;
    _lastNetworkQuality = null;
    _reconnectCount = 0;
    _hasConnectedStream = false;
  }
  bool get isMuted => _isMuted;
  bool get isCameraOff => _isCameraOff;
  bool get isSpeaker => _isSpeaker;
  bool get useFrontCamera => _useFront;

  bool isRemoteCameraOn(String streamId) => _remoteCameraStates[streamId] ?? true;
  bool isRemoteMicOn(String streamId) => _remoteMicStates[streamId] ?? true;

  final _remoteStreamsController = StreamController<List<String>>.broadcast();
  Stream<List<String>> get onRemoteStreamsChanged =>
      _remoteStreamsController.stream;

  final _remoteDeviceController = StreamController<void>.broadcast();
  Stream<void> get onRemoteDeviceStateChanged => _remoteDeviceController.stream;

  final _callConnectedController = StreamController<bool>.broadcast();
  Stream<bool> get onCallConnected => _callConnectedController.stream;

  final _peerLeftController = StreamController<String>.broadcast();
  Stream<String> get onPeerLeftRoom => _peerLeftController.stream;

  final _roomUsersController = StreamController<Map<String, String>>.broadcast();
  Stream<Map<String, String>> get onRoomUsersChanged =>
      _roomUsersController.stream;

  String? _currentUserId;

  final List<String> _remoteStreams = [];
  List<String> get remoteStreams => List.unmodifiable(_remoteStreams);

  Future<T> _serialized<T>(Future<T> Function() fn) {
    final completer = Completer<T>();
    _opChain = _opChain.then((_) async {
      try {
        final res = await fn();
        if (!completer.isCompleted) completer.complete(res);
      } catch (e, st) {
        if (!completer.isCompleted) completer.completeError(e, st);
      }
    });
    return completer.future;
  }

  /// Request microphone & camera permissions
  Future<bool> requestPermissions({required bool isVideo}) async {
    final micStatus = await Permission.microphone.request();
    if (!micStatus.isGranted) {
      debugPrint('⚠️ [ZEGO] Microphone permission not granted: $micStatus');
      return false;
    }

    if (isVideo) {
      final camStatus = await Permission.camera.request();
      if (!camStatus.isGranted) {
        debugPrint('⚠️ [ZEGO] Camera permission not granted: $camStatus');
        return false;
      }
    }

    return true;
  }

  /// Initialize Zego Express Engine (destroying any stale previous instance first)
  Future<bool> initializeEngine({bool isVideo = false}) {
    return _serialized(() async {
      if (_isInitialized && _engineIsVideo == isVideo && !_isLoggedIn) {
        return true;
      }
      if (_isInitialized) {
        await _internalDestroy();
      }

      try {
        final profile = ZegoEngineProfile(
          appId,
          isVideo
              ? ZegoScenario.StandardVideoCall
              : ZegoScenario.StandardVoiceCall,
          appSign: appSign,
          enablePlatformView: true,
        );

        await ZegoExpressEngine.createEngineWithProfile(profile);
        await ZegoExpressEngine.instance.setAudioConfig(
          ZegoAudioConfig.preset(ZegoAudioConfigPreset.HighQuality),
        );
        await ZegoExpressEngine.instance.enableAEC(true);
        await ZegoExpressEngine.instance.enableHeadphoneAEC(true);
        await ZegoExpressEngine.instance.enableAGC(true);
        await ZegoExpressEngine.instance.enableANS(true);
        await ZegoExpressEngine.instance.enableSpeechEnhance(true, 8);
        await ZegoExpressEngine.instance.enableAudioCaptureDevice(true);
        await ZegoExpressEngine.instance.setAudioDeviceMode(
          ZegoAudioDeviceMode.Communication,
        );
        if (isVideo) {
          await ZegoExpressEngine.instance.setVideoConfig(
            ZegoVideoConfig.preset(ZegoVideoConfigPreset.Preset720P),
          );
          await ZegoExpressEngine.instance.setVideoMirrorMode(
            ZegoVideoMirrorMode.OnlyPreviewMirror,
          );
        }
        _registerEventCallbacks();
        _isInitialized = true;
        _engineIsVideo = isVideo;
        _useFront = true;
        _isMuted = false;
        _isCameraOff = !isVideo;
        _isSpeaker = true;
        debugPrint('⚡ [ZEGO] Engine initialized successfully (isVideo=$isVideo, platformView=true)');
        return true;
      } catch (e) {
        debugPrint('⚠️ [ZEGO] Engine initialization failed: $e');
        _isInitialized = false;
        return false;
      }
    });
  }

  void _registerEventCallbacks() {
    ZegoExpressEngine.onRoomStateUpdate = (
      String roomID,
      ZegoRoomState state,
      int errorCode,
      Map<String, dynamic> extendedData,
    ) {
      debugPrint(
        '⚡ [ZEGO] Room state: roomID=$roomID, state=$state, errorCode=$errorCode',
      );
      if (state == ZegoRoomState.Connected) {
        _hasConnectedStream = true;
        _callConnectedController.add(true);
      } else if (state == ZegoRoomState.Connecting && _hasConnectedStream) {
        _reconnectCount++;
      }
    };

    ZegoExpressEngine.onPublisherQualityUpdate = (
      String streamID,
      ZegoPublishStreamQuality quality,
    ) {
      _lastRttMs = quality.rtt;
      _lastPacketLossPct = double.parse(quality.packetLostRate.toStringAsFixed(2));
      _lastAudioKbps = double.parse(quality.audioKBPS.toStringAsFixed(1));
      if (quality.videoKBPS > 0) {
        _lastVideoKbps = double.parse(quality.videoKBPS.toStringAsFixed(1));
        _lastVideoFps = double.parse(quality.videoSendFPS.toStringAsFixed(1));
      }
    };

    ZegoExpressEngine.onPlayerQualityUpdate = (
      String streamID,
      ZegoPlayStreamQuality quality,
    ) {
      _lastRttMs ??= quality.rtt;
      _lastPacketLossPct ??= double.parse(quality.packetLostRate.toStringAsFixed(2));
      if (quality.audioKBPS > 0) {
        _lastAudioKbps = double.parse(quality.audioKBPS.toStringAsFixed(1));
      }
      if (quality.videoKBPS > 0) {
        _lastVideoKbps = double.parse(quality.videoKBPS.toStringAsFixed(1));
        _lastVideoFps = double.parse(quality.videoRecvFPS.toStringAsFixed(1));
      }
    };

    ZegoExpressEngine.onNetworkQuality = (
      String userID,
      ZegoStreamQualityLevel upstreamQuality,
      ZegoStreamQualityLevel downstreamQuality,
    ) {
      _lastNetworkQuality = downstreamQuality.name;
    };

    ZegoExpressEngine.onRoomStreamUpdate = (
      String roomID,
      ZegoUpdateType updateType,
      List<ZegoStream> streamList,
      Map<String, dynamic> extendedData,
    ) {
      debugPrint(
        '⚡ [ZEGO] Stream update: roomID=$roomID, type=$updateType, streams=${streamList.map((s) => s.streamID).join(",")}',
      );
      if (updateType == ZegoUpdateType.Add) {
        for (final stream in streamList) {
          final uid = stream.user.userID;
          final uname = stream.user.userName;
          if (uid.isNotEmpty) {
            _streamUserIds[stream.streamID] = uid;
            if (uname.isNotEmpty) {
              _streamUserNames[stream.streamID] = uname;
              _roomUsers[uid] = uname;
            } else {
              _roomUsers.putIfAbsent(uid, () => '');
            }
          }
          if (!_remoteStreams.contains(stream.streamID)) {
            _remoteStreams.add(stream.streamID);
          }
        }
        _roomUsersController.add(Map.unmodifiable(_roomUsers));
      } else if (updateType == ZegoUpdateType.Delete) {
        for (final stream in streamList) {
          _remoteStreams.remove(stream.streamID);
          _streamUserIds.remove(stream.streamID);
          _streamUserNames.remove(stream.streamID);
          stopPlayingRemoteStream(stream.streamID);
        }
      }
      _remoteStreamsController.add(List.from(_remoteStreams));
    };

    ZegoExpressEngine.onRoomUserUpdate = (
      String roomID,
      ZegoUpdateType updateType,
      List<ZegoUser> userList,
    ) {
      debugPrint(
        '⚡ [ZEGO] User update: roomID=$roomID, type=$updateType, users=${userList.map((u) => u.userID).join(",")}',
      );
      if (roomID == _currentRoomId) {
        if (updateType == ZegoUpdateType.Add) {
          for (final u in userList) {
            if (u.userID.isNotEmpty) {
              _roomUsers[u.userID] = u.userName;
            }
          }
          _roomUsersController.add(Map.unmodifiable(_roomUsers));
        } else if (updateType == ZegoUpdateType.Delete) {
          for (final u in userList) {
            _roomUsers.remove(u.userID);
          }
          _roomUsersController.add(Map.unmodifiable(_roomUsers));
          if (userList.any((u) => u.userID != _currentUserId)) {
            _peerLeftController.add(roomID);
          }
        }
      }
    };

    ZegoExpressEngine.onPlayerStateUpdate = (
      String streamID,
      ZegoPlayerState state,
      int errorCode,
      Map<String, dynamic> extendedData,
    ) {
      debugPrint(
        '⚡ [ZEGO] Player state: stream=$streamID, state=$state, errorCode=$errorCode',
      );
    };

    ZegoExpressEngine.onPublisherStateUpdate = (
      String streamID,
      ZegoPublisherState state,
      int errorCode,
      Map<String, dynamic> extendedData,
    ) {
      debugPrint(
        '⚡ [ZEGO] Publisher state: stream=$streamID, state=$state, errorCode=$errorCode',
      );
    };

    ZegoExpressEngine.onRemoteCameraStateUpdate = (
      String streamID,
      ZegoRemoteDeviceState state,
    ) {
      final isOn = state.name == 'Open';
      _remoteCameraStates[streamID] = isOn;
      debugPrint('📷 [ZEGO] Remote camera state: stream=$streamID, state=$state ($isOn)');
      _remoteDeviceController.add(null);
    };

    ZegoExpressEngine.onRemoteMicStateUpdate = (
      String streamID,
      ZegoRemoteDeviceState state,
    ) {
      final isOn = state.name == 'Open';
      _remoteMicStates[streamID] = isOn;
      debugPrint('🎙️ [ZEGO] Remote mic state: stream=$streamID, state=$state ($isOn)');
      _remoteDeviceController.add(null);
    };
  }

  /// Join Room and publish local audio/video stream
  Future<bool> loginRoom({
    required String roomId,
    required String userId,
    required String userName,
    String? token,
    bool isVideo = false,
  }) {
    return _serialized(() async {
      if (!_isInitialized) return false;
      try {
        // Ensure any stale previous room login is cleared before joining a new room
        if (_isLoggedIn || (_currentRoomId != null && _currentRoomId!.isNotEmpty)) {
          try {
            await ZegoExpressEngine.instance.stopPublishingStream();
          } catch (_) {}
          try {
            await ZegoExpressEngine.instance.logoutRoom(_currentRoomId);
          } catch (_) {}
          _isLoggedIn = false;
          _currentRoomId = null;
        }

        _remoteStreams.clear();
        _roomUsers.clear();
        _streamUserIds.clear();
        _streamUserNames.clear();
        _resetQualityMetrics();
        _isMuted = false;
        _isCameraOff = !isVideo;
        _currentRoomId = roomId;
        _currentUserId = userId;

        final user = ZegoUser(userId, userName.isEmpty ? 'User' : userName);
        final config = ZegoRoomConfig(0, true, token ?? '');

        var result = await ZegoExpressEngine.instance.loginRoom(
          roomId,
          user,
          config: config,
        );

        // If SDK still thought we were in a room (1002001), logout and retry cleanly
        if (result.errorCode == 1002001) {
          try {
            await ZegoExpressEngine.instance.logoutRoom();
          } catch (_) {}
          await Future.delayed(const Duration(milliseconds: 150));
          result = await ZegoExpressEngine.instance.loginRoom(
            roomId,
            user,
            config: config,
          );
        }

        // If token auth failed and appSign is configured, retry with empty token (AppSign mode)
        if (result.errorCode != 0 && (token != null && token.isNotEmpty)) {
          debugPrint(
            '⚠️ [ZEGO] loginRoom with token failed (${result.errorCode}), retrying with AppSign...',
          );
          result = await ZegoExpressEngine.instance.loginRoom(
            roomId,
            user,
            config: ZegoRoomConfig(0, true, ''),
          );
        }

        _lastLoginErrorCode = result.errorCode;
        if (result.errorCode != 0) {
          debugPrint('⚠️ [ZEGO] loginRoom failed: errorCode=${result.errorCode}');
          _isLoggedIn = false;
          _currentRoomId = null;
          return false;
        }

        _isLoggedIn = true;
        debugPrint('⚡ [ZEGO] Logged into room: $roomId as $userId');

        await ZegoExpressEngine.instance.enableCamera(isVideo);
        await ZegoExpressEngine.instance.mutePublishStreamVideo(!isVideo);
        if (isVideo) {
          await ZegoExpressEngine.instance.useFrontCamera(_useFront);
          if (_localPreviewViewId != null) {
            await ZegoExpressEngine.instance.startPreview(
              canvas: ZegoCanvas(
                _localPreviewViewId!,
                viewMode: ZegoViewMode.AspectFill,
              ),
            );
          }
        }

        final safeUser = userId.replaceAll(RegExp(r'[^a-zA-Z0-9_]'), '');
        final safeRoom = roomId.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
        final streamId = 's_${safeRoom}_$safeUser';
        await ZegoExpressEngine.instance.startPublishingStream(streamId);
        await ZegoExpressEngine.instance.enableAudioCaptureDevice(true);
        await ZegoExpressEngine.instance.muteMicrophone(false);
        await ZegoExpressEngine.instance.mutePublishStreamAudio(false);
        await ZegoExpressEngine.instance.muteAllPlayStreamAudio(false);
        await ZegoExpressEngine.instance.setCaptureVolume(200);
        await ZegoExpressEngine.instance.setAudioRouteToSpeaker(_isSpeaker);
        try {
          await _audioRouteChannel.invokeMethod('setSpeakerphone', {'enable': _isSpeaker});
        } catch (_) {}
        debugPrint('⚡ [ZEGO] Publishing stream: $streamId (video=$isVideo)');

        return true;
      } catch (e) {
        debugPrint('⚠️ [ZEGO] Error logging into room: $e');
        _isLoggedIn = false;
        return false;
      }
    });
  }

  /// Create local camera preview widget for video calls
  Future<Widget?> createLocalPreviewView() async {
    if (!_isInitialized) return null;
    try {
      if (_localPreviewViewId != null) {
        try {
          await ZegoExpressEngine.instance.stopPreview();
          await ZegoExpressEngine.instance.destroyCanvasView(_localPreviewViewId!);
        } catch (_) {}
        _localPreviewViewId = null;
      }
      await ZegoExpressEngine.instance.enableCamera(true);
      await ZegoExpressEngine.instance.useFrontCamera(_useFront);

      final widget = await ZegoExpressEngine.instance.createCanvasView((viewId) {
        _localPreviewViewId = viewId;
        final canvas = ZegoCanvas(viewId, viewMode: ZegoViewMode.AspectFill);
        ZegoExpressEngine.instance.enableCamera(!_isCameraOff);
        ZegoExpressEngine.instance.startPreview(canvas: canvas);
        debugPrint('📷 [ZEGO] Local preview started on viewId=$viewId');
      });
      if (widget == null) return null;
      return SizedBox.expand(child: widget);
    } catch (e) {
      debugPrint('⚠️ [ZEGO] Error creating local preview view: $e');
      return null;
    }
  }

  /// Play remote stream and return rendering widget
  Future<Widget?> createRemoteVideoView(String streamId) async {
    if (!_isInitialized) return null;
    try {
      final prevViewId = _remoteViewIds.remove(streamId);
      if (prevViewId != null) {
        try {
          await ZegoExpressEngine.instance.destroyCanvasView(prevViewId);
        } catch (_) {}
      }

      final widget = await ZegoExpressEngine.instance.createCanvasView((viewId) {
        _remoteViewIds[streamId] = viewId;
        final canvas = ZegoCanvas(viewId, viewMode: ZegoViewMode.AspectFill);
        ZegoExpressEngine.instance.muteAllPlayStreamAudio(false);
        ZegoExpressEngine.instance.startPlayingStream(streamId, canvas: canvas);
        ZegoExpressEngine.instance.mutePlayStreamAudio(streamId, false);
        ZegoExpressEngine.instance.setPlayVolume(streamId, 200);
        ZegoExpressEngine.instance.setAudioRouteToSpeaker(_isSpeaker);
        debugPrint('📺 [ZEGO] Playing remote stream=$streamId on viewId=$viewId');
      });
      if (widget == null) return null;
      return SizedBox.expand(child: widget);
    } catch (e) {
      debugPrint('⚠️ [ZEGO] Error creating remote video view for $streamId: $e');
      return null;
    }
  }

  /// Play remote audio stream for voice calls
  Future<void> startPlayingAudioStream(String streamId) async {
    if (!_isInitialized) return;
    try {
      await ZegoExpressEngine.instance.muteAllPlayStreamAudio(false);
      await ZegoExpressEngine.instance.startPlayingStream(streamId);
      await ZegoExpressEngine.instance.mutePlayStreamAudio(streamId, false);
      await ZegoExpressEngine.instance.setPlayVolume(streamId, 200);
      await ZegoExpressEngine.instance.setAudioRouteToSpeaker(_isSpeaker);
      try {
        await _audioRouteChannel.invokeMethod('setSpeakerphone', {'enable': _isSpeaker});
      } catch (_) {}
      debugPrint('⚡ [ZEGO] Playing remote audio stream: $streamId (vol=200)');
    } catch (e) {
      debugPrint('⚠️ [ZEGO] Error playing audio stream for $streamId: $e');
    }
  }

  /// Stop playing a specific remote stream
  Future<void> stopPlayingRemoteStream(String streamId) async {
    if (!_isInitialized) return;
    try {
      await ZegoExpressEngine.instance.stopPlayingStream(streamId);
      final viewId = _remoteViewIds.remove(streamId);
      if (viewId != null) {
        await ZegoExpressEngine.instance.destroyCanvasView(viewId);
      }
    } catch (e) {
      debugPrint('⚠️ [ZEGO] Error stopping stream $streamId: $e');
    }
  }

  /// Mute / Unmute Microphone
  Future<void> setMicrophoneMute(bool muted) async {
    try {
      await ZegoExpressEngine.instance.muteMicrophone(muted);
      await ZegoExpressEngine.instance.mutePublishStreamAudio(muted);
      _isMuted = muted;
      debugPrint('🎙️ [ZEGO] Microphone mute toggled: $_isMuted');
    } catch (e) {
      debugPrint('⚠️ [ZEGO] Error muting microphone: $e');
    }
  }

  /// Turn Camera On / Off
  Future<void> setCameraEnabled(bool enabled) async {
    try {
      _isCameraOff = !enabled;
      await ZegoExpressEngine.instance.enableCamera(enabled);
      await ZegoExpressEngine.instance.mutePublishStreamVideo(!enabled);
      if (enabled && _localPreviewViewId != null) {
        await ZegoExpressEngine.instance.startPreview(
          canvas: ZegoCanvas(
            _localPreviewViewId!,
            viewMode: ZegoViewMode.AspectFill,
          ),
        );
      } else if (!enabled) {
        await ZegoExpressEngine.instance.stopPreview();
      }
      debugPrint('📷 [ZEGO] Camera enabled: $enabled');
    } catch (e) {
      debugPrint('⚠️ [ZEGO] Error toggling camera: $e');
    }
  }

  /// Flip Front / Back Camera
  Future<void> switchCamera() async {
    try {
      _useFront = !_useFront;
      await ZegoExpressEngine.instance.useFrontCamera(_useFront);
      debugPrint('🔄 [ZEGO] Camera flipped: useFront=$_useFront');
    } catch (e) {
      debugPrint('⚠️ [ZEGO] Error switching camera: $e');
    }
  }

  /// Speakerphone ON / OFF
  Future<void> setSpeakerphone(bool enable) async {
    try {
      await ZegoExpressEngine.instance.setAudioRouteToSpeaker(enable);
      try {
        await _audioRouteChannel.invokeMethod('setSpeakerphone', {'enable': enable});
      } catch (_) {}
      _isSpeaker = enable;
      debugPrint('🔊 [ZEGO] Speakerphone set to: $_isSpeaker');
    } catch (e) {
      debugPrint('⚠️ [ZEGO] Error toggling speakerphone: $e');
    }
  }

  Future<void> _internalDestroy([String? roomId]) async {
    final targetRoom = roomId ?? _currentRoomId;
    _isLoggedIn = false;
    _currentRoomId = null;
    _remoteStreams.clear();
    _roomUsers.clear();
    _streamUserIds.clear();
    _streamUserNames.clear();
    _remoteCameraStates.clear();
    _remoteMicStates.clear();
    _remoteStreamsController.add([]);
    _roomUsersController.add({});

    if (_isInitialized) {
      try {
        await ZegoExpressEngine.instance.stopPublishingStream();
      } catch (_) {}
      try {
        await ZegoExpressEngine.instance.stopPreview();
      } catch (_) {}
      try {
        if (_localPreviewViewId != null) {
          await ZegoExpressEngine.instance.destroyCanvasView(_localPreviewViewId!);
          _localPreviewViewId = null;
        }
      } catch (_) {}
      for (final viewId in _remoteViewIds.values.toList()) {
        try {
          await ZegoExpressEngine.instance.destroyCanvasView(viewId);
        } catch (_) {}
      }
      _remoteViewIds.clear();

      if (targetRoom != null && targetRoom.isNotEmpty) {
        try {
          await ZegoExpressEngine.instance.logoutRoom(targetRoom);
        } catch (_) {}
      }
      try {
        await ZegoExpressEngine.destroyEngine();
      } catch (_) {}
      try {
        await _audioRouteChannel.invokeMethod('resetAudioRoute');
      } catch (_) {}
      _isInitialized = false;
      debugPrint('🏳️ [ZEGO] Engine destroyed cleanly');
    }
  }

  /// Leave Room, stop streams, and cleanly destroy engine (serialized & idempotent)
  Future<void> leaveRoomAndDestroy([String? roomId]) {
    return _serialized(() async {
      if (!_isInitialized && !_isLoggedIn) return;
      if (roomId != null && _currentRoomId != null && roomId != _currentRoomId) {
        return;
      }
      await _internalDestroy(roomId);
    });
  }
}
