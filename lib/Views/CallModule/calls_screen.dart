import 'dart:async';
import 'package:flutter/material.dart';
import 'package:qapp/Services/call_manager_service.dart';
import 'package:qapp/Services/chat_socket_service.dart';
import 'package:qapp/Utills/app_utils.dart';
import 'package:qapp/Views/CallModule/group_call_screen.dart';
import 'package:qapp/Views/CallModule/group_call_select_screen.dart';
import 'package:qapp/Views/CallModule/model/call_vm.dart';
import 'package:qapp/Views/CallModule/video_call_screen.dart';
import 'package:qapp/Views/CallModule/voice_call_screen.dart';
import 'package:qapp/Views/ChatModule/new_chat_screen.dart';
import 'package:qapp/data/demo_data.dart';
import 'package:qapp/theme/app_theme.dart';
import 'package:qapp/theme/q_route.dart';
import 'package:qapp/widgets/pulsing_online_dot.dart';
import 'package:qapp/widgets/q_avatar.dart';
import 'package:qapp/widgets/q_background.dart';

class CallsScreen extends StatefulWidget {
  const CallsScreen({super.key});

  @override
  State<CallsScreen> createState() => _CallsScreenState();
}

class _CallsScreenState extends State<CallsScreen>
    with SingleTickerProviderStateMixin {
  List<Map<String, dynamic>> _calls = [];
  final Map<String, Map<String, dynamic>> _liveDetailsByCallId = {};
  bool _loading = true;
  Timer? _refreshTimer;
  String _activeFilter = 'All';
  late final AnimationController _blinkCtrl;

  List<Map<String, dynamic>> get _mergedCalls {
    final result = <Map<String, dynamic>>[];
    final seenCallIds = <String>{};
    final seenRoomIds = <String>{};

    for (final raw in _calls) {
      final item = Map<String, dynamic>.from(raw);
      final cId = (item['call_id'] ?? item['callId'] ?? item['id'])?.toString() ?? '';
      final rId = (item['room_id'] ?? item['roomId'] ?? item['channelName'])?.toString() ?? '';
      if (cId.isNotEmpty) seenCallIds.add(cId);
      if (rId.isNotEmpty) seenRoomIds.add(rId);
      result.add(item);
    }

    // Inject active live group calls tracked locally/via socket if backend history hasn't listed them yet
    for (final live in CallManagerService.instance.activeLiveGroupCalls) {
      final alreadyListed =
          (live.callId.isNotEmpty && seenCallIds.contains(live.callId)) ||
          (live.roomId.isNotEmpty && seenRoomIds.contains(live.roomId));
      if (!alreadyListed) {
        result.insert(0, {
          'callId': live.callId,
          'call_id': live.callId,
          'roomId': live.roomId,
          'room_id': live.roomId,
          'chatId': live.chatId,
          'isGroup': true,
          'is_group': true,
          'peer_name': live.groupName,
          'groupName': live.groupName,
          'kind': live.isVideo ? 'video' : 'voice',
          'direction': 'incoming',
          'status': 'ongoing',
          'createddate': live.startedAt.toIso8601String(),
          'participantIds': live.invitedIds,
          'token': live.token,
        });
      }
    }

    // Float live group calls to the top so blinking ongoing calls are immediately visible
    result.sort((a, b) {
      final aLive = _isLiveGroupCall(a) ? 0 : 1;
      final bLive = _isLiveGroupCall(b) ? 0 : 1;
      return aLive.compareTo(bLive);
    });

    return result;
  }

  List<Map<String, dynamic>> get _filteredCalls {
    final merged = _mergedCalls;
    if (_activeFilter == 'Incoming') {
      return merged.where((c) {
        final d = c['direction']?.toString().toLowerCase() ?? '';
        final status = c['status']?.toString().toLowerCase() ?? '';
        return d == 'incoming' && status != 'missed' && status != 'no_answer';
      }).toList();
    } else if (_activeFilter == 'Outgoing') {
      return merged.where((c) {
        final d = c['direction']?.toString().toLowerCase() ?? '';
        return d == 'outgoing';
      }).toList();
    } else if (_activeFilter == 'Missed') {
      return merged.where((c) {
        final d = c['direction']?.toString().toLowerCase() ?? '';
        final status = c['status']?.toString().toLowerCase() ?? '';
        return d == 'missed' ||
            status == 'missed' ||
            status == 'no_answer' ||
            status == 'rejected';
      }).toList();
    }
    return merged;
  }

  Widget _filterChip(String label, int count) {
    final active = _activeFilter == label;
    return GestureDetector(
      onTap: () => setState(() => _activeFilter = label),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
        decoration: BoxDecoration(
          color: active ? AppColors.accent.withValues(alpha: 0.18) : AppColors.card,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: active ? AppColors.accent : Colors.white12,
            width: active ? 1.5 : 1,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              style: TextStyle(
                color: active ? AppColors.accent : AppColors.inkSoft,
                fontWeight: active ? FontWeight.w800 : FontWeight.w600,
                fontSize: 13,
              ),
            ),
            if (count > 0) ...[
              const SizedBox(width: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                decoration: BoxDecoration(
                  color: active ? const Color(0xFFE53935) : AppColors.surface,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  '$count',
                  style: TextStyle(
                    color: active ? Colors.white : AppColors.inkSoft,
                    fontSize: 10,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  @override
  void initState() {
    super.initState();
    _blinkCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 950),
    )..repeat(reverse: true);
    CallManagerService.instance.addListener(_onCallManagerUpdated);
    _fetchCalls();
    _refreshTimer = Timer.periodic(const Duration(seconds: 10), (_) {
      if (mounted) _fetchCalls(silent: true);
    });
  }

  void _onCallManagerUpdated() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    CallManagerService.instance.removeListener(_onCallManagerUpdated);
    _refreshTimer?.cancel();
    _blinkCtrl.dispose();
    super.dispose();
  }

  Future<void> _fetchCalls({bool silent = false}) async {
    if (!silent) {
      setState(() => _loading = true);
    }
    try {
      final list = await CallViewModel.instance.getCallHistory();
      if (mounted) {
        setState(() {
          _calls = list;
          _loading = false;
        });
        _refreshRecentGroupCallStatuses(list);
      }
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _refreshRecentGroupCallStatuses(
    List<Map<String, dynamic>> list,
  ) async {
    final now = DateTime.now();
    final recentGroups = list.where((c) {
      if (!_isGroupCall(c)) return false;
      final status = c['status']?.toString().toLowerCase() ?? '';
      if (status == 'ended' || status == 'completed' || status == 'cancelled') {
        return false;
      }
      final created = DateTime.tryParse(c['createddate']?.toString() ?? '');
      if (created != null && now.difference(created).inHours > 3) {
        return false;
      }
      return true;
    }).take(5);

    for (final c in recentGroups) {
      final cId = (c['call_id'] ?? c['callId'] ?? c['id'])?.toString() ?? '';
      final rId = (c['room_id'] ?? c['roomId'])?.toString() ?? '';
      if (cId.isEmpty) continue;
      final details = await CallViewModel.instance.getCallDetails(cId);
      if (!mounted || details == null) continue;
      _liveDetailsByCallId[cId] = details;
      final st = details['status']?.toString().toLowerCase() ?? '';
      if (st == 'ended' || st == 'completed' || st == 'cancelled') {
        CallManagerService.instance.markGroupCallEnded(cId, rId);
      }
    }
    if (mounted) setState(() {});
  }

  String? _callIdOf(Map<String, dynamic> call) {
    final v = call['call_id'] ?? call['callId'] ?? call['id'];
    final s = v?.toString().trim() ?? '';
    return s.isNotEmpty ? s : null;
  }

  String? _roomIdOf(Map<String, dynamic> call) {
    final v = call['room_id'] ?? call['roomId'] ?? call['channelName'];
    final s = v?.toString().trim() ?? '';
    return s.isNotEmpty ? s : null;
  }

  List<String> _participantIdsOf(Map<String, dynamic> call) {
    final raw = call['participant_ids'] ?? call['participantIds'];
    if (raw is List) {
      return raw
          .map((e) => e is Map ? (e['userId'] ?? e['id'])?.toString() ?? '' : e.toString())
          .where((id) => id.isNotEmpty)
          .toList();
    }
    final rawParts = call['participants'];
    if (rawParts is List) {
      return rawParts
          .map((e) => e is Map ? (e['userId'] ?? e['id'])?.toString() ?? '' : e.toString())
          .where((id) => id.isNotEmpty)
          .toList();
    }
    return const [];
  }

  bool _isGroupCall(Map<String, dynamic> call) {
    if (call['is_group'] == true ||
        call['isGroup'] == true ||
        call['is_group']?.toString() == 'true' ||
        call['isGroup']?.toString() == 'true') {
      return true;
    }
    final scope = (call['call_scope'] ?? call['scope'])?.toString().toLowerCase();
    if (scope == 'group') return true;
    final cId = _callIdOf(call);
    final rId = _roomIdOf(call);
    if (CallManagerService.instance.isKnownGroupCall(cId, rId)) return true;
    if (_participantIdsOf(call).length > 1) return true;
    return false;
  }

  bool _isLiveGroupCall(Map<String, dynamic> call) {
    if (!_isGroupCall(call)) return false;
    final cId = _callIdOf(call);
    final rId = _roomIdOf(call);

    final liveInfo = CallManagerService.instance.findLiveGroupCall(cId, rId);
    final detail = cId != null ? _liveDetailsByCallId[cId] : null;
    final detailStatus = detail?['status']?.toString().toLowerCase();
    if (detailStatus == 'ended' ||
        detailStatus == 'completed' ||
        detailStatus == 'cancelled') {
      return false;
    }

    if (liveInfo != null) {
      return !liveInfo.isEnded &&
          (liveInfo.joinedParticipants.isNotEmpty ||
              CallManagerService.instance.isActiveInCall(cId, rId));
    }

    final status =
        (detailStatus ?? call['status']?.toString().toLowerCase() ?? '');
    if (status == 'ongoing' ||
        status == 'active' ||
        status == 'in_progress' ||
        status == 'live' ||
        status == 'accepted' ||
        status == 'connected' ||
        status == 'ringing') {
      // Only treat recent calls (within 3 hours) as live
      final created = DateTime.tryParse(call['createddate']?.toString() ?? '');
      if (created == null || DateTime.now().difference(created).inHours <= 3) {
        return true;
      }
    }

    final backendJoined = _extractBackendJoinedParticipants(call, detail);
    if (backendJoined.isNotEmpty &&
        status != 'ended' &&
        status != 'completed' &&
        status != 'cancelled') {
      return true;
    }
    return false;
  }

  List<Map<String, String>> _extractBackendJoinedParticipants(
    Map<String, dynamic> call,
    Map<String, dynamic>? detail,
  ) {
    final result = <Map<String, String>>[];
    final seen = <String>{};
    final sources = [
      detail?['joined_participants'],
      detail?['joinedParticipants'],
      detail?['active_participants'],
      detail?['activeParticipants'],
      call['joined_participants'],
      call['joinedParticipants'],
      call['active_participants'],
      call['activeParticipants'],
    ];

    void addPerson(String id, String? name) {
      if (id.isEmpty && (name == null || name.trim().isEmpty)) return;
      final key = id.isNotEmpty ? id : name!.trim();
      if (seen.contains(key)) return;
      seen.add(key);
      final resolved = id.isNotEmpty
          ? CallManagerService.instance.resolveParticipantName(
              id,
              fallbackName: name,
            )
          : name!.trim();
      result.add({'id': id, 'name': resolved});
    }

    for (final src in sources) {
      if (src is List) {
        for (final item in src) {
          if (item is Map) {
            final uid = (item['userId'] ?? item['user_id'] ?? item['id'])?.toString() ?? '';
            final uname = (item['userName'] ?? item['user_name'] ?? item['name'])?.toString();
            addPerson(uid, uname);
          } else if (item != null) {
            addPerson(item.toString(), null);
          }
        }
      }
    }

    // Also inspect generic participants array for entries marked joined/connected/accepted
    for (final rawList in [detail?['participants'], call['participants']]) {
      if (rawList is List) {
        for (final item in rawList) {
          if (item is Map) {
            final st = item['status']?.toString().toLowerCase() ?? '';
            final isJoined = item['joined'] == true ||
                item['isJoined'] == true ||
                st == 'joined' ||
                st == 'connected' ||
                st == 'accepted' ||
                st == 'active';
            if (isJoined) {
              final uid = (item['userId'] ?? item['user_id'] ?? item['id'])?.toString() ?? '';
              final uname = (item['userName'] ?? item['user_name'] ?? item['name'])?.toString();
              addPerson(uid, uname);
            }
          }
        }
      }
    }
    return result;
  }

  List<Map<String, String>> _joinedParticipantsForCall(
    Map<String, dynamic> call,
  ) {
    final cId = _callIdOf(call);
    final rId = _roomIdOf(call);
    final liveInfo = CallManagerService.instance.findLiveGroupCall(cId, rId);
    final detail = cId != null ? _liveDetailsByCallId[cId] : null;

    final map = <String, String>{};
    if (liveInfo != null && !liveInfo.isEnded) {
      liveInfo.joinedParticipants.forEach((uid, uname) {
        if (uid.isNotEmpty) {
          map[uid] = CallManagerService.instance.resolveParticipantName(
            uid,
            fallbackName: uname,
          );
        }
      });
    }

    for (final p in _extractBackendJoinedParticipants(call, detail)) {
      final id = p['id'] ?? '';
      final name = p['name'] ?? 'Member';
      if (id.isNotEmpty) {
        map.putIfAbsent(id, () => name);
      } else if (!map.values.contains(name)) {
        map['name_$name'] = name;
      }
    }

    return map.entries
        .map((e) => {'id': e.key.startsWith('name_') ? '' : e.key, 'name': e.value})
        .toList();
  }

  Future<void> _joinOngoingGroupCall(Map<String, dynamic> call) async {
    final cId = _callIdOf(call);
    final rId = _roomIdOf(call) ?? cId;
    if (rId == null || rId.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Unable to join this group call')),
      );
      return;
    }

    if (CallManagerService.instance.isActiveInCall(cId, rId)) {
      CallManagerService.instance.restoreCallScreen();
      return;
    }

    if (CallManagerService.instance.hasActiveCall) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please leave your current call first')),
      );
      return;
    }

    final liveInfo = CallManagerService.instance.findLiveGroupCall(cId, rId);
    final groupName = liveInfo?.groupName ??
        call['groupName']?.toString() ??
        call['peer_name']?.toString() ??
        'Group Call';
    final isVideo = liveInfo?.isVideo ??
        ((call['kind']?.toString() ?? call['callType']?.toString()) == 'video');
    final pIds = liveInfo?.invitedIds.isNotEmpty == true
        ? liveInfo!.invitedIds
        : _participantIdsOf(call);
    final token = liveInfo?.token ?? call['token']?.toString();
    final chatId = liveInfo?.chatId ?? call['chatId']?.toString() ?? call['chat_id']?.toString();

    await ChatSocketService.instance.ensureConnected(
      timeout: const Duration(milliseconds: 1200),
    );
    if (!mounted) return;

    Navigator.of(context).push(
      qRoute(
        GroupCallScreen(
          groupName: groupName,
          roomId: rId,
          callId: cId,
          chatId: chatId,
          participantIds: pIds,
          isVideo: isVideo,
          token: token,
          isIncoming: true,
        ),
      ),
    );
  }

  Future<void> _restartGroupCall(
    Map<String, dynamic> call, {
    required bool isVideo,
  }) async {
    final pIds = _participantIdsOf(call);
    final chatId = (call['chatId'] ?? call['chat_id'])?.toString();
    final groupName = call['groupName']?.toString() ??
        call['peer_name']?.toString() ??
        'Group Call';

    if (pIds.isEmpty && (chatId == null || chatId.isEmpty)) {
      Navigator.of(context).push(qRoute(const GroupCallSelectScreen()));
      return;
    }

    String roomId = 'group_call_${DateTime.now().millisecondsSinceEpoch}';
    String? callId;
    String? token;

    try {
      final res = await CallViewModel.instance.initiateGroupCall(
        recipientIds: pIds,
        chatId: chatId,
        callType: isVideo ? 'video' : 'voice',
        groupName: groupName,
      );
      if (res != null) {
        roomId = res['roomId']?.toString() ?? roomId;
        callId = res['callId']?.toString();
        token = res['token']?.toString();
      } else {
        ChatSocketService.instance.initiateAgoraCall(
          channelName: roomId,
          callType: isVideo ? 'video' : 'voice',
          isGroup: true,
          recipientIds: pIds,
          callId: roomId,
        );
      }
    } catch (_) {
      ChatSocketService.instance.initiateAgoraCall(
        channelName: roomId,
        callType: isVideo ? 'video' : 'voice',
        isGroup: true,
        recipientIds: pIds,
        callId: roomId,
      );
    }

    if (!mounted) return;
    Navigator.of(context).push(
      qRoute(
        GroupCallScreen(
          groupName: groupName,
          roomId: roomId,
          callId: callId,
          chatId: chatId,
          participantIds: pIds,
          isVideo: isVideo,
          token: token,
        ),
      ),
    );
  }

  void _showLiveGroupJoinSheet(Map<String, dynamic> call) {
    final cId = _callIdOf(call);
    final rId = _roomIdOf(call);
    final groupName = call['groupName']?.toString() ??
        call['peer_name']?.toString() ??
        'Group Call';
    final kind = call['kind']?.toString() ?? call['callType']?.toString() ?? 'voice';
    final isVideo = kind == 'video';

    showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF111B21),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (sheetCtx) {
        return ListenableBuilder(
          listenable: CallManagerService.instance,
          builder: (context, _) {
            final joined = _joinedParticipantsForCall(call);
            final alreadyIn = CallManagerService.instance.isActiveInCall(cId, rId);

            return SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 14, 20, 22),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Center(
                      child: Container(
                        width: 40,
                        height: 4,
                        decoration: BoxDecoration(
                          color: Colors.white24,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        Stack(
                          clipBehavior: Clip.none,
                          children: [
                            QAvatar(name: groupName, size: 52, colorIndex: 2),
                            const Positioned(
                              right: -2,
                              bottom: -2,
                              child: PulsingOnlineDot(
                                size: 12,
                                color: Color(0xFF25D366),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                groupName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 18,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Row(
                                children: [
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 2,
                                    ),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFF25D366)
                                          .withValues(alpha: 0.18),
                                      borderRadius: BorderRadius.circular(10),
                                      border: Border.all(
                                        color: const Color(0xFF25D366)
                                            .withValues(alpha: 0.6),
                                      ),
                                    ),
                                    child: Text(
                                      isVideo
                                          ? 'LIVE GROUP VIDEO CALL'
                                          : 'LIVE GROUP VOICE CALL',
                                      style: const TextStyle(
                                        color: Color(0xFF34D399),
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.w800,
                                        letterSpacing: 0.6,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 18),
                    Text(
                      joined.isNotEmpty
                          ? 'Joined in call (${joined.length})'
                          : 'Group call in progress',
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.72),
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 10),
                    if (joined.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Text(
                          'Tap Join to enter this ongoing group call.',
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.6),
                            fontSize: 13,
                          ),
                        ),
                      )
                    else
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxHeight: 210),
                        child: ListView.separated(
                          shrinkWrap: true,
                          itemCount: joined.length,
                          separatorBuilder: (_, _) => const SizedBox(height: 8),
                          itemBuilder: (_, idx) {
                            final person = joined[idx];
                            final pId = person['id'] ?? '';
                            final pName = person['name'] ?? 'Member';
                            final pPhoto = pId.isNotEmpty
                                ? CallManagerService.instance.resolveParticipantPhoto(pId)
                                : null;
                            return Row(
                              children: [
                                QAvatar(
                                  name: pName,
                                  photo: pPhoto,
                                  size: 36,
                                  colorIndex: pName.hashCode.abs() % 5,
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    pName,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 14.5,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                                const PulsingOnlineDot(
                                  size: 8,
                                  color: Color(0xFF25D366),
                                  showRing: false,
                                ),
                                const SizedBox(width: 6),
                                const Text(
                                  'Joined',
                                  style: TextStyle(
                                    color: Color(0xFF34D399),
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            );
                          },
                        ),
                      ),
                    const SizedBox(height: 20),
                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF25D366),
                          foregroundColor: Colors.black,
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(16),
                          ),
                        ),
                        icon: Icon(
                          alreadyIn
                              ? Icons.open_in_full_rounded
                              : (isVideo ? Icons.videocam_rounded : Icons.call_rounded),
                          size: 22,
                        ),
                        label: Text(
                          alreadyIn ? 'Return to Call' : 'Join Call',
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        onPressed: () {
                          Navigator.of(sheetCtx).pop();
                          _joinOngoingGroupCall(call);
                        },
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  void _startVoiceCall(Map<String, dynamic> call) {
    if (_isLiveGroupCall(call)) {
      _showLiveGroupJoinSheet(call);
      return;
    }
    if (_isGroupCall(call)) {
      _restartGroupCall(call, isVideo: false);
      return;
    }

    final peerName = call['peer_name']?.toString() ?? 'User';
    final peerId = call['peer_id']?.toString();
    final photo = call['peer_photo']?.toString();
    final t = threadFor(peerName);
    if (t != null && t.blocked) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Unblock ${t.name} first to make a call')),
      );
      return;
    }

    Navigator.of(context).push(
      qRoute(
        VoiceCallScreen(
          name: peerName,
          recipientId: peerId ?? t?.peerId,
          photo: photo ?? t?.photo,
          chatId: t?.chatId,
        ),
      ),
    );
  }

  void _startVideoCall(Map<String, dynamic> call) {
    if (_isLiveGroupCall(call)) {
      _showLiveGroupJoinSheet(call);
      return;
    }
    if (_isGroupCall(call)) {
      _restartGroupCall(call, isVideo: true);
      return;
    }

    final peerName = call['peer_name']?.toString() ?? 'User';
    final peerId = call['peer_id']?.toString();
    final photo = call['peer_photo']?.toString();
    final t = threadFor(peerName);
    if (t != null && t.blocked) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Unblock ${t.name} first to make a call')),
      );
      return;
    }

    Navigator.of(context).push(
      qRoute(
        VideoCallScreen(
          name: peerName,
          recipientId: peerId ?? t?.peerId,
          photo: photo ?? t?.photo,
          chatId: t?.chatId,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final allCalls = _mergedCalls;
    return QBackground(
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Header
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                child: Row(
                  children: [
                    if (Navigator.of(context).canPop())
                      IconButton(
                        icon: const Icon(Icons.arrow_back_ios_new_rounded),
                        onPressed: () => Navigator.of(context).pop(),
                      ),
                    Text(
                      'Calls',
                      style: TextStyle(
                        color: AppColors.ink,
                        fontSize: 26,
                        fontWeight: FontWeight.w900,
                        letterSpacing: -0.5,
                      ),
                    ),
                    const Spacer(),
                    IconButton(
                      tooltip: 'Group Call',
                      icon: Container(
                        padding: const EdgeInsets.all(6),
                        decoration: BoxDecoration(
                          color: AppColors.surface,
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(
                          Icons.group_add_rounded,
                          color: Color(0xFF25D366),
                          size: 20,
                        ),
                      ),
                      onPressed: () {
                        Navigator.of(context).push(
                          qRoute(const GroupCallSelectScreen()),
                        );
                      },
                    ),
                    IconButton(
                      tooltip: 'Refresh',
                      icon: Icon(Icons.refresh_rounded, color: AppColors.inkSoft, size: 22),
                      onPressed: () => _fetchCalls(),
                    ),
                  ],
                ),
              ),

              // Filter Chips
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                child: Row(
                  children: [
                    _filterChip('All', allCalls.length),
                    const SizedBox(width: 8),
                    _filterChip(
                      'Incoming',
                      allCalls.where((c) {
                        final d = c['direction']?.toString().toLowerCase() ?? '';
                        final status = c['status']?.toString().toLowerCase() ?? '';
                        return d == 'incoming' &&
                            status != 'missed' &&
                            status != 'no_answer';
                      }).length,
                    ),
                    const SizedBox(width: 8),
                    _filterChip(
                      'Outgoing',
                      allCalls
                          .where(
                            (c) => (c['direction']?.toString().toLowerCase() ?? '') == 'outgoing',
                          )
                          .length,
                    ),
                    const SizedBox(width: 8),
                    _filterChip(
                      'Missed',
                      allCalls.where((c) {
                        final d = c['direction']?.toString().toLowerCase() ?? '';
                        final status = c['status']?.toString().toLowerCase() ?? '';
                        return d == 'missed' ||
                            status == 'missed' ||
                            status == 'no_answer' ||
                            status == 'rejected';
                      }).length,
                    ),
                  ],
                ),
              ),

              // Section Subtitle
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                child: Text(
                  'Recent',
                  style: TextStyle(
                    color: AppColors.inkSoft.withValues(alpha: 0.8),
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 1.1,
                  ),
                ),
              ),

              // List of Calls
              Expanded(
                child: RefreshIndicator(
                  color: const Color(0xFF25D366),
                  backgroundColor: AppColors.card,
                  onRefresh: () => _fetchCalls(),
                  child: _loading && allCalls.isEmpty
                      ? const Center(
                          child: CircularProgressIndicator(color: Color(0xFF25D366)),
                        )
                      : allCalls.isEmpty
                          ? ListView(
                              children: [
                                SizedBox(height: MediaQuery.sizeOf(context).height * 0.25),
                                Center(
                                  child: Column(
                                    children: [
                                      Container(
                                        width: 72,
                                        height: 72,
                                        decoration: BoxDecoration(
                                          color: AppColors.surface,
                                          shape: BoxShape.circle,
                                        ),
                                        child: const Icon(
                                          Icons.phone_missed_rounded,
                                          color: Color(0xFF25D366),
                                          size: 36,
                                        ),
                                      ),
                                      const SizedBox(height: 16),
                                      Text(
                                        'No recent calls',
                                        style: TextStyle(
                                          color: AppColors.ink,
                                          fontSize: 18,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                      const SizedBox(height: 6),
                                      Text(
                                        'Voice and video calls will appear here',
                                        style: TextStyle(
                                          color: AppColors.inkSoft,
                                          fontSize: 14,
                                        ),
                                      ),
                                      const SizedBox(height: 20),
                                      ElevatedButton.icon(
                                        style: ElevatedButton.styleFrom(
                                          backgroundColor: const Color(0xFF25D366),
                                          foregroundColor: Colors.black,
                                          shape: RoundedRectangleBorder(
                                            borderRadius: BorderRadius.circular(16),
                                          ),
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 20,
                                            vertical: 12,
                                          ),
                                        ),
                                        icon: const Icon(Icons.add_call, size: 18),
                                        label: const Text(
                                          'Start New Call',
                                          style: TextStyle(fontWeight: FontWeight.w800),
                                        ),
                                        onPressed: () {
                                          Navigator.of(context).push(
                                            qRoute(const NewChatScreen()),
                                          );
                                        },
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            )
                          : Builder(
                              builder: (context) {
                                final displayCalls = _filteredCalls;
                                if (displayCalls.isEmpty) {
                                  return Center(
                                    child: Padding(
                                      padding: const EdgeInsets.all(24),
                                      child: Text(
                                        'No $_activeFilter calls found',
                                        style: TextStyle(
                                          color: AppColors.inkSoft,
                                          fontSize: 14,
                                        ),
                                      ),
                                    ),
                                  );
                                }
                                return ListView.separated(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 6,
                                  ),
                                  itemCount: displayCalls.length,
                                  separatorBuilder: (context, idx) => Divider(
                                    color: AppColors.ink.withValues(alpha: 0.08),
                                    height: 1,
                                    indent: 64,
                                  ),
                                  itemBuilder: (context, index) {
                                    final call = displayCalls[index];
                                    final isLiveGroup = _isLiveGroupCall(call);
                                    if (isLiveGroup) {
                                      return _buildLiveGroupCallTile(call);
                                    }

                                    final isGroup = _isGroupCall(call);
                                    final peerName = call['groupName']?.toString().isNotEmpty == true
                                        ? call['groupName'].toString()
                                        : (call['peer_name']?.toString() ?? 'User');
                                    final peerPhoto = call['peer_photo']?.toString();
                                    final kind = call['kind']?.toString() ?? 'voice';
                                    final isVideo = kind == 'video';
                                    final direction = call['direction']?.toString() ?? 'incoming';
                                    final isMissed = direction == 'missed';
                                    final isOutgoing = direction == 'outgoing';

                                    final createdStr = call['createddate']?.toString();
                                    DateTime? createdDate;
                                    if (createdStr != null) {
                                      createdDate = DateTime.tryParse(createdStr);
                                    }
                                    final timeDisplay = createdDate != null
                                        ? formatLastSeen(createdDate)
                                        : 'Recent';

                                    final durationSec = call['duration_sec'];
                                    final durInt = durationSec is int
                                        ? durationSec
                                        : int.tryParse(durationSec?.toString() ?? '') ?? 0;
                                    final durText = durInt > 0 ? ' • ${durInt}s' : '';

                                    return ListTile(
                                      contentPadding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 4,
                                      ),
                                      leading: QAvatar(
                                        name: peerName,
                                        photo: peerPhoto,
                                        size: 50,
                                      ),
                                      title: Row(
                                        children: [
                                          Expanded(
                                            child: Text(
                                              peerName,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                color: isMissed ? Colors.redAccent : AppColors.ink,
                                                fontWeight: FontWeight.w700,
                                                fontSize: 16,
                                              ),
                                            ),
                                          ),
                                          if (isGroup)
                                            Container(
                                              margin: const EdgeInsets.only(left: 6),
                                              padding: const EdgeInsets.symmetric(
                                                horizontal: 6,
                                                vertical: 2,
                                              ),
                                              decoration: BoxDecoration(
                                                color: AppColors.surface,
                                                borderRadius: BorderRadius.circular(8),
                                              ),
                                              child: Text(
                                                'Group',
                                                style: TextStyle(
                                                  color: AppColors.inkSoft,
                                                  fontSize: 10,
                                                  fontWeight: FontWeight.w700,
                                                ),
                                              ),
                                            ),
                                        ],
                                      ),
                                      subtitle: Row(
                                        children: [
                                          Icon(
                                            isMissed
                                                ? Icons.call_missed_rounded
                                                : isOutgoing
                                                    ? Icons.call_made_rounded
                                                    : Icons.call_received_rounded,
                                            color: isMissed
                                                ? Colors.redAccent
                                                : const Color(0xFF25D366),
                                            size: 16,
                                          ),
                                          const SizedBox(width: 4),
                                          Text(
                                            '$timeDisplay$durText',
                                            style: TextStyle(
                                              color: AppColors.inkSoft.withValues(alpha: 0.8),
                                              fontSize: 13,
                                              fontWeight: FontWeight.w500,
                                            ),
                                          ),
                                        ],
                                      ),
                                      trailing: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          IconButton(
                                            icon: const Icon(
                                              Icons.call_rounded,
                                              color: Color(0xFF25D366),
                                              size: 22,
                                            ),
                                            tooltip: 'Voice Call',
                                            onPressed: () => _startVoiceCall(call),
                                          ),
                                          IconButton(
                                            icon: const Icon(
                                              Icons.videocam_rounded,
                                              color: Color(0xFF25D366),
                                              size: 24,
                                            ),
                                            tooltip: 'Video Call',
                                            onPressed: () => _startVideoCall(call),
                                          ),
                                        ],
                                      ),
                                      onTap: () {
                                        if (isVideo) {
                                          _startVideoCall(call);
                                        } else {
                                          _startVoiceCall(call);
                                        }
                                      },
                                    );
                                  },
                                );
                              },
                            ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildLiveGroupCallTile(Map<String, dynamic> call) {
    final cId = _callIdOf(call);
    final rId = _roomIdOf(call);
    final groupName = call['groupName']?.toString().isNotEmpty == true
        ? call['groupName'].toString()
        : (call['peer_name']?.toString() ?? 'Group Call');
    final kind = call['kind']?.toString() ?? call['callType']?.toString() ?? 'voice';
    final isVideo = kind == 'video';
    final joined = _joinedParticipantsForCall(call);
    final joinedNames = joined.map((p) => p['name'] ?? 'Member').toList();
    final alreadyIn = CallManagerService.instance.isActiveInCall(cId, rId);

    final joinedSummary = joinedNames.isNotEmpty
        ? 'Joined: ${joinedNames.join(', ')}'
        : 'Group call ongoing • Tap to join';

    return AnimatedBuilder(
      animation: _blinkCtrl,
      builder: (context, _) {
        final glow = 0.25 + 0.55 * _blinkCtrl.value;
        return Container(
          margin: const EdgeInsets.symmetric(vertical: 4),
          decoration: BoxDecoration(
            color: const Color(0xFF25D366).withValues(alpha: 0.08 + 0.06 * _blinkCtrl.value),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: const Color(0xFF25D366).withValues(alpha: glow),
              width: 1.4,
            ),
          ),
          child: ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            leading: Stack(
              clipBehavior: Clip.none,
              children: [
                QAvatar(name: groupName, size: 50, colorIndex: 2),
                const Positioned(
                  right: -2,
                  bottom: -2,
                  child: PulsingOnlineDot(size: 11, color: Color(0xFF25D366)),
                ),
              ],
            ),
            title: Row(
              children: [
                Expanded(
                  child: Text(
                    groupName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: AppColors.ink,
                      fontWeight: FontWeight.w800,
                      fontSize: 16,
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: const Color(0xFF25D366).withValues(alpha: 0.22),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Opacity(
                        opacity: 0.4 + 0.6 * _blinkCtrl.value,
                        child: Container(
                          width: 6,
                          height: 6,
                          decoration: const BoxDecoration(
                            color: Color(0xFF25D366),
                            shape: BoxShape.circle,
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                      const Text(
                        'LIVE',
                        style: TextStyle(
                          color: Color(0xFF25D366),
                          fontSize: 10.5,
                          fontWeight: FontWeight.w900,
                          letterSpacing: 0.6,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            subtitle: Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    isVideo ? Icons.videocam_rounded : Icons.call_rounded,
                    color: const Color(0xFF34D399),
                    size: 15,
                  ),
                  const SizedBox(width: 5),
                  Expanded(
                    child: Text(
                      joinedSummary,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Color(0xFF34D399),
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            trailing: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
              decoration: BoxDecoration(
                color: const Color(0xFF25D366),
                borderRadius: BorderRadius.circular(18),
              ),
              child: Text(
                alreadyIn ? 'Return' : 'Join',
                style: const TextStyle(
                  color: Colors.black,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
            onTap: () => _showLiveGroupJoinSheet(call),
          ),
        );
      },
    );
  }
}
