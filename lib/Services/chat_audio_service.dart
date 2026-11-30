import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:qapp/Utills/app_constants.dart';
import 'package:qapp/Utills/token_storage.dart';

class ChatAudioService extends ChangeNotifier {
  ChatAudioService._() {
    _channel.setMethodCallHandler(_handleNativeCall);
  }

  static final ChatAudioService instance = ChatAudioService._();
  static const _channel = MethodChannel('qapp/audio');

  String? _currentPath;
  String? _loadingPath;
  bool _isPlaying = false;
  int _positionMs = 0;
  int _durationMs = 0;
  Timer? _poller;

  String? get currentPath => _currentPath;
  bool get isPlaying => _isPlaying;
  int get positionMs => _positionMs;
  int get durationMs => _durationMs;
  int get currentPosition => _positionMs;
  int get totalDuration => _durationMs;

  bool isLoadingPath(String? path) => path != null && _loadingPath == path;

  bool isCurrentPlaying(String? path) {
    if (path == null || _currentPath == null) return false;
    return _currentPath == path && _isPlaying;
  }

  bool isCurrent(String? path) {
    if (path == null || _currentPath == null) return false;
    return _currentPath == path;
  }

  Future<void> _handleNativeCall(MethodCall call) async {
    if (call.method == 'onAudioPrepared') {
      _isPlaying = true;
      final dur = call.arguments?['duration'];
      if (dur is int && dur > 0) {
        _durationMs = dur;
      }
      _startPoller();
      notifyListeners();
    } else if (call.method == 'onAudioComplete') {
      _isPlaying = false;
      _positionMs = 0;
      _stopPoller();
      notifyListeners();
    } else if (call.method == 'onAudioError') {
      _isPlaying = false;
      _stopPoller();
      notifyListeners();
    }
  }

  String _normalizeUrl(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return '';
    if (trimmed.startsWith('/uploads/') || trimmed.startsWith('uploads/')) {
      final base = AppConstants.baseUrl.replaceAll(RegExp(r'/+$'), '');
      final path = trimmed.startsWith('/') ? trimmed : '/$trimmed';
      return '$base$path';
    }
    return trimmed;
  }

  Future<String> _resolvePlayablePath(String pathOrUrl) async {
    final normalized = _normalizeUrl(pathOrUrl);
    if (!normalized.startsWith('http://') && !normalized.startsWith('https://')) {
      return normalized;
    }
    final uri = Uri.parse(normalized);
    final rawName = uri.pathSegments.isNotEmpty ? uri.pathSegments.last : 'voice.m4a';
    final safeName = rawName.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
    final cachedFile = File('${Directory.systemTemp.path}/qapp_audio_$safeName');
    if (await cachedFile.exists() && await cachedFile.length() > 0) {
      return cachedFile.path;
    }
    final token = await TokenStorage.getAccessToken();
    final headers = <String, String>{};
    if (token != null && token.isNotEmpty) {
      headers['Authorization'] = token.startsWith('Bearer ') ? token : 'Bearer $token';
    }
    final resp = await http.get(uri, headers: headers).timeout(const Duration(seconds: 25));
    if (resp.statusCode >= 200 && resp.statusCode < 300 && resp.bodyBytes.isNotEmpty) {
      await cachedFile.writeAsBytes(resp.bodyBytes, flush: true);
      return cachedFile.path;
    }
    return normalized;
  }

  Future<void> play(String pathOrUrl) async {
    if (pathOrUrl.isEmpty) return;

    if (_currentPath == pathOrUrl && _isPlaying) {
      await pause();
      return;
    }

    if (_currentPath != pathOrUrl) {
      await stop();
      _currentPath = pathOrUrl;
      _positionMs = 0;
      _durationMs = 0;
    }

    try {
      _loadingPath = pathOrUrl;
      notifyListeners();
      final playable = await _resolvePlayablePath(pathOrUrl);
      _loadingPath = null;
      if (_currentPath != pathOrUrl) return;

      if (Platform.isAndroid) {
        final res = await _channel.invokeMethod<Map>('play', {'path': playable});
        _isPlaying = true;
        if (res != null && res['duration'] is int) {
          _durationMs = res['duration'] as int;
        }
      } else {
        // Desktop / Mock fallback
        _isPlaying = true;
        _durationMs = 15000;
      }
      _startPoller();
      notifyListeners();
    } catch (e) {
      debugPrint('⚡ [AUDIO PLAYER] Error playing: $e');
      _loadingPath = null;
      _isPlaying = false;
      _stopPoller();
      notifyListeners();
    }
  }

  Future<void> pause() async {
    try {
      if (Platform.isAndroid) {
        await _channel.invokeMethod('pause');
      }
    } catch (_) {}
    _isPlaying = false;
    _stopPoller();
    notifyListeners();
  }

  Future<void> stop() async {
    try {
      if (Platform.isAndroid) {
        await _channel.invokeMethod('stop_play');
      }
    } catch (_) {}
    _isPlaying = false;
    _currentPath = null;
    _positionMs = 0;
    _durationMs = 0;
    _stopPoller();
    notifyListeners();
  }

  Future<void> seek(int positionMs) async {
    _positionMs = positionMs;
    notifyListeners();
    try {
      if (Platform.isAndroid) {
        await _channel.invokeMethod('seek', {'position': positionMs});
      }
    } catch (_) {}
  }

  void _startPoller() {
    _poller?.cancel();
    _poller = Timer.periodic(const Duration(milliseconds: 300), (_) async {
      if (!_isPlaying) {
        _stopPoller();
        return;
      }

      if (Platform.isAndroid) {
        try {
          final res = await _channel.invokeMethod<Map>('status');
          if (res != null) {
            _isPlaying = res['isPlaying'] == true;
            _positionMs = res['position'] as int? ?? _positionMs;
            final dur = res['duration'] as int? ?? 0;
            if (dur > 0) _durationMs = dur;
            notifyListeners();
            if (!_isPlaying) _stopPoller();
          }
        } catch (_) {}
      } else {
        _positionMs += 300;
        if (_positionMs >= _durationMs) {
          _isPlaying = false;
          _positionMs = 0;
          _stopPoller();
        }
        notifyListeners();
      }
    });
  }

  void _stopPoller() {
    _poller?.cancel();
    _poller = null;
  }

  @override
  void dispose() {
    _stopPoller();
    super.dispose();
  }
}
