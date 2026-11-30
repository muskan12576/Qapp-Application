import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:qapp/Services/chat_socket_service.dart';
import 'package:qapp/Utills/app_utils.dart';
import 'package:qapp/Utills/token_storage.dart';
import 'package:qapp/Views/ChatModule/model/chat_vm.dart';

enum ChatKind { text, image, pdf, doc, audio, video, contact, location, call, system }

String formatChatPreviewText(
  String? kindStr,
  String? body, {
  String? senderName,
  bool isGroup = false,
  bool isMine = false,
}) {
  final raw = body ?? '';
  if (kindStr == 'call' || raw.startsWith('{"type":"call"')) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        final isVid = decoded['callType'] == 'video';
        final status = decoded['status']?.toString() ?? 'ended';
        final missed = status == 'missed' || status == 'rejected' || status == 'no_answer';
        if (missed && !isMine) {
          return isVid ? '📹 Missed video call' : '📞 Missed voice call';
        }
        return isVid ? '📹 Video call' : '📞 Voice call';
      }
    } catch (_) {}
    return '📞 Call';
  }
  if (kindStr == 'system') {
    return raw;
  }
  if (isGroup && senderName != null && senderName.isNotEmpty && !isMine) {
    return '$senderName: $raw';
  }
  return raw;
}

enum Tick { sent, delivered, read }

class ChatMessage {
  ChatMessage({
    required this.text,
    required this.mine,
    this.id,
    this.clientId,
    this.senderId,
    this.senderName,
    this.fileUrl,
    this.time,
    this.createdAt,
    this.kind = ChatKind.text,
    this.bytes,
    this.asset,
    this.path,
    this.tick = Tick.read,
    this.starred = false,
    this.replyId,
    this.replyName,
    this.replyText,
    this.deleted = false,
    this.forwarded = false,
    this.isEdited = false,
    this.editedAt,
    this.editCount = 0,
    this.originalBody,
    this.reactions,
  });

  String? id;
  String? clientId;
  final String? senderId;
  final String? senderName;
  String? fileUrl;
  String? get mediaUrl => fileUrl;
  String text;
  final bool mine;
  String? time;
  DateTime? createdAt;
  ChatKind kind;
  final Uint8List? bytes;
  final String? asset;
  final String? path;
  final String? replyId;
  final String? replyName;
  final String? replyText;
  Tick tick;
  bool starred;
  bool deleted;
  bool forwarded;
  bool isEdited;
  DateTime? editedAt;
  int editCount;
  String? originalBody;
  Map<String, String>? reactions;
}

class ChatThread {
  ChatThread({
    required this.name,
    required this.header,
    required this.time,
    required this.preview,
    required this.colorIndex,
    required this.messages,
    required this.phone,
    required this.about,
    this.photo,
    this.photoBytes,
    this.unread = 0,
    this.favourite = false,
    this.pinned = false,
    this.muted = false,
    this.blocked = false,
    this.blockedByPeer = false,
    this.groups = const [],
    this.disappear = 'off',
    this.themeIndex = 0,
    this.wallpaperPath,
    this.wallpaperColor,
    this.listName,
    this.online = false,
    this.isTyping = false,
    this.typingUserName,
    this.chatId,
    this.peerId,
    this.photoUrl,
    this.isGroup = false,
    this.lastSeen,
    this.onlyAdminsCanSend = false,
    this.myRole = 'member',
  });

  String name;
  String header;
  final int colorIndex;
  String phone;
  final String about;
  final String? photo;
  final Uint8List? photoBytes;
  final List<ChatMessage> messages;
  final List<String> groups;

  String time;
  String preview;
  int unread;
  bool favourite;
  bool pinned;
  bool muted;
  bool blocked;
  bool blockedByPeer;
  String disappear;
  int themeIndex;
  String? wallpaperPath;
  int? wallpaperColor;
  String? listName;
  bool online;
  bool isTyping;
  String? typingUserName;
  Timer? typingTimer;
  String? chatId;
  final String? peerId;
  final String? photoUrl;
  final bool isGroup;
  DateTime? lastSeen;
  bool onlyAdminsCanSend;
  String myRole;
}

class MyProfile {
  static Uint8List? photo;
  static String? photoUrl;
  static String name = '';
  static String bio = '';
}

