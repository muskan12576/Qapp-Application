import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:qapp/Services/api_service.dart';
import 'package:qapp/Utills/app_constants.dart';
import 'package:qapp/Utills/token_storage.dart';
import 'package:qapp/Views/CallModule/widgets/call_feedback_sheet.dart';
import 'package:qapp/main.dart';

class CallFeedbackConfig {
  final bool feedbackEnabled;
  final bool voiceFeedbackEnabled;
  final bool videoFeedbackEnabled;
  final int minConnectedDurationSec;
  final bool commentsEnabled;
  final bool mandatoryRating;
  final bool mandatoryIssuesLowRating;
  final int pendingExpiryHours;
  final String popupFrequency;

  const CallFeedbackConfig({
    this.feedbackEnabled = true,
    this.voiceFeedbackEnabled = true,
    this.videoFeedbackEnabled = true,
    this.minConnectedDurationSec = 1,
    this.commentsEnabled = true,
    this.mandatoryRating = true,
    this.mandatoryIssuesLowRating = true,
    this.pendingExpiryHours = 24,
    this.popupFrequency = 'every_call',
  });

  factory CallFeedbackConfig.fromJson(Map<String, dynamic> j) => CallFeedbackConfig(
        feedbackEnabled: j['feedbackEnabled'] != false,
        voiceFeedbackEnabled: j['voiceFeedbackEnabled'] != false,
        videoFeedbackEnabled: j['videoFeedbackEnabled'] != false,
        minConnectedDurationSec: (j['minConnectedDurationSec'] as num?)?.toInt() ?? 1,
        commentsEnabled: j['commentsEnabled'] != false,
        mandatoryRating: j['mandatoryRating'] != false,
        mandatoryIssuesLowRating: j['mandatoryIssuesLowRating'] != false,
        pendingExpiryHours: (j['pendingExpiryHours'] as num?)?.toInt() ?? 24,
        popupFrequency: j['popupFrequency']?.toString() ?? 'every_call',
      );
}

class CallFeedbackService {
  CallFeedbackService._();
  static final CallFeedbackService instance = CallFeedbackService._();

  final ApiBaseService _api = ApiBaseService();
  final Set<String> _handledCallKeys = {};
  CallFeedbackConfig? _lastKnownConfig;
  bool _sheetOpen = false;
  bool _checkedStartupPending = false;

  BuildContext? _resolveModalContext() {
    final navState = GlobalVariable.navState.currentState;
    return navState?.overlay?.context ?? GlobalVariable.navState.currentContext;
  }

  Future<CallFeedbackConfig?> fetchConfig() async {
    try {
      final res = await _api.getRequest(AppConstants.callFeedbackConfigApi);
      if (res != null && res.statusCode == 200) {
        final decoded = jsonDecode(res.body);
        final raw = decoded['data']?['settings'];
        if (raw is Map) {
          final cfg = CallFeedbackConfig.fromJson(Map<String, dynamic>.from(raw));
          _lastKnownConfig = cfg;
          return cfg;
        }
      }
    } catch (e) {
      debugPrint('⚠️ [CallFeedbackService] fetchConfig failed: $e');
    }
    return null;
  }

  Future<Map<String, dynamic>?> fetchPending() async {
    try {
      final res = await _api.getRequest(AppConstants.callFeedbackPendingApi);
      if (res != null && res.statusCode == 200) {
        final decoded = jsonDecode(res.body);
        final data = decoded['data'] is Map ? Map<String, dynamic>.from(decoded['data']) : null;
        if (data?['settings'] is Map) {
          _lastKnownConfig = CallFeedbackConfig.fromJson(
            Map<String, dynamic>.from(data!['settings'] as Map),
          );
        }
        return data;
      }
    } catch (e) {
      debugPrint('⚠️ [CallFeedbackService] fetchPending failed: $e');
    }
    return null;
  }

  Future<List<Map<String, dynamic>>> fetchMyFeedback({int page = 1, int limit = 30}) async {
    final res = await _api.getRequest(
      AppConstants.callFeedbackMyApi,
      queryParams: {'page': '$page', 'limit': '$limit'},
    );
    if (res != null && res.statusCode == 200) {
      final decoded = jsonDecode(res.body);
      final list = decoded['data']?['items'] as List? ?? [];
      return list.map((e) => Map<String, dynamic>.from(e as Map)).toList();
    }
    return [];
  }

