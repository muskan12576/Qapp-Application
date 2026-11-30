import 'dart:async';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:qapp/Utills/app_constants.dart';

/// Tracks both device network connectivity and actual backend server reachability
/// without interrupting the user with blocking popup dialogs.
class NetworkMonitorService extends ChangeNotifier {
  NetworkMonitorService._();
  static final NetworkMonitorService instance = NetworkMonitorService._();

  bool _initialized = false;
  bool _hasDeviceNetwork = true;
  bool _isServerReachable = true;
  bool _checking = false;
  DateTime? _lastCheckAt;
  StreamSubscription<List<ConnectivityResult>>? _connSub;

  final _backOnlineCtrl = StreamController<void>.broadcast();
  Stream<void> get onBackOnline => _backOnlineCtrl.stream;

  bool get hasDeviceNetwork => _hasDeviceNetwork;
  bool get isServerReachable => _isServerReachable;
  bool get isOffline => !_hasDeviceNetwork || !_isServerReachable;
  bool get isChecking => _checking;

  Future<void> initialize() async {
    if (_initialized) return;
    _initialized = true;

    _connSub = Connectivity().onConnectivityChanged.listen((results) {
      final hasNet = !results.contains(ConnectivityResult.none);
      if (hasNet != _hasDeviceNetwork) {
        _hasDeviceNetwork = hasNet;
        if (!hasNet) {
          _isServerReachable = false;
          notifyListeners();
        } else {
          checkReachability(force: true);
        }
      }
    });

    await checkReachability(force: true);
  }

  Future<bool> checkReachability({bool force = false}) async {
    final now = DateTime.now();
    if (!force &&
        _lastCheckAt != null &&
        now.difference(_lastCheckAt!).inSeconds < 4) {
      return !isOffline;
    }
    if (_checking) return !isOffline;

    _checking = true;
    _lastCheckAt = now;
    if (force) notifyListeners();

    final wasOffline = isOffline;
    try {
      final results = await Connectivity().checkConnectivity();
      _hasDeviceNetwork = !results.contains(ConnectivityResult.none);
      if (!_hasDeviceNetwork) {
        _isServerReachable = false;
        return false;
      }

      final base = AppConstants.baseUrl.replaceAll(RegExp(r'/+$'), '');
      final uri = Uri.parse('$base/api/v1/health');
      final res = await http.get(uri).timeout(const Duration(seconds: 4));
      _isServerReachable = res.statusCode >= 200 && res.statusCode < 500;
      if (wasOffline && !isOffline) {
        _backOnlineCtrl.add(null);
      }
      return !isOffline;
    } catch (_) {
      _isServerReachable = false;
      return false;
    } finally {
      _checking = false;
      notifyListeners();
    }
  }

  void reportRequestSuccess() {
    final wasOffline = isOffline;
    _hasDeviceNetwork = true;
    _isServerReachable = true;
    if (wasOffline) {
      notifyListeners();
      _backOnlineCtrl.add(null);
    }
  }

  void reportRequestNetworkFailure() {
    if (!_isServerReachable) return;
    _isServerReachable = false;
    notifyListeners();
  }

  @override
  void dispose() {
    _connSub?.cancel();
    _backOnlineCtrl.close();
    super.dispose();
  }
}