class ShareContact {
  const ShareContact(this.name, this.phone, this.colorIndex, {this.photo});

  final String name;
  final String phone;
  final int colorIndex;
  final String? photo;
}

class ChatBook extends ChangeNotifier {
  ChatBook._();

  static final ChatBook instance = ChatBook._();

  // No static mock threads: starts completely empty, loads only real data from APIs!
  final List<ChatThread> threads = [];
  final List<Map<String, dynamic>> peers = [];
  final Set<String> _deletingChatIds = {};
  int _loadEpoch = 0;

  void ping() => notifyListeners();

  void resetOnLogout() {
    _loadEpoch++;
    _deletingChatIds.clear();
    threads.clear();
    peers.clear();
    notifyListeners();
  }

  bool _liveInitialized = false;

  Future<void> loadLiveChats() async {
    try {
      final epoch = _loadEpoch;
      if (!TokenStorage.instance.isLoggedIn || TokenStorage.instance.userId.isEmpty) {
        threads.clear();
        peers.clear();
        notifyListeners();
        return;
      }
      await ChatSocketService.instance.connect();

      if (!_liveInitialized) {
        _liveInitialized = true;
        ChatSocketService.instance.onMessage.listen((msg) {
          final chatId = msg['chatId']?.toString();
          final senderId = msg['senderId']?.toString();
          final senderName = msg['senderName']?.toString();
          final body = msg['body']?.toString() ?? '';
          final currentUserId = TokenStorage.instance.userId;
          final isMine =
              (senderId != null && senderId == currentUserId) ||
              msg['mine'] == true;

          ChatThread? found;
          // STRICT MATCH: If incoming message has chatId, match ONLY thread with same chatId
          if (chatId != null) {
            for (final t in threads) {
              if (t.chatId != null && t.chatId == chatId) {
                found = t;
                break;
              }
            }
          } else {
            // Only fallback to peerId if chatId is null and thread is direct (NOT a group)
            for (final t in threads) {
              if (!t.isGroup &&
                  t.chatId == null &&
                  t.peerId != null &&
                  t.peerId == senderId) {
                found = t;
                break;
              }
            }
          }

          if (found != null) {
            final kindStr = msg['kind']?.toString() ?? 'text';
            found.chatId = chatId ?? found.chatId;
            found.preview = formatChatPreviewText(
              kindStr,
              body,
              senderName: senderName,
              isGroup: found.isGroup,
              isMine: isMine,
            );
            found.time = 'Now';
            if (!isMine && kindStr != 'system' && kindStr != 'call') {
              found.unread += 1;
            }
            final serverMsgId = msg['id']?.toString();
            final clientId = msg['clientId']?.toString();
            final alreadyIn = found.messages.any(
              (m) =>
                  (serverMsgId != null && m.id == serverMsgId) ||
                  (clientId != null && m.clientId == clientId),
            );
            if (!alreadyIn) {
              final rawFile = msg['file'] ?? msg['fileInfo'];
              final fileUrl = rawFile is Map
                  ? (rawFile['url']?.toString() ?? rawFile['path']?.toString())
                  : null;
              final kind = kindStr == 'call'
                  ? ChatKind.call
                  : (kindStr == 'system'
                        ? ChatKind.system
                        : (kindStr == 'image'
                              ? ChatKind.image
                              : (kindStr == 'video'
                                    ? ChatKind.video
                                    : (kindStr == 'audio'
                                          ? ChatKind.audio
                                          : (kindStr == 'document'
                                                ? ChatKind.pdf
                                                : ChatKind.text)))));

              found.messages.add(
                ChatMessage(
                  id: serverMsgId,
                  clientId: clientId,
                  text: body,
                  mine: isMine,
                  senderName: senderName,
                  senderId: senderId,
                  kind: kind,
                  fileUrl: fileUrl,
                  time: 'Now',
                  createdAt: DateTime.now(),
                  tick: isMine ? Tick.sent : Tick.delivered,
                ),
              );
            }
            threads.remove(found);
            threads.insert(0, found);
            notifyListeners();
          } else {
            loadLiveChats();
          }
        });

        ChatSocketService.instance.onDelivered.listen((data) {
          final chatId = data['chatId']?.toString();
          final messageId = data['messageId']?.toString();
          for (final t in threads) {
            if (t.chatId == chatId) {
              for (final m in t.messages) {
                if (m.mine &&
                    (messageId == null || m.id == messageId) &&
                    m.tick == Tick.sent) {
                  m.tick = Tick.delivered;
                }
              }
            }
          }
          notifyListeners();
        });

        ChatSocketService.instance.onRead.listen((data) {
          final chatId = data['chatId']?.toString();
          for (final t in threads) {
            if (t.chatId == chatId) {
              for (final m in t.messages) {
                if (m.mine) {
                  m.tick = Tick.read;
                }
              }
            }
          }
          notifyListeners();
        });

        ChatSocketService.instance.onTyping.listen((data) {
          final chatId = data['chatId']?.toString();
          final senderId =
              data['senderId']?.toString() ?? data['userId']?.toString();
          final userName = data['userName']?.toString();
          for (final t in threads) {
            final match =
                (chatId != null && t.chatId == chatId) ||
                (chatId == null &&
                    senderId != null &&
                    !t.isGroup &&
                    t.peerId == senderId);
            if (match) {
              t.isTyping = true;
              t.typingUserName = userName;
              t.typingTimer?.cancel();
              t.typingTimer = Timer(const Duration(seconds: 4), () {
                t.isTyping = false;
                t.typingUserName = null;
                notifyListeners();
              });
              notifyListeners();
              break;
            }
          }
        });

        ChatSocketService.instance.onStopTyping.listen((data) {
          final chatId = data['chatId']?.toString();
          final senderId =
              data['senderId']?.toString() ?? data['userId']?.toString();
          for (final t in threads) {
            final match =
                (chatId != null && t.chatId == chatId) ||
                (chatId == null &&
                    senderId != null &&
                    !t.isGroup &&
                    t.peerId == senderId);
            if (match) {
              t.typingTimer?.cancel();
              t.isTyping = false;
              t.typingUserName = null;
              notifyListeners();
              break;
            }
          }
        });

        ChatSocketService.instance.onUserOnline.listen((data) {
          final uId = data['userId']?.toString();
          for (final t in threads) {
            if (t.peerId == uId && !t.blocked && !t.blockedByPeer) {
              t.online = true;
            }
          }
          notifyListeners();
        });

        ChatSocketService.instance.onUserOffline.listen((data) {
          final uId = data['userId']?.toString();
          for (final t in threads) {
            if (t.peerId == uId) {
              t.online = false;
              if (!t.blocked && !t.blockedByPeer && data['lastSeen'] != null) {
                t.lastSeen = DateTime.tryParse(data['lastSeen'].toString());
              }
            }
          }
          notifyListeners();
        });

        ChatSocketService.instance.socket?.on('user_blocked_you', (data) {
          if (data is Map) {
            final blockerId = data['blockerId']?.toString();
            for (final t in threads) {
              if (t.peerId == blockerId) {
                t.blockedByPeer = true;
                t.online = false;
                t.lastSeen = null;
                t.isTyping = false;
              }
            }
            notifyListeners();
          }
        });

        ChatSocketService.instance.socket?.on('user_unblocked_you', (data) {
          if (data is Map) {
            final blockerId = data['blockerId']?.toString();
            for (final t in threads) {
              if (t.peerId == blockerId) {
                t.blockedByPeer = false;
              }
            }
            notifyListeners();
          }
        });

        ChatSocketService.instance.socket?.on('chat:wallpaper_updated', (data) {
          if (data is Map) {
            final chatId = data['chatId']?.toString();
            for (final t in threads) {
              if (t.chatId == chatId) {
                final wpUrl = data['wallpaperUrl']?.toString();
                final wpCol = data['wallpaperColor'];
                final thIdx = data['themeIndex'];
                t.wallpaperPath = (wpUrl != null && wpUrl.isNotEmpty) ? wpUrl : null;
                t.wallpaperColor = wpCol is int
                    ? wpCol
                    : (wpCol != null ? int.tryParse(wpCol.toString()) : null);
                if (thIdx is int) {
                  t.themeIndex = thIdx;
                } else if (thIdx != null) {
                  t.themeIndex = int.tryParse(thIdx.toString()) ?? t.themeIndex;
                }
              }
            }
            notifyListeners();
          }
        });

        ChatSocketService.instance.socket?.on('chat:cleared', (data) {
          if (data is Map) {
            final chatId = data['chatId']?.toString();
            for (final t in threads) {
              if (t.chatId == chatId) {
                t.messages.clear();
                t.preview = '';
                t.unread = 0;
              }
            }
            notifyListeners();
          }
        });

        ChatSocketService.instance.socket?.on('chat:deleted', (data) {
          if (data is Map) {
            final chatId = data['chatId']?.toString();
            threads.removeWhere((t) => t.chatId == chatId);
            notifyListeners();
          }
        });

        ChatSocketService.instance.onGroupUpdated.listen((data) {
          final evName = data['_event']?.toString();
          final groupId = data['groupId']?.toString() ?? data['group']?['id']?.toString();
          final targetUid = data['userId']?.toString();
          final myUid = TokenStorage.instance.userId;
          if (evName == 'group_member_removed' &&
              groupId != null &&
              targetUid != null &&
              targetUid == myUid) {
            threads.removeWhere((t) => t.chatId == groupId);
            notifyListeners();
          } else if (evName == 'group_added' || evName == 'group_created') {
            loadLiveChats();
          }
        });
      }

      final convos = await ChatViewModel.instance.getConversations();
      final peersList = await ChatViewModel.instance.getPeers();
      peers.clear();
      peers.addAll(peersList);

      final liveThreads = <ChatThread>[];

      for (var i = 0; i < convos.length; i++) {
        final c = convos[i];
        final cId = c['id']?.toString();
        if (cId != null && _deletingChatIds.contains(cId)) continue;
        final isGroup = c['kind'] == 'group';
        final peer = c['peer'] as Map<String, dynamic>?;
        final peerId = peer?['id']?.toString();

        final lastMsg = c['lastMessage'] as Map<String, dynamic>?;

        String formattedTime = '';
        if (lastMsg != null && lastMsg['time'] != null) {
          final dt = DateTime.tryParse(lastMsg['time'].toString());
          if (dt != null) {
            final local = dt.toLocal();
            final now = DateTime.now();
            final today = DateTime(now.year, now.month, now.day);
            final yesterday = today.subtract(const Duration(days: 1));
            final msgDay = DateTime(local.year, local.month, local.day);
            if (msgDay == today) {
              formattedTime = formatMessageTime(local);
            } else if (msgDay == yesterday) {
              formattedTime = 'Yesterday';
            } else {
              formattedTime =
                  '${local.day.toString().padLeft(2, '0')}/${local.month.toString().padLeft(2, '0')}/${local.year.toString().substring(2)}';
            }
          } else {
            formattedTime = lastMsg['time'].toString();
          }
        }

        final blockedByMe = peer?['blockedByMe'] == true;
        final blockedByPeer = peer?['blockedByPeer'] == true;

        final rawPreviewBody = lastMsg?['body']?.toString();
        final previewText = (rawPreviewBody != null && rawPreviewBody.isNotEmpty)
            ? formatChatPreviewText(
                lastMsg?['kind']?.toString(),
                rawPreviewBody,
                isMine: lastMsg?['mine'] == true,
              )
            : 'Tap to chat';

        liveThreads.add(
          ChatThread(
            chatId: c['id']?.toString(),
            peerId: peerId,
            isGroup: isGroup,
            name: c['title']?.toString() ?? 'User',
            header: c['title']?.toString() ?? 'User',
            time: formattedTime,
            preview: previewText,
            colorIndex: i % 5,
            phone: peer?['phone']?.toString() ?? '',
            about: peer?['about']?.toString() ?? '',
            photo: c['photoUrl']?.toString() ?? peer?['photoUrl']?.toString(),
            unread: c['unreadCount'] is int ? c['unreadCount'] as int : 0,
            online: (blockedByMe || blockedByPeer) ? false : (peer?['isOnline'] == true),
            lastSeen: (blockedByMe || blockedByPeer)
                ? null
                : (peer?['lastSeen'] != null
                    ? DateTime.tryParse(peer!['lastSeen'].toString())
                    : null),
            onlyAdminsCanSend: c['onlyAdminsCanSend'] == true,
            myRole: c['myRole']?.toString() ?? 'member',
            pinned: c['isPinned'] == true,
            favourite: c['isFavorite'] == true,
            muted: c['isMuted'] == true,
            blocked: blockedByMe,
            blockedByPeer: blockedByPeer,
            wallpaperPath: c['wallpaperUrl']?.toString(),
            wallpaperColor: c['wallpaperColor'] is int
                ? c['wallpaperColor'] as int
                : (c['wallpaperColor'] != null
                    ? int.tryParse(c['wallpaperColor'].toString())
                    : null),
            themeIndex: c['themeIndex'] is int
                ? c['themeIndex'] as int
                : (int.tryParse(c['themeIndex']?.toString() ?? '') ?? 0),
            messages: [],
          ),
        );
      }

      final prefs = await SharedPreferences.getInstance();
      final syncedMuted = <String>[];
      final syncedBlocked = <String>[];
      final syncedPinned = <String>[];
      final syncedFavs = <String>[];

      for (final lt in liveThreads) {
        final idKey = lt.chatId ?? lt.peerId ?? lt.phone;

        if (lt.pinned) {
          if (lt.chatId != null) syncedPinned.add(lt.chatId!);
          if (lt.peerId != null) syncedPinned.add(lt.peerId!);
        }
        if (lt.favourite) {
          if (lt.chatId != null) syncedFavs.add(lt.chatId!);
          if (lt.peerId != null) syncedFavs.add(lt.peerId!);
        }
        if (lt.muted) {
          if (lt.chatId != null) syncedMuted.add(lt.chatId!);
          if (lt.peerId != null) syncedMuted.add(lt.peerId!);
        }
        if (lt.blocked) {
          if (lt.peerId != null) syncedBlocked.add(lt.peerId!);
          if (lt.chatId != null) syncedBlocked.add(lt.chatId!);
        }

        // Local fallback for wallpaper/theme if backend has none
        if (lt.wallpaperPath == null && lt.wallpaperColor == null && idKey.isNotEmpty) {
          final wpPath = prefs.getString('qapp_wallpaper_path_$idKey');
          final wpColor = prefs.getInt('qapp_wallpaper_color_$idKey');
          if (wpPath != null && wpPath.isNotEmpty) lt.wallpaperPath = wpPath;
          if (wpColor != null) lt.wallpaperColor = wpColor;
        }
        if (lt.themeIndex == 0 && idKey.isNotEmpty) {
          final thIdx = prefs.getInt('qapp_theme_idx_$idKey');
          if (thIdx != null) lt.themeIndex = thIdx;
        }

        // Restore custom edited contact name and phone
        final savedName = prefs.getString('qapp_alias_name_$idKey') ??
            (lt.peerId != null ? prefs.getString('qapp_alias_name_${lt.peerId}') : null) ??
            (lt.chatId != null ? prefs.getString('qapp_alias_name_${lt.chatId}') : null);
        final savedPhone = prefs.getString('qapp_alias_phone_$idKey') ??
            (lt.peerId != null ? prefs.getString('qapp_alias_phone_${lt.peerId}') : null) ??
            (lt.chatId != null ? prefs.getString('qapp_alias_phone_${lt.chatId}') : null);
        if (savedName != null && savedName.trim().isNotEmpty) {
          lt.header = savedName.trim();
          lt.name = savedName.trim();
        }
        if (savedPhone != null && savedPhone.trim().isNotEmpty) {
          lt.phone = savedPhone.trim();
        }

        for (final existing in threads) {
          if ((lt.chatId != null && existing.chatId == lt.chatId) ||
              (lt.peerId != null && existing.peerId == lt.peerId)) {
            if (existing.messages.isNotEmpty &&
                lt.preview.isNotEmpty &&
                lt.preview != 'Tap to chat') {
              lt.messages.clear();
              lt.messages.addAll(existing.messages);
            }
            if (existing.unread == 0) {
              lt.unread = 0;
            }
            break;
          }
        }
      }

      await prefs.setStringList('qapp_pinned_chats', syncedPinned.toSet().toList());
      await prefs.setStringList('qapp_favourite_threads', syncedFavs.toSet().toList());
      await prefs.setStringList('qapp_muted_threads', syncedMuted.toSet().toList());
      await prefs.setStringList('qapp_blocked_users', syncedBlocked.toSet().toList());

      if (epoch != _loadEpoch) return;
      threads.clear();
      threads.addAll(
        liveThreads.where((t) => t.chatId == null || !_deletingChatIds.contains(t.chatId)),
      );
      notifyListeners();
    } catch (err) {
      debugPrint('[ChatBook] Error loading live chats: $err');
    }
  }