  Future<String?> submitFeedback({
    required String callId,
    required String callType,
    required int rating,
    required List<String> issueCategories,
    String? comment,
    Map<String, dynamic>? technicalMetadata,
    String? endedReason,
  }) async {
    try {
      final res = await _api.postRequest(AppConstants.callFeedbackSubmitApi, {
        'call_id': callId,
        'call_type': callType,
        'rating': rating,
        'issue_categories': issueCategories,
        if (comment != null && comment.trim().isNotEmpty) 'comment': comment.trim(),
        if (technicalMetadata != null) 'technical_metadata': technicalMetadata,
        if (endedReason != null) 'ended_reason': endedReason,
      });
      if (res != null && (res.statusCode == 200 || res.statusCode == 201)) {
        return null;
      }
      final body = res != null ? jsonDecode(res.body) : null;
      return body?['message']?.toString() ?? 'Could not submit feedback';
    } catch (e) {
      return e.toString().replaceFirst('Exception: ', '');
    }
  }

  Future<void> skipFeedback(String callId) async {
    try {
      await _api.postRequest(AppConstants.callFeedbackSkipApi, {'call_id': callId});
    } catch (_) {}
  }

  Future<void> markShown(String callId) async {
    try {
      await _api.postRequest(AppConstants.callFeedbackShownApi, {'call_id': callId});
    } catch (_) {}
  }

  /// Called AFTER call screen closes completely. Evaluates dynamic rules from backend.
  Future<void> onCallClosed({
    String? callId,
    String? roomId,
    required String callType, // 'voice' | 'video'
    required String contactName,
    String? contactPhoto,
    required int durationSec,
    required bool wasConnected,
    bool isGroup = false,
    String? endedReason,
    Map<String, dynamic>? technicalMetadata,
  }) async {
    final key = (callId != null && callId.isNotEmpty) ? callId : (roomId ?? '');
    debugPrint(
      '⭐ [CallFeedback] onCallClosed key=$key type=$callType dur=${durationSec}s connected=$wasConnected reason=$endedReason',
    );
    if (key.isEmpty || !wasConnected) {
      debugPrint('⭐ [CallFeedback] Skipping: empty key or call was not connected');
      return;
    }
    if (_handledCallKeys.contains(key) || _sheetOpen) {
      debugPrint('⭐ [CallFeedback] Skipping: already handled or sheet open');
      return;
    }
    if (!TokenStorage.instance.isLoggedIn) {
      await TokenStorage.instance.load();
    }
    if (!TokenStorage.instance.isLoggedIn) {
      debugPrint('⭐ [CallFeedback] Skipping: user not logged in');
      return;
    }

    // Wait briefly so calling screen pop transition finishes smoothly
    await Future.delayed(const Duration(milliseconds: 350));

    Map<String, dynamic>? pendingData;
    try {
      pendingData = await fetchPending().timeout(const Duration(milliseconds: 2500));
    } catch (_) {
      pendingData = null;
    }

    CallFeedbackConfig cfg;
    if (pendingData != null && pendingData['settings'] is Map) {
      cfg = CallFeedbackConfig.fromJson(
        Map<String, dynamic>.from(pendingData['settings'] as Map),
      );
    } else {
      try {
        cfg = await fetchConfig().timeout(const Duration(milliseconds: 2000)) ??
            _lastKnownConfig ??
            const CallFeedbackConfig(minConnectedDurationSec: 1);
      } catch (_) {
        cfg = _lastKnownConfig ?? const CallFeedbackConfig(minConnectedDurationSec: 1);
      }
    }

    if (!cfg.feedbackEnabled) {
      debugPrint('⭐ [CallFeedback] Disabled in config');
      return;
    }
    if (callType == 'voice' && !cfg.voiceFeedbackEnabled) return;
    if (callType == 'video' && !cfg.videoFeedbackEnabled) return;
    if (durationSec < cfg.minConnectedDurationSec) {
      debugPrint(
        '⭐ [CallFeedback] Skipping short call: ${durationSec}s < min ${cfg.minConnectedDurationSec}s',
      );
      return;
    }

    if (pendingData != null && cfg.popupFrequency != 'every_call') {
      final pendingList = (pendingData['pending'] as List? ?? []);
      final isInPending = pendingList.any(
        (p) =>
            p is Map &&
            (p['callId']?.toString() == callId ||
                p['roomId']?.toString() == roomId),
      );
      if (!isInPending) {
        debugPrint('⭐ [CallFeedback] Frequency rule skipped ($key)');
        return;
      }
    }

    BuildContext? ctx = _resolveModalContext();
    if (ctx == null || !ctx.mounted) {
      await Future.delayed(const Duration(milliseconds: 300));
      ctx = _resolveModalContext();
    }
    if (ctx == null || !ctx.mounted) {
      debugPrint('⚠️ [CallFeedback] No valid Navigator overlay context to show sheet');
      return;
    }

    _handledCallKeys.add(key);

    final meta = <String, dynamic>{
      if (technicalMetadata != null) ...technicalMetadata,
      'isGroup': isGroup,
      'platform': Platform.operatingSystem,
      if (endedReason != null) 'endedReason': endedReason,
    };

    await _showSheet(
      context: ctx,
      callId: key,
      callType: callType,
      contactName: contactName,
      contactPhoto: contactPhoto,
      durationSec: durationSec,
      config: cfg,
      endedReason: endedReason,
      technicalMetadata: meta,
    );
  }

