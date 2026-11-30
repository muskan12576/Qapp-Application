import 'dart:convert';
import 'package:qapp/Model/base_view_model.dart';
import 'package:qapp/Services/api_service.dart';
import 'package:qapp/Utills/app_constants.dart';

class CallViewModel extends BaseViewModel {
  CallViewModel._();
  static final CallViewModel instance = CallViewModel._();

  final ApiBaseService _api = ApiBaseService();

  Future<Map<String, dynamic>?> initiateVoiceCall({
    required String recipientId,
    String? chatId,
  }) async {
    final payload = {'recipientId': recipientId};
    if (chatId != null) payload['chatId'] = chatId;
    final res = await _api.postRequest(AppConstants.voiceCallInitiateApi, payload);
    if (res != null && (res.statusCode == 200 || res.statusCode == 201)) {
      final json = jsonDecode(res.body);
      return Map<String, dynamic>.from(json['data'] ?? {});
    }
    return null;
  }

  Future<Map<String, dynamic>?> initiateVideoCall({
    required String recipientId,
    String? chatId,
  }) async {
    final payload = {'recipientId': recipientId};
    if (chatId != null) payload['chatId'] = chatId;
    final res = await _api.postRequest(AppConstants.videoCallInitiateApi, payload);
    if (res != null && (res.statusCode == 200 || res.statusCode == 201)) {
      final json = jsonDecode(res.body);
      return Map<String, dynamic>.from(json['data'] ?? {});
    }
    return null;
  }

  Future<Map<String, dynamic>?> initiateGroupCall({
    required List<String> recipientIds,
    String? chatId,
    String callType = 'video',
    String? groupName,
  }) async {
    final payload = <String, dynamic>{
      'recipientIds': recipientIds,
      'callType': callType,
    };
    if (chatId != null) payload['chatId'] = chatId;
    if (groupName != null) payload['groupName'] = groupName;
    final res = await _api.postRequest(AppConstants.groupCallInitiateApi, payload);
    if (res != null && (res.statusCode == 200 || res.statusCode == 201)) {
      final json = jsonDecode(res.body);
      final raw = Map<String, dynamic>.from(json['data'] ?? {});
      final nestedCall = raw['call'] is Map ? Map<String, dynamic>.from(raw['call']) : null;
      final callId = (raw['callId'] ?? raw['call_id'] ?? raw['id'] ?? nestedCall?['id'] ?? nestedCall?['_id'])?.toString();
      final roomId = (raw['roomId'] ??
              raw['room_id'] ??
              raw['channelName'] ??
              raw['channel'] ??
              nestedCall?['roomId'] ??
              nestedCall?['room_id'] ??
              nestedCall?['channelName'] ??
              callId)
          ?.toString();
      final token = (raw['token'] ?? raw['zegoToken'] ?? raw['rtcToken'] ?? nestedCall?['token'])?.toString();
      if (callId != null && callId.isNotEmpty) raw['callId'] = callId;
      if (roomId != null && roomId.isNotEmpty) raw['roomId'] = roomId;
      if (token != null && token.isNotEmpty) raw['token'] = token;
      return raw;
    }
    return null;
  }

  Future<Map<String, dynamic>?> getVoiceToken(String roomId) async {
    final res = await _api.postRequest(AppConstants.voiceCallTokenApi, {'roomId': roomId});
    if (res != null && res.statusCode == 200) {
      final json = jsonDecode(res.body);
      return Map<String, dynamic>.from(json['data'] ?? {});
    }
    return null;
  }

  Future<Map<String, dynamic>?> getVideoToken(String roomId) async {
    final res = await _api.postRequest(AppConstants.videoCallTokenApi, {'roomId': roomId});
    if (res != null && res.statusCode == 200) {
      final json = jsonDecode(res.body);
      return Map<String, dynamic>.from(json['data'] ?? {});
    }
    return null;
  }

  Future<void> acceptCall({
    required String callId,
    required String callerId,
    String? roomId,
  }) async {
    try {
      await _api.postRequest(AppConstants.voiceCallAcceptApi, {
        'callId': callId,
        'callerId': callerId,
        if (roomId != null) 'roomId': roomId,
      });
    } catch (_) {}
  }

  Future<void> rejectCall({
    required String callId,
    required String callerId,
    String? roomId,
  }) async {
    try {
      await _api.postRequest(AppConstants.voiceCallRejectApi, {
        'callId': callId,
        'callerId': callerId,
        if (roomId != null) 'roomId': roomId,
      });
    } catch (_) {}
  }

  Future<bool> endVoiceCall({
    required String callId,
    int durationSec = 0,
    String? recipientId,
    String? roomId,
    List<String>? targetIds,
    String? endedReason,
  }) async {
    final res = await _api.postRequest(AppConstants.voiceCallEndApi, {
      'callId': callId,
      'durationSec': durationSec,
      if (recipientId != null) 'recipientId': recipientId,
      if (roomId != null) 'roomId': roomId,
      if (targetIds != null) 'targetIds': targetIds,
      if (endedReason != null) 'endedReason': endedReason,
    });
    return res != null && res.statusCode == 200;
  }

  Future<bool> endVideoCall({
    required String callId,
    int durationSec = 0,
    String? recipientId,
    String? roomId,
    List<String>? targetIds,
    String? endedReason,
  }) async {
    final res = await _api.postRequest(AppConstants.videoCallEndApi, {
      'callId': callId,
      'durationSec': durationSec,
      if (recipientId != null) 'recipientId': recipientId,
      if (roomId != null) 'roomId': roomId,
      if (targetIds != null) 'targetIds': targetIds,
      if (endedReason != null) 'endedReason': endedReason,
    });
    return res != null && res.statusCode == 200;
  }

  Future<String?> getCallStatus(String callId) async {
    try {
      final res = await _api.getRequest(AppConstants.voiceCallStatusApi(callId));
      if (res != null && res.statusCode == 200) {
        final json = jsonDecode(res.body);
        return json['data']?['status']?.toString();
      }
    } catch (_) {}
    return null;
  }

  Future<Map<String, dynamic>?> getCallDetails(String callId) async {
    try {
      final res = await _api.getRequest(AppConstants.voiceCallStatusApi(callId));
      if (res != null && res.statusCode == 200) {
        final json = jsonDecode(res.body);
        final data = json['data'];
        if (data is Map) {
          return Map<String, dynamic>.from(data);
        }
      }
    } catch (_) {}
    return null;
  }

  Future<List<Map<String, dynamic>>> getCallHistory() async {
    final res = await _api.getRequest(AppConstants.voiceCallHistoryApi);
    if (res != null && res.statusCode == 200) {
      final json = jsonDecode(res.body);
      final list = json['data']?['calls'];
      if (list is List) {
        return list.map((c) => Map<String, dynamic>.from(c as Map)).toList();
      }
    }
    return [];
  }
}