  Future<String?> _ensureChatId(ChatThread thread) async {
    if (thread.chatId != null && thread.chatId!.isNotEmpty) {
      return thread.chatId;
    }
    if (thread.peerId != null && thread.peerId!.isNotEmpty) {
      final direct = await ChatViewModel.instance.openDirectChat(thread.peerId!);
      final id = direct?['id']?.toString();
      if (id != null && id.isNotEmpty) {
        thread.chatId = id;
        return id;
      }
    }
    return null;
  }

  Iterable<ChatThread> _matchingThreads(ChatThread thread) {
    final chatId = thread.chatId;
    final peerId = thread.peerId;
    return threads.where(
      (t) =>
          identical(t, thread) ||
          (chatId != null && chatId.isNotEmpty && t.chatId == chatId) ||
          (!thread.isGroup &&
              peerId != null &&
              peerId.isNotEmpty &&
              t.peerId == peerId),
    );
  }

  Future<void> togglePin(ChatThread thread) async {
    final next = !thread.pinned;
    thread.pinned = next;
    for (final t in _matchingThreads(thread)) {
      t.pinned = next;
    }
    notifyListeners();
    try {
      final chatId = await _ensureChatId(thread);
      if (chatId != null) {
        await ChatViewModel.instance.setChatPin(chatId, next);
      }
    } catch (e) {
      debugPrint('[ChatBook] togglePin error: $e');
    }
  }