  /// Checks pending eligible call feedback when app restarts or returns home.
  Future<void> checkPendingAfterStartup() async {
    if (_checkedStartupPending || _sheetOpen) return;
    _checkedStartupPending = true;
    if (!TokenStorage.instance.isLoggedIn) {
      await TokenStorage.instance.load();
    }
    if (!TokenStorage.instance.isLoggedIn) return;

    await Future.delayed(const Duration(milliseconds: 1400));
    final data = await fetchPending();
    if (data == null) return;

    final rawCfg = data['settings'];
    final cfg = rawCfg is Map
        ? CallFeedbackConfig.fromJson(Map<String, dynamic>.from(rawCfg))
        : const CallFeedbackConfig();
    if (!cfg.feedbackEnabled) return;

    final pendingList = data['pending'] as List? ?? [];
    if (pendingList.isEmpty) return;

    final item = Map<String, dynamic>.from(pendingList.first as Map);
    final callId = item['callId']?.toString() ?? '';
    if (callId.isEmpty || _handledCallKeys.contains(callId)) return;

    final ctx = _resolveModalContext();
    if (ctx == null || !ctx.mounted) return;
    _handledCallKeys.add(callId);

    await _showSheet(
      context: ctx,
      callId: callId,
      callType: item['callType']?.toString() ?? 'voice',
      contactName: item['contactName']?.toString() ?? 'Qapp User',
      contactPhoto: item['contactPhoto']?.toString(),
      durationSec: (item['durationSec'] as num?)?.toInt() ?? 0,
      config: cfg,
      endedReason: item['endedReason']?.toString(),
    );
  }

  Future<void> _showSheet({
    required BuildContext context,
    required String callId,
    required String callType,
    required String contactName,
    String? contactPhoto,
    required int durationSec,
    required CallFeedbackConfig config,
    String? endedReason,
    Map<String, dynamic>? technicalMetadata,
  }) async {
    if (_sheetOpen) return;
    _sheetOpen = true;
    markShown(callId);
    try {
      await showModalBottomSheet<void>(
        context: context,
        useRootNavigator: true,
        isScrollControlled: true,
        isDismissible: false,
        enableDrag: false,
        backgroundColor: Colors.transparent,
        builder: (sheetCtx) => CallFeedbackSheet(
          callId: callId,
          callType: callType,
          contactName: contactName,
          contactPhoto: contactPhoto,
          durationSec: durationSec,
          config: config,
          endedReason: endedReason,
          technicalMetadata: technicalMetadata,
        ),
      );
    } catch (e, st) {
      debugPrint('⚠️ [CallFeedback] showModalBottomSheet error: $e\n$st');
    } finally {
      _sheetOpen = false;
    }
  }
}