  Future<void> toggleFavourite(ChatThread thread) async {
    final next = !thread.favourite;
    thread.favourite = next;
    for (final t in _matchingThreads(thread)) {
      t.favourite = next;
    }
    notifyListeners();
    try {
      final chatId = await _ensureChatId(thread);
      if (chatId != null) {
        await ChatViewModel.instance.setChatFavorite(chatId, next);
      }
    } catch (e) {
      debugPrint('[ChatBook] toggleFavourite error: $e');
    }
  }

  Future<void> toggleMute(ChatThread thread) async {
    final next = !thread.muted;
    thread.muted = next;
    for (final t in _matchingThreads(thread)) {
      t.muted = next;
    }
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      final muted = prefs.getStringList('qapp_muted_threads') ?? [];
      final keys = [
        if (thread.chatId != null && thread.chatId!.isNotEmpty) thread.chatId!,
        if (thread.peerId != null && thread.peerId!.isNotEmpty) thread.peerId!,
      ];
      if (thread.muted) {
        for (final k in keys) {
          if (!muted.contains(k)) muted.add(k);
        }
      } else {
        for (final k in keys) {
          muted.remove(k);
        }
      }
      await prefs.setStringList('qapp_muted_threads', muted);

      final chatId = await _ensureChatId(thread);
      if (chatId != null) {
        await ChatViewModel.instance.setChatMute(chatId, thread.muted);
      }
    } catch (e) {
      debugPrint('[ChatBook] toggleMute error: $e');
    }
  }

  Future<void> clearChat(ChatThread thread) async {
    final chatId = thread.chatId;
    final peerId = thread.peerId;
    thread.messages.clear();
    thread.preview = '';
    thread.time = '';
    thread.unread = 0;
    for (final t in threads) {
      if (identical(t, thread) ||
          (chatId != null && chatId.isNotEmpty && t.chatId == chatId) ||
          (!thread.isGroup &&
              peerId != null &&
              peerId.isNotEmpty &&
              t.peerId == peerId)) {
        t.messages.clear();
        t.preview = '';
        t.time = '';
        t.unread = 0;
      }
    }
    notifyListeners();
    try {
      if (chatId != null && chatId.isNotEmpty) {
        await ChatViewModel.instance.clearChat(chatId);
      }
    } catch (e) {
      debugPrint('[ChatBook] clearChat error: $e');
    }
  }

  Future<void> deleteChat(ChatThread thread) async {
    final chatId = thread.chatId;
    final peerId = thread.peerId;
    _loadEpoch++;
    thread.messages.clear();
    thread.preview = '';
    thread.time = '';
    thread.unread = 0;
    if (chatId != null && chatId.isNotEmpty) {
      _deletingChatIds.add(chatId);
    }
    threads.removeWhere(
      (t) =>
          identical(t, thread) ||
          (chatId != null && chatId.isNotEmpty && t.chatId == chatId) ||
          (!thread.isGroup &&
              peerId != null &&
              peerId.isNotEmpty &&
              t.peerId == peerId),
    );
    notifyListeners();
    try {
      if (chatId != null && chatId.isNotEmpty) {
        await ChatViewModel.instance.deleteChat(chatId);
      }
    } catch (e) {
      debugPrint('[ChatBook] deleteChat error: $e');
    } finally {
      if (chatId != null && chatId.isNotEmpty) {
        _deletingChatIds.remove(chatId);
      }
    }
  }

  Future<void> updateWallpaper(
    ChatThread thread, {
    String? wallpaperPath,
    int? wallpaperColor,
    int? themeIndex,
  }) async {
    thread.wallpaperPath = wallpaperPath;
    thread.wallpaperColor = wallpaperColor;
    if (themeIndex != null) {
      thread.themeIndex = themeIndex;
    }
    for (final t in _matchingThreads(thread)) {
      t.wallpaperPath = wallpaperPath;
      t.wallpaperColor = wallpaperColor;
      if (themeIndex != null) {
        t.themeIndex = themeIndex;
      }
    }
    notifyListeners();

    try {
      final prefs = await SharedPreferences.getInstance();
      final idKey = thread.chatId ?? thread.peerId ?? thread.phone;
      if (idKey.isNotEmpty) {
        if (wallpaperPath != null && wallpaperPath.isNotEmpty) {
          await prefs.setString('qapp_wallpaper_path_$idKey', wallpaperPath);
        } else {
          await prefs.remove('qapp_wallpaper_path_$idKey');
        }
        if (wallpaperColor != null) {
          await prefs.setInt('qapp_wallpaper_color_$idKey', wallpaperColor);
        } else {
          await prefs.remove('qapp_wallpaper_color_$idKey');
        }
        await prefs.setInt('qapp_theme_idx_$idKey', thread.themeIndex);
      }

      final chatId = await _ensureChatId(thread);
      if (chatId != null) {
        await ChatViewModel.instance.updateWallpaper(
          chatId,
          wallpaperUrl: wallpaperPath,
          wallpaperColor: wallpaperColor,
          themeIndex: thread.themeIndex,
        );
      }
    } catch (e) {
      debugPrint('[ChatBook] updateWallpaper error: $e');
    }
  }

  Future<void> toggleBlock(ChatThread thread) async {
    final next = !thread.blocked;
    thread.blocked = next;
    if (next) {
      thread.online = false;
      thread.lastSeen = null;
      thread.isTyping = false;
    }
    for (final t in _matchingThreads(thread)) {
      t.blocked = next;
      if (next) {
        t.online = false;
        t.lastSeen = null;
        t.isTyping = false;
      }
    }
    notifyListeners();
    try {
      if (thread.peerId != null) {
        final prefs = await SharedPreferences.getInstance();
        final blocked = <String>[];
        for (final t in threads) {
          if (t.blocked) {
            if (t.peerId != null) blocked.add(t.peerId!);
            if (t.chatId != null) blocked.add(t.chatId!);
          }
        }
        await prefs.setStringList('qapp_blocked_users', blocked.toSet().toList());
        if (thread.blocked) {
          await ChatViewModel.instance.blockUser(thread.peerId!);
        } else {
          await ChatViewModel.instance.unblockUser(thread.peerId!);
        }
      }
    } catch (e) {
      debugPrint('[ChatBook] toggleBlock error: $e');
    }
    notifyListeners();
  }

  void add(ChatThread thread) {
    threads.insert(0, thread);
    notifyListeners();
  }

  void remove(ChatThread thread) {
    threads.remove(thread);
    notifyListeners();
  }
}

ChatThread? threadFor(String name) {
  for (final thread in ChatBook.instance.threads) {
    if (thread.name == name || thread.header == name) {
      return thread;
    }
  }
  return null;
}
