import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:qapp/Services/chat_audio_service.dart';
import 'package:qapp/Services/chat_socket_service.dart';
import 'package:qapp/Services/contacts_service.dart';
import 'package:qapp/Services/speech_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:qapp/Utills/app_utils.dart';
import 'package:qapp/Utills/token_storage.dart';
import 'package:qapp/Views/CallModule/group_call_screen.dart';
import 'package:qapp/Views/CallModule/model/call_vm.dart';
import 'package:qapp/Views/CallModule/video_call_screen.dart';
import 'package:qapp/Views/CallModule/voice_call_screen.dart';
import 'package:qapp/Views/ChatModule/contact_screen.dart';
import 'package:qapp/Views/GroupModule/group_qr_sheet.dart';
import 'package:qapp/widgets/message_edit_history_sheet.dart';
import 'package:qapp/Views/ChatModule/model/chat_vm.dart';
import 'package:qapp/Views/GroupModule/model/group_vm.dart';
import 'package:qapp/data/demo_data.dart';
import 'package:qapp/l10n/app_lang.dart';
import 'package:qapp/open_chat_file.dart';
import 'package:qapp/theme/app_theme.dart';
import 'package:qapp/theme/q_route.dart';
import 'package:qapp/widgets/chat_media_bubble.dart';
import 'package:qapp/widgets/pulsing_online_dot.dart';
import 'package:qapp/widgets/q_avatar.dart';
import 'package:qapp/widgets/q_background.dart';
import 'package:qapp/widgets/tick_mark.dart';

class _Pending {
  _Pending(this.name, this.kind, this.bytes, [this.path]);

  final String name;
  final ChatKind kind;
  final Uint8List? bytes;
  final String? path;
}

class ChatOpenScreen extends StatefulWidget {
  const ChatOpenScreen({super.key, required this.thread});

  final ChatThread thread;
  static String? activeChatId;

  @override
  State<ChatOpenScreen> createState() => _ChatOpenScreenState();
}

class _ChatOpenScreenState extends State<ChatOpenScreen>
    with TickerProviderStateMixin {
  final _controller = TextEditingController();
  final _find = TextEditingController();
  final _scroll = ScrollController();
  final _focusNode = FocusNode();
  final _pending = <_Pending>[];
  var _finding = false;
  var _recording = false;
  var _recSeconds = 0;
  Timer? _recTimer;
  ChatMessage? _reply;
  String? _pendingVoicePath;
  int _pendingVoiceSeconds = 0;

  // Speech-to-Text Voice Typing
  bool _isVoiceTyping = false;
  String _baseTextForVoice = '';
  late AnimationController _voiceBlinkCtrl;
  final ValueNotifier<Offset?> _voiceFabNotifier = ValueNotifier<Offset?>(null);
  Offset? _fabDragPos;

  List<ChatMessage> get _messages => widget.thread.messages;
  ChatThread get thread => widget.thread;

  void _toast(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  StreamSubscription? _msgSub;
  StreamSubscription? _msgDeletedSub;
  StreamSubscription? _delivSub;
  StreamSubscription? _readSub;
  StreamSubscription? _onlineSub;
  StreamSubscription? _offlineSub;
  StreamSubscription? _typingSub;
  StreamSubscription? _stopTypingSub;
  StreamSubscription? _reactionSub;
  Timer? _peerTypingTimer;
  bool _peerTyping = false;
  String? _peerTypingName;
  Timer? _stopTypingDebounce;
  bool _isTypingActive = false;

  @override
  void initState() {
    super.initState();
    _voiceBlinkCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 650),
    );
    ChatOpenScreen.activeChatId = widget.thread.chatId ?? widget.thread.peerId;
    widget.thread.unread = 0;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) ChatBook.instance.ping();
    });
    // Snap immediately to bottom (last message) without showing top
    _jumpToEndImmediate();
    Future.delayed(const Duration(milliseconds: 40), () {
      if (mounted) _jumpToEndImmediate();
    });
    Future.delayed(const Duration(milliseconds: 120), () {
      if (mounted) _jumpToEndImmediate();
    });
    Future.delayed(const Duration(milliseconds: 250), () {
      if (mounted) _jumpToEndImmediate();
    });
    _initLiveChat();
  }

  void _initLiveChat() async {
    final thread = widget.thread;
    if (thread.chatId == null && thread.peerId != null) {
      final chat = await ChatViewModel.instance.openDirectChat(thread.peerId!);
      if (chat != null && chat['id'] != null) {
        thread.chatId = chat['id'].toString();
      }
    }

    final chatId = thread.chatId;
    if (chatId != null) {
      ChatSocketService.instance.joinChat(chatId);
      ChatViewModel.instance.markAsRead(chatId);

      // Load messages from PostgreSQL
      final rawMsgs = await ChatViewModel.instance.getMessages(chatId);
      final prefs = await SharedPreferences.getInstance();
      final idKey = thread.chatId ?? thread.peerId ?? thread.phone;
      if (idKey.isNotEmpty &&
          thread.wallpaperPath == null &&
          thread.wallpaperColor == null) {
        final savedWp = prefs.getString('qapp_wallpaper_path_$idKey');
        final savedColor = prefs.getInt('qapp_wallpaper_color_$idKey');
        final savedTheme = prefs.getInt('qapp_theme_idx_$idKey');
        if (savedWp != null && savedWp.isNotEmpty) {
          thread.wallpaperPath = savedWp;
        }
        if (savedColor != null) {
          thread.wallpaperColor = savedColor;
        }
        if (savedTheme != null && thread.themeIndex == 0) {
          thread.themeIndex = savedTheme;
        }
      }

      final starredKeys = prefs.getStringList('qapp_starred_messages') ?? [];
      if (mounted) {
        setState(() {
          thread.messages.clear();
          for (final m in rawMsgs) {
            final tickStr = m['tick']?.toString() ?? 'sent';
            Tick tick = Tick.sent;
            if (tickStr == 'read') {
              tick = Tick.read;
            } else if (tickStr == 'delivered') {
              tick = Tick.delivered;
            }

            final kindStr = m['kind']?.toString() ?? 'text';
            final body = m['body']?.toString() ?? '';
            final rawFile = m['file'] ?? m['fileInfo'];
            final Map<String, dynamic>? fileMap = rawFile is Map
                ? Map<String, dynamic>.from(rawFile)
                : null;
            final fileUrl =
                fileMap?['url']?.toString() ??
                fileMap?['path']?.toString() ??
                (m['file_url']?.toString() ??
                    m['fileUrl']?.toString() ??
                    m['url']?.toString());

            ChatKind kind = ChatKind.text;
            if (kindStr == 'call' || body.startsWith('{"type":"call"')) {
              kind = ChatKind.call;
            } else if (kindStr == 'system') {
              kind = ChatKind.system;
            } else if (kindStr == 'audio' ||
                isAudioUrl(body) ||
                (fileUrl != null && isAudioUrl(fileUrl))) {
              kind = ChatKind.audio;
            } else if (kindStr == 'video' ||
                isVideoUrl(body) ||
                (fileUrl != null && isVideoUrl(fileUrl))) {
              kind = ChatKind.video;
            } else if (kindStr == 'image' ||
                isImageUrl(body) ||
                (fileUrl != null && isImageUrl(fileUrl))) {
              kind = ChatKind.image;
            } else if (kindStr == 'location' || isLocationUrl(body)) {
              kind = ChatKind.location;
            } else if (kindStr == 'document' ||
                kindStr == 'file' ||
                (fileUrl != null && fileUrl.endsWith('.pdf'))) {
              kind = ChatKind.pdf;
            }

            final createdDate =
                DateTime.tryParse(m['createdDate']?.toString() ?? '') ??
                DateTime.now();
            final timeStr = formatMessageTime(createdDate);

            Map<String, String>? reactionsMap;
            final rawRx = m['reactions'];
            if (rawRx is List) {
              reactionsMap = {};
              for (final r in rawRx) {
                if (r is Map && r['userId'] != null && r['reaction'] != null) {
                  reactionsMap[r['userId'].toString()] = r['reaction']
                      .toString();
                }
              }
            } else if (rawRx is Map) {
              reactionsMap = rawRx.map(
                (k, v) => MapEntry(k.toString(), v.toString()),
              );
            }

            thread.messages.add(
              ChatMessage(
                id: m['id']?.toString(),
                clientId: m['clientId']?.toString(),
                senderId:
                    m['senderId']?.toString() ?? m['sender_id']?.toString(),
                senderName:
                    m['senderName']?.toString() ?? m['sender_name']?.toString(),
                text: body,
                mine: m['mine'] == true,
                time: timeStr,
                createdAt: createdDate,
                kind: kind,
                fileUrl: fileUrl,
                tick: tick,
                replyId: m['reply']?['id']?.toString(),
                replyText: m['reply']?['body']?.toString(),
                replyName: m['reply']?['senderName']?.toString(),
                starred: starredKeys.contains(
                  m['id']?.toString() ?? m['clientId']?.toString() ?? '',
                ),
                forwarded: m['forwarded'] == true,
                isEdited: m['isEdited'] == true || m['editedAt'] != null,
                editedAt: m['editedAt'] != null
                    ? DateTime.tryParse(m['editedAt'].toString())
                    : null,
                editCount: (m['editCount'] as num?)?.toInt() ?? 0,
                originalBody: m['originalBody']?.toString(),
                reactions: reactionsMap,
              ),
            );
          }
        });
        _jumpToEndImmediate();
        Future.delayed(const Duration(milliseconds: 60), () {
          if (mounted) _jumpToEndImmediate();
        });
      }
    }

    _msgSub = ChatSocketService.instance.onMessage.listen((msg) {
      final msgChatId = msg['chatId']?.toString();
      final msgSenderId = msg['senderId']?.toString();

      final bool matches;
      if (thread.chatId != null) {
        matches = (msgChatId != null && msgChatId == thread.chatId);
      } else if (!thread.isGroup && thread.peerId != null) {
        matches = (msgSenderId == thread.peerId);
        if (matches && msgChatId != null) {
          thread.chatId = msgChatId;
          ChatSocketService.instance.joinChat(msgChatId);
        }
      } else {
        matches = false;
      }

      if (!matches) return;

      if (thread.chatId == null && msgChatId != null) {
        thread.chatId = msgChatId;
        ChatSocketService.instance.joinChat(msgChatId);
      }

      final serverMsgId = msg['id']?.toString();
      final clientId = msg['clientId']?.toString();
      final currentUserId = TokenStorage.instance.userId;
      final isMine =
          (msgSenderId != null && msgSenderId == currentUserId) ||
          msg['mine'] == true;

      final kindStr = msg['kind']?.toString() ?? 'text';
      final body = msg['body']?.toString() ?? '';
      final rawFile = msg['file'] ?? msg['fileInfo'];
      final Map<String, dynamic>? fileMap = rawFile is Map
          ? Map<String, dynamic>.from(rawFile)
          : null;
      final fileUrl =
          fileMap?['url']?.toString() ??
          fileMap?['path']?.toString() ??
          (msg['file_url']?.toString() ??
              msg['fileUrl']?.toString() ??
              msg['url']?.toString());

      ChatKind kind = ChatKind.text;
      if (kindStr == 'call' || body.startsWith('{"type":"call"')) {
        kind = ChatKind.call;
      } else if (kindStr == 'system') {
        kind = ChatKind.system;
      } else if (kindStr == 'audio' ||
          isAudioUrl(body) ||
          (fileUrl != null && isAudioUrl(fileUrl))) {
        kind = ChatKind.audio;
      } else if (kindStr == 'video' ||
          isVideoUrl(body) ||
          (fileUrl != null && isVideoUrl(fileUrl))) {
        kind = ChatKind.video;
      } else if (kindStr == 'image' ||
          isImageUrl(body) ||
          (fileUrl != null && isImageUrl(fileUrl))) {
        kind = ChatKind.image;
      } else if (kindStr == 'location' || isLocationUrl(body)) {
        kind = ChatKind.location;
      } else if (kindStr == 'document' ||
          kindStr == 'file' ||
          (fileUrl != null && fileUrl.endsWith('.pdf'))) {
        kind = ChatKind.pdf;
      }

      final createdDate =
          DateTime.tryParse(msg['createdDate']?.toString() ?? '') ??
          DateTime.now();
      final timeStr = formatMessageTime(createdDate);

      if (mounted) {
        setState(() {
          final existingIdx = thread.messages.indexWhere(
            (m) =>
                (clientId != null && m.clientId == clientId) ||
                (serverMsgId != null && m.id == serverMsgId),
          );

          if (existingIdx >= 0) {
            final existing = thread.messages[existingIdx];
            existing.id = serverMsgId ?? existing.id;
            if (fileUrl != null) existing.fileUrl = fileUrl;
            if (kind != ChatKind.text) existing.kind = kind;
            existing.createdAt ??= createdDate;
            if (existing.time == null ||
                existing.time == 'Now' ||
                existing.time == 'Just now') {
              existing.time = timeStr;
            }
            final tickStr = msg['tick']?.toString();
            if (tickStr == 'read') {
              existing.tick = Tick.read;
            } else if (tickStr == 'delivered') {
              existing.tick = Tick.delivered;
            } else if (isMine && existing.tick == Tick.sent) {
              existing.tick = Tick.sent;
            }
          } else {
            Map<String, String>? msgRxMap;
            final rawMsgRx = msg['reactions'];
            if (rawMsgRx is List) {
              msgRxMap = {};
              for (final r in rawMsgRx) {
                if (r is Map && r['userId'] != null && r['reaction'] != null) {
                  msgRxMap[r['userId'].toString()] = r['reaction'].toString();
                }
              }
            } else if (rawMsgRx is Map) {
              msgRxMap = rawMsgRx.map(
                (k, v) => MapEntry(k.toString(), v.toString()),
              );
            }

            thread.messages.add(
              ChatMessage(
                id: serverMsgId,
                clientId: clientId,
                senderId: msgSenderId,
                senderName:
                    msg['senderName']?.toString() ??
                    msg['sender']?['name']?.toString(),
                text: body,
                mine: isMine,
                time: timeStr,
                createdAt: createdDate,
                kind: kind,
                fileUrl: fileUrl,
                tick: isMine ? Tick.sent : Tick.delivered,
                replyId:
                    msg['reply']?['id']?.toString() ??
                    msg['replyTo']?.toString(),
                replyText: msg['reply']?['body']?.toString(),
                replyName: msg['reply']?['senderName']?.toString(),
                forwarded: msg['forwarded'] == true,
                reactions: msgRxMap,
              ),
            );
          }
        });

        if (!isMine && thread.chatId != null) {
          ChatSocketService.instance.markRead(thread.chatId!);
        }
        _jumpToEnd();
      }
    });

    _reactionSub = ChatSocketService.instance.onMessageReaction.listen((data) {
      final eventChatId = data['chatId']?.toString();
      final messageId = data['messageId']?.toString();
      if (thread.chatId != null &&
          eventChatId != null &&
          eventChatId != thread.chatId) {
        return;
      }
      if (!mounted) return;
      setState(() {
        for (final m in thread.messages) {
          if (m.id == messageId) {
            final rawReactions = data['reactions'];
            if (rawReactions is List) {
              m.reactions = {};
              for (final r in rawReactions) {
                if (r is Map && r['userId'] != null && r['reaction'] != null) {
                  m.reactions![r['userId'].toString()] = r['reaction']
                      .toString();
                }
              }
            } else if (rawReactions is Map) {
              m.reactions = rawReactions.map(
                (k, v) => MapEntry(k.toString(), v.toString()),
              );
            } else {
              final userId = data['userId']?.toString();
              final userReaction = data['userReaction']?.toString();
              m.reactions ??= {};
              if (userId != null) {
                if (userReaction != null && userReaction.isNotEmpty) {
                  m.reactions![userId] = userReaction;
                } else {
                  m.reactions!.remove(userId);
                }
              }
            }
            break;
          }
        }
      });
    });

    _delivSub = ChatSocketService.instance.onDelivered.listen((data) {
      if (data['chatId']?.toString() == thread.chatId && mounted) {
        final messageId = data['messageId']?.toString();
        setState(() {
          for (final m in thread.messages) {
            if (m.mine &&
                (messageId == null || m.id == messageId) &&
                m.tick == Tick.sent) {
              m.tick = Tick.delivered;
            }
          }
        });
      }
    });

    _readSub = ChatSocketService.instance.onRead.listen((data) {
      if (data['chatId']?.toString() == thread.chatId && mounted) {
        setState(() {
          for (final m in thread.messages) {
            if (m.mine) {
              m.tick = Tick.read;
            }
          }
        });
      }
    });

    _msgDeletedSub = ChatSocketService.instance.onMessageDeleted.listen((data) {
      final messageId = data['messageId']?.toString() ?? data['id']?.toString();
      if (messageId != null && mounted) {
        setState(() {
          for (final m in thread.messages) {
            if (m.id == messageId) {
              m.deleted = true;
              m.fileUrl = null;
              break;
            }
          }
        });
        ChatBook.instance.ping();
      }
    });

    _onlineSub = ChatSocketService.instance.onUserOnline.listen((data) {
      final userId = data['userId']?.toString();
      if (thread.peerId != null &&
          thread.peerId == userId &&
          !thread.blocked &&
          !thread.blockedByPeer &&
          mounted) {
        setState(() {
          thread.online = true;
        });
      }
    });

    _offlineSub = ChatSocketService.instance.onUserOffline.listen((data) {
      final userId = data['userId']?.toString();
      if (thread.peerId != null && thread.peerId == userId && mounted) {
        setState(() {
          thread.online = false;
        });
      }
    });

    _typingSub = ChatSocketService.instance.onTyping.listen((data) {
      final eventChatId = data['chatId']?.toString();
      final eventUserId = data['userId']?.toString();
      final currentUserId = TokenStorage.instance.userId;

      if (eventUserId != null && eventUserId == currentUserId) return;

      final bool matches;
      if (thread.chatId != null) {
        matches = (eventChatId != null && eventChatId == thread.chatId);
      } else if (!thread.isGroup && thread.peerId != null) {
        matches = (eventUserId == thread.peerId);
      } else {
        matches = false;
      }

      if (matches && mounted) {
        setState(() {
          _peerTyping = true;
          _peerTypingName = data['userName']?.toString();
        });
        _peerTypingTimer?.cancel();
        _peerTypingTimer = Timer(const Duration(milliseconds: 3500), () {
          if (mounted) {
            setState(() {
              _peerTyping = false;
              _peerTypingName = null;
            });
          }
        });
        _jumpToEndImmediate();
        Future.delayed(const Duration(milliseconds: 60), () {
          if (mounted) _jumpToEndImmediate();
        });
      }
    });

    _stopTypingSub = ChatSocketService.instance.onStopTyping.listen((data) {
      final eventChatId = data['chatId']?.toString();
      final eventUserId = data['userId']?.toString();
      final currentUserId = TokenStorage.instance.userId;

      if (eventUserId != null && eventUserId == currentUserId) return;

      final bool matches;
      if (thread.chatId != null) {
        matches = (eventChatId != null && eventChatId == thread.chatId);
      } else if (!thread.isGroup && thread.peerId != null) {
        matches = (eventUserId == thread.peerId);
      } else {
        matches = false;
      }

      if (matches && mounted) {
        _peerTypingTimer?.cancel();
        setState(() {
          _peerTyping = false;
          _peerTypingName = null;
        });
      }
    });
  }

  @override
  void dispose() {
    ChatOpenScreen.activeChatId = null;
    _msgSub?.cancel();
    _msgDeletedSub?.cancel();
    _delivSub?.cancel();
    _readSub?.cancel();
    _onlineSub?.cancel();
    _offlineSub?.cancel();
    _typingSub?.cancel();
    _stopTypingSub?.cancel();
    _reactionSub?.cancel();
    _peerTypingTimer?.cancel();
    _stopTypingDebounce?.cancel();
    _recTimer?.cancel();
    ChatAudioService.instance.stop();
    if (_recording) {
      const MethodChannel('qapp/audio').invokeMethod<String>('cancel');
    }
    if (_isVoiceTyping) {
      SpeechService.instance.stopListening();
    }
    _voiceFabNotifier.dispose();
    _voiceBlinkCtrl.dispose();
    _controller.dispose();
    _find.dispose();
    _scroll.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _onInputChanged(String text) {
    final thread = widget.thread;
    if (thread.blocked) return;

    if (text.trim().isNotEmpty) {
      if (!_isTypingActive) {
        _isTypingActive = true;
        if (thread.chatId != null) {
          ChatSocketService.instance.sendTyping(thread.chatId!, thread.peerId);
        }
      }
      _stopTypingDebounce?.cancel();
      _stopTypingDebounce = Timer(const Duration(milliseconds: 2500), () {
        _isTypingActive = false;
        if (thread.chatId != null) {
          ChatSocketService.instance.sendStopTyping(
            thread.chatId!,
            thread.peerId,
          );
        }
      });
    } else {
      if (_isTypingActive) {
        _isTypingActive = false;
        _stopTypingDebounce?.cancel();
        if (thread.chatId != null) {
          ChatSocketService.instance.sendStopTyping(
            thread.chatId!,
            thread.peerId,
          );
        }
      }
    }
  }

  void _onSlideReply(ChatMessage message) {
    HapticFeedback.lightImpact();
    setState(() {
      _reply = message;
    });
    _focusNode.requestFocus();
  }

  void _push(ChatMessage message) async {
    final thread = widget.thread;
    final clientId =
        'c_${DateTime.now().millisecondsSinceEpoch}_${message.hashCode}';
    message.clientId = clientId;
    message.createdAt ??= DateTime.now();
    if (message.time == null ||
        message.time!.isEmpty ||
        message.time == 'Now' ||
        message.time == 'Just now') {
      message.time = formatMessageTime(message.createdAt);
    }

    thread.messages.add(message);
    thread.preview = message.kind == ChatKind.location
        ? '📍 Location'
        : (message.kind == ChatKind.image
              ? '📷 Photo'
              : (message.kind == ChatKind.video
                    ? '🎥 Video'
                    : (message.kind == ChatKind.audio
                          ? '🎤 Voice'
                          : message.text)));
    thread.time = message.time ?? S.of(context).now;
    ChatBook.instance.ping();

    // Ensure direct chat exists in database if not created yet
    if (thread.chatId == null && thread.peerId != null) {
      final direct = await ChatViewModel.instance.openDirectChat(
        thread.peerId!,
      );
      if (direct != null && direct['id'] != null) {
        thread.chatId = direct['id'].toString();
        ChatSocketService.instance.joinChat(thread.chatId!);
      }
    }

    Map<String, dynamic>? fileInfo;
    final uploadType = message.kind == ChatKind.video
        ? 'video'
        : (message.kind == ChatKind.audio
              ? 'audio'
              : (message.kind == ChatKind.pdf || message.kind == ChatKind.doc
                    ? 'document'
                    : 'image'));

    if (message.bytes != null && message.bytes!.isNotEmpty) {
      try {
        final uploaded = await ChatViewModel.instance.uploadMedia(
          bytes: message.bytes!,
          fileName: message.text.isNotEmpty ? message.text : 'file_$clientId',
          type: uploadType,
        );
        if (uploaded != null) {
          if (uploaded['file'] is Map) {
            fileInfo = Map<String, dynamic>.from(uploaded['file'] as Map);
          } else if (uploaded['media'] is Map) {
            fileInfo = Map<String, dynamic>.from(uploaded['media'] as Map);
          } else if (uploaded['data'] is Map) {
            fileInfo = Map<String, dynamic>.from(uploaded['data'] as Map);
          } else {
            fileInfo = Map<String, dynamic>.from(uploaded);
          }
          final extractedUrl =
              fileInfo['url']?.toString() ??
              fileInfo['path']?.toString() ??
              uploaded['url']?.toString() ??
              uploaded['file_url']?.toString();
          if (extractedUrl != null) {
            message.fileUrl = extractedUrl;
            fileInfo['url'] ??= extractedUrl;
          }
          if (mounted) setState(() {});
        }
      } catch (e) {
        debugPrint('Media upload error: $e');
      }
    } else if (message.path != null && File(message.path!).existsSync()) {
      try {
        final bytes = await File(message.path!).readAsBytes();
        final name = File(message.path!).uri.pathSegments.last;
        final uploaded = await ChatViewModel.instance.uploadMedia(
          bytes: bytes,
          fileName: name,
          type: uploadType,
        );
        if (uploaded != null) {
          if (uploaded['file'] is Map) {
            fileInfo = Map<String, dynamic>.from(uploaded['file'] as Map);
          } else if (uploaded['media'] is Map) {
            fileInfo = Map<String, dynamic>.from(uploaded['media'] as Map);
          } else if (uploaded['data'] is Map) {
            fileInfo = Map<String, dynamic>.from(uploaded['data'] as Map);
          } else {
            fileInfo = Map<String, dynamic>.from(uploaded);
          }
          final extractedUrl =
              fileInfo['url']?.toString() ??
              fileInfo['path']?.toString() ??
              uploaded['url']?.toString() ??
              uploaded['file_url']?.toString();
          if (extractedUrl != null) {
            message.fileUrl = extractedUrl;
            fileInfo['url'] ??= extractedUrl;
          }
          if (mounted) setState(() {});
        }
      } catch (e) {
        debugPrint('Media file upload error: $e');
      }
    }

    final isMedia =
        message.kind == ChatKind.image ||
        message.kind == ChatKind.video ||
        message.kind == ChatKind.audio ||
        message.kind == ChatKind.pdf ||
        message.kind == ChatKind.doc;

    if (isMedia && fileInfo == null) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Media upload failed. Please check internet and try again.',
            ),
            backgroundColor: Colors.redAccent,
          ),
        );
      }
      return;
    }

    if (fileInfo != null) {
      fileInfo['kind'] ??= uploadType;
    }

    final kindStr = message.kind == ChatKind.location
        ? 'location'
        : (message.kind == ChatKind.image
              ? 'image'
              : (message.kind == ChatKind.video
                    ? 'video'
                    : (message.kind == ChatKind.audio
                          ? 'audio'
                          : (message.kind == ChatKind.pdf
                                ? 'document'
                                : 'text'))));

    if (thread.chatId != null) {
      if (ChatSocketService.instance.isConnected) {
        ChatSocketService.instance.sendMessage(
          chatId: thread.chatId!,
          recipientId: thread.peerId,
          clientId: clientId,
          body: message.text,
          kind: kindStr,
          replyTo: message.replyId,
          file: fileInfo,
        );
      } else {
        ChatViewModel.instance.sendMessage(
          thread.chatId!,
          clientId: clientId,
          body: message.text,
          kind: kindStr,
          replyTo: message.replyId,
          fileInfo: fileInfo,
        );
      }
    }
  }

  void _send() {
    if (widget.thread.blocked || widget.thread.blockedByPeer) {
      _toast(
        widget.thread.blocked
            ? 'Aapne is user ko block kar rakha hai.'
            : 'You cannot send messages to this contact.',
      );
      return;
    }
    if (_isVoiceTyping) {
      _stopVoiceTyping();
    }
    if (_pendingVoicePath != null) {
      _sendPendingVoice();
    }
    final text = _controller.text.trim();
    if (text.isEmpty && _pending.isEmpty) {
      return;
    }

    if (_isTypingActive) {
      _isTypingActive = false;
      _stopTypingDebounce?.cancel();
      if (widget.thread.chatId != null) {
        ChatSocketService.instance.sendStopTyping(
          widget.thread.chatId!,
          widget.thread.peerId,
        );
      }
    }

    final s = S.of(context);
    final now = DateTime.now();
    final timeStr = formatMessageTime(now);

    setState(() {
      for (final item in _pending) {
        _push(
          ChatMessage(
            text: item.name,
            mine: true,
            time: timeStr,
            createdAt: now,
            kind: item.kind,
            bytes: item.bytes,
            path: item.path,
            tick: Tick.sent,
          ),
        );
      }
      if (text.isNotEmpty) {
        _push(
          ChatMessage(
            text: text,
            mine: true,
            time: timeStr,
            createdAt: now,
            tick: Tick.sent,
            replyId: _reply?.id,
            replyName: _reply == null
                ? null
                : (_reply!.mine ? s.you : widget.thread.name),
            replyText: _reply?.deleted == true ? s.deletedMsg : _reply?.text,
          ),
        );
      }
      _pending.clear();
      _reply = null;
      _controller.clear();
    });
    _jumpToEnd();
  }

  void _jumpToEndImmediate() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scroll.hasClients) return;
      _scroll.jumpTo(_scroll.position.maxScrollExtent);
    });
  }

  void _jumpToEnd({bool immediate = false}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scroll.hasClients) {
        return;
      }
      if (immediate) {
        _scroll.jumpTo(_scroll.position.maxScrollExtent);
      } else {
        _scroll.animateTo(
          _scroll.position.maxScrollExtent,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOut,
        );
      }
    });
  }

  void _headerAction(String value) {
    final thread = widget.thread;
    switch (value) {
      case 'group_qr':
        if (thread.chatId != null && thread.chatId!.isNotEmpty) {
          GroupQrSheet.show(
            context,
            groupId: thread.chatId!,
            groupTitle: thread.header,
            isAdmin: true,
          );
        }
        return;
      case 'edit_contact':
        _showEditContactDialog();
        return;
      case 'pin':
        ChatBook.instance.togglePin(thread);
        setState(() {});
        return;
      case 'mute':
        ChatBook.instance.toggleMute(thread);
        setState(() {});
        return;
      case 'theme':
        _openWallpaperThemeSheet();
        return;
      case 'export':
        _exportChat();
        return;
      case 'clear':
        _confirmClearChat();
        return;
      case 'block':
        if (thread.blocked) {
          _confirmUnblock(thread);
        } else {
          showWhatsAppBlockDialog(
            context,
            thread,
            onBlocked: () {
              if (mounted) setState(() {});
            },
          );
        }
        return;
      case 'delete':
        _confirmDeleteChat();
        return;
    }
    ChatBook.instance.ping();
  }

  Future<void> _confirmDeleteChat() async {
    final s = S.of(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.card,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(s.deleteChat, style: TextStyle(color: AppColors.ink, fontWeight: FontWeight.w700)),
        content: Text(s.deleteAsk, style: TextStyle(color: AppColors.inkSoft)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(s.cancel, style: TextStyle(color: AppColors.faint)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.redAccent),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(s.yes, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await ChatBook.instance.deleteChat(widget.thread);
    if (mounted) {
      _toast('Chat deleted');
      Navigator.of(context).pop();
    }
  }

  Future<void> _startCallFromChat(bool isVideo) async {
    final thread = widget.thread;
    final s = S.of(context);

    if (thread.blocked) {
      final unblock = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: AppColors.card,
          title: Text('Unblock ${thread.name}?', style: TextStyle(color: AppColors.ink)),
          content: Text(
            'Unblock ${thread.name} to place a ${isVideo ? "video" : "voice"} call.',
            style: TextStyle(color: AppColors.inkSoft),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(s.cancel)),
            TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Unblock', style: TextStyle(color: AppColors.accent, fontWeight: FontWeight.bold)),
            ),
          ],
        ),
      );
      if (unblock != true || !mounted) return;
      await ChatBook.instance.toggleBlock(thread);
      if (!mounted) return;
    }

    if (thread.blockedByPeer) {
      _toast('You cannot call this contact.');
      return;
    }

    if (thread.isGroup || (thread.phone.trim().isEmpty && thread.peerId == null)) {
      if (thread.chatId == null) {
        _toast('Group details not ready yet');
        return;
      }
      final details = await GroupViewModel.instance.getGroupDetails(thread.chatId!);
      final members = (details?['members'] as List? ?? []);
      final myId = TokenStorage.instance.userId;
      final recipientIds = members
          .map((m) => (m['userId'] ?? m['id'])?.toString() ?? '')
          .where((id) => id.isNotEmpty && id != myId)
          .toList();
      if (recipientIds.isEmpty) {
        _toast('No other group members to call');
        return;
      }
      String roomId = 'group_${DateTime.now().millisecondsSinceEpoch}';
      String? callId;
      String? token;
      try {
        final res = await CallViewModel.instance.initiateGroupCall(
          recipientIds: recipientIds,
          chatId: thread.chatId,
          callType: isVideo ? 'video' : 'voice',
          groupName: thread.header,
        );
        if (res != null) {
          callId = (res['callId'] ?? res['call_id'] ?? res['id'])?.toString();
          roomId = (res['roomId'] ??
                  res['room_id'] ??
                  res['channelName'] ??
                  callId)
              ?.toString() ??
              roomId;
          token = res['token']?.toString();
        } else {
          ChatSocketService.instance.initiateAgoraCall(
            channelName: roomId,
            callType: isVideo ? 'video' : 'voice',
            isGroup: true,
            recipientIds: recipientIds,
            callId: roomId,
          );
        }
      } catch (_) {
        ChatSocketService.instance.initiateAgoraCall(
          channelName: roomId,
          callType: isVideo ? 'video' : 'voice',
          isGroup: true,
          recipientIds: recipientIds,
          callId: roomId,
        );
      }
      if (!mounted) return;
      Navigator.of(context).push(
        qRoute(
          GroupCallScreen(
            groupName: thread.header,
            roomId: roomId,
            callId: callId,
            chatId: thread.chatId,
            token: token,
            participantIds: recipientIds,
            isVideo: isVideo,
          ),
        ),
      );
      return;
    }

    Navigator.of(context).push(
      qRoute(
        isVideo
            ? VideoCallScreen(
                name: thread.header,
                colorIndex: thread.colorIndex,
                photo: thread.photo,
                status: s.callStatus(thread.header),
                recipientId: thread.peerId,
                chatId: thread.chatId,
              )
            : VoiceCallScreen(
                name: thread.header,
                colorIndex: thread.colorIndex,
                photo: thread.photo,
                status: s.callStatus(thread.header),
                recipientId: thread.peerId,
                chatId: thread.chatId,
              ),
      ),
    );
  }

  Future<void> _showEditContactDialog() async {
    final thread = widget.thread;
    final nameCtrl = TextEditingController(
      text: thread.header.isNotEmpty ? thread.header : thread.name,
    );
    final phoneCtrl = TextEditingController(text: thread.phone);

    final updated = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.card,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: AppColors.accent.withValues(alpha: 0.12),
                shape: BoxShape.circle,
              ),
              child: const Icon(Icons.person_outline_rounded, color: AppColors.accent, size: 22),
            ),
            const SizedBox(width: 12),
            Text(
              'Edit Contact',
              style: TextStyle(
                color: AppColors.ink,
                fontWeight: FontWeight.w700,
                fontSize: 18,
              ),
            ),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Name',
              style: TextStyle(
                color: AppColors.inkSoft,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 6),
            TextField(
              controller: nameCtrl,
              autofocus: true,
              style: TextStyle(color: AppColors.ink, fontSize: 15),
              decoration: InputDecoration(
                hintText: 'Enter contact name',
                hintStyle: TextStyle(color: AppColors.inkSoft.withValues(alpha: 0.5)),
                prefixIcon: const Icon(Icons.badge_outlined, color: AppColors.accent, size: 20),
                filled: true,
                fillColor: AppColors.background,
                contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide(color: AppColors.line),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide(color: AppColors.line),
                ),
                focusedBorder: const OutlineInputBorder(
                  borderRadius: BorderRadius.all(Radius.circular(12)),
                  borderSide: BorderSide(color: AppColors.accent, width: 1.8),
                ),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              'Phone Number',
              style: TextStyle(
                color: AppColors.inkSoft,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 6),
            TextField(
              controller: phoneCtrl,
              keyboardType: TextInputType.phone,
              style: TextStyle(color: AppColors.ink, fontSize: 15),
              decoration: InputDecoration(
                hintText: 'Enter phone number',
                hintStyle: TextStyle(color: AppColors.inkSoft.withValues(alpha: 0.5)),
                prefixIcon: const Icon(Icons.phone_outlined, color: AppColors.accent, size: 20),
                filled: true,
                fillColor: AppColors.background,
                contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide(color: AppColors.line),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide(color: AppColors.line),
                ),
                focusedBorder: const OutlineInputBorder(
                  borderRadius: BorderRadius.all(Radius.circular(12)),
                  borderSide: BorderSide(color: AppColors.accent, width: 1.8),
                ),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(
              S.of(context).cancel,
              style: TextStyle(color: AppColors.inkSoft, fontWeight: FontWeight.w600),
            ),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.accent,
              foregroundColor: Colors.black,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
            ),
            onPressed: () {
              if (nameCtrl.text.trim().isEmpty) return;
              Navigator.pop(ctx, true);
            },
            child: const Text('Save', style: TextStyle(fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );

    if (updated == true && mounted) {
      final newName = nameCtrl.text.trim();
      final newPhone = phoneCtrl.text.trim();
      if (newName.isNotEmpty) {
        setState(() {
          thread.header = newName;
          thread.name = newName;
          if (newPhone.isNotEmpty) {
            thread.phone = newPhone;
          }
        });

        for (final t in ChatBook.instance.threads) {
          final samePeer = thread.peerId != null &&
              thread.peerId!.isNotEmpty &&
              t.peerId == thread.peerId;
          final sameChat = thread.chatId != null &&
              thread.chatId!.isNotEmpty &&
              t.chatId == thread.chatId;
          if (samePeer || sameChat) {
            t.header = newName;
            t.name = newName;
            if (newPhone.isNotEmpty) {
              t.phone = newPhone;
            }
          }
        }

        // Persist alias locally for instant offline UI AND permanently in PostgreSQL
        try {
          final prefs = await SharedPreferences.getInstance();
          final idKey = thread.chatId ?? thread.peerId ?? thread.phone;
          if (idKey.isNotEmpty) {
            await prefs.setString('qapp_alias_name_$idKey', newName);
            if (newPhone.isNotEmpty) {
              await prefs.setString('qapp_alias_phone_$idKey', newPhone);
            }
          }
          if (thread.peerId != null && thread.peerId!.isNotEmpty) {
            await prefs.setString('qapp_alias_name_${thread.peerId}', newName);
            if (newPhone.isNotEmpty) {
              await prefs.setString('qapp_alias_phone_${thread.peerId}', newPhone);
            }
          }
          if (thread.chatId != null && thread.chatId!.isNotEmpty) {
            await prefs.setString('qapp_alias_name_${thread.chatId}', newName);
            if (newPhone.isNotEmpty) {
              await prefs.setString('qapp_alias_phone_${thread.chatId}', newPhone);
            }
          }
        } catch (_) {}

        ChatBook.instance.ping();

        final savedRemote = await ChatViewModel.instance.saveContactAlias(
          peerId: thread.peerId,
          chatId: thread.chatId,
          customName: newName,
          customPhone: newPhone.isNotEmpty ? newPhone : null,
        );
        if (savedRemote) {
          unawaited(ChatBook.instance.loadLiveChats());
          if (mounted) _toast('Contact saved permanently');
        } else {
          if (mounted) _toast('Saved locally (sync pending)');
        }
      }
    }
    nameCtrl.dispose();
    phoneCtrl.dispose();
  }

  Future<void> _confirmClearChat() async {
    final s = S.of(context);
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.card,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(
          s.clearChat,
          style: TextStyle(color: AppColors.ink, fontWeight: FontWeight.w700),
        ),
        content: Text(
          'Are you sure you want to clear message history in this chat?',
          style: TextStyle(color: AppColors.inkSoft),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(s.cancel, style: TextStyle(color: AppColors.faint)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.redAccent),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(
              s.yes,
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
        ],
      ),
    );

    if (confirm != true || !mounted) return;

    await ChatBook.instance.clearChat(widget.thread);
    if (mounted) {
      setState(() {
        widget.thread.messages.clear();
      });
      _toast('Chat history cleared');
    }
  }

  Future<void> _exportChat() async {
    final s = S.of(context);
    String text = '';
    final chatId = widget.thread.chatId;
    if (chatId != null && chatId.isNotEmpty) {
      try {
        final exported = await ChatViewModel.instance.exportChat(chatId);
        if (exported != null && exported['text'] != null) {
          text = exported['text'].toString();
        }
      } catch (_) {}
    }

    if (text.isEmpty) {
      final buffer = StringBuffer();
      buffer.writeln('Qapp Chat Export: ${widget.thread.name}');
      buffer.writeln(
        'Date: ${DateTime.now().toLocal().toString().split('.')[0]}',
      );
      buffer.writeln('----------------------------------------');
      for (final message in widget.thread.messages) {
        final who = message.mine ? s.you : widget.thread.name;
        final timeStr = message.time ?? '';
        buffer.writeln('[$timeStr] $who: ${message.text}');
      }
      buffer.writeln('----------------------------------------');
      buffer.writeln('Total messages: ${widget.thread.messages.length}');
      text = buffer.toString();
    }

    await Clipboard.setData(ClipboardData(text: text));

    try {
      await const MethodChannel('qapp/open_file').invokeMethod('share', {
        'text': text,
        'title': 'Export Chat - ${widget.thread.name}',
      });
    } catch (_) {}

    if (mounted) {
      _toast('Chat exported and copied to clipboard');
    }
  }

  Future<void> _openWallpaperThemeSheet() async {
    final thread = widget.thread;
    final solidColors = [
      (0xFF0B141A, 'Default Dark (WhatsApp)'),
      (0xFF0D2818, 'Olive Green'),
      (0xFF0B1E2D, 'Midnight Navy'),
      (0xFF1F1A17, 'Warm Espresso'),
      (0xFF181818, 'Charcoal Black'),
      (0xFF1E172B, 'Plum Purple'),
      (0xFF054C44, 'Classic Teal'),
    ];

    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (ctx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(
                      color: AppColors.faint.withValues(alpha: 0.3),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  'Chat Wallpaper & Theme',
                  style: TextStyle(
                    color: AppColors.ink,
                    fontWeight: FontWeight.w800,
                    fontSize: 18,
                  ),
                ),
                const SizedBox(height: 16),
                Material(
                  color: AppColors.card,
                  borderRadius: BorderRadius.circular(14),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(14),
                    onTap: () async {
                      Navigator.pop(ctx);
                      final file = await FilePicker.pickFile(
                        type: FileType.image,
                      );
                      if (file != null && file.path != null) {
                        setState(() {
                          thread.wallpaperPath = file.path;
                          thread.wallpaperColor = null;
                        });
                        ChatBook.instance.ping();
                        _toast('Updating wallpaper...');
                        String effectivePath = file.path!;
                        try {
                          final bytes = await File(file.path!).readAsBytes();
                          final uploaded = await ChatViewModel.instance.uploadMedia(
                            bytes: bytes,
                            fileName:
                                'wp_${DateTime.now().millisecondsSinceEpoch}.jpg',
                            type: 'image',
                          );
                          final uploadedUrl = uploaded?['file']?['url']?.toString() ??
                              uploaded?['url']?.toString();
                          if (uploadedUrl != null && uploadedUrl.isNotEmpty) {
                            effectivePath = uploadedUrl;
                          }
                        } catch (_) {}
                        await ChatBook.instance.updateWallpaper(
                          thread,
                          wallpaperPath: effectivePath,
                          wallpaperColor: null,
                          themeIndex: thread.themeIndex,
                        );
                        if (mounted) setState(() {});
                        _toast('Wallpaper updated!');
                      }
                    },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 14,
                      ),
                      child: Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              color: AppColors.accent.withValues(alpha: 0.15),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: const Icon(
                              Icons.photo_library_rounded,
                              color: AppColors.accent,
                              size: 22,
                            ),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Choose from Gallery',
                                  style: TextStyle(
                                    color: AppColors.ink,
                                    fontWeight: FontWeight.w700,
                                    fontSize: 15,
                                  ),
                                ),
                                Text(
                                  'Set custom image as chat wallpaper',
                                  style: TextStyle(
                                    color: AppColors.faint,
                                    fontSize: 12,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Icon(
                            Icons.chevron_right_rounded,
                            color: AppColors.faint,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  'Solid Wallpaper Colors',
                  style: TextStyle(
                    color: AppColors.inkSoft,
                    fontWeight: FontWeight.w700,
                    fontSize: 14,
                  ),
                ),
                const SizedBox(height: 12),
                SizedBox(
                  height: 52,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: solidColors.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 12),
                    itemBuilder: (ctx, i) {
                      final c = solidColors[i];
                      final isSelected =
                          thread.wallpaperPath == null &&
                          (thread.wallpaperColor == c.$1 ||
                              (thread.wallpaperColor == null && i == 0));
                      return GestureDetector(
                        onTap: () {
                          final chosenColor = c.$1;
                          Navigator.pop(ctx);
                          setState(() {
                            thread.wallpaperPath = null;
                            thread.wallpaperColor = chosenColor;
                            thread.themeIndex = i;
                          });
                          ChatBook.instance.updateWallpaper(
                            thread,
                            wallpaperPath: null,
                            wallpaperColor: chosenColor,
                            themeIndex: i,
                          );
                          _toast('Wallpaper color applied');
                        },
                        child: Container(
                          width: 48,
                          height: 48,
                          decoration: BoxDecoration(
                            color: Color(c.$1),
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: isSelected
                                  ? AppColors.accent
                                  : Colors.white24,
                              width: isSelected ? 3 : 1,
                            ),
                            boxShadow: isSelected
                                ? [
                                    BoxShadow(
                                      color: AppColors.accent.withValues(
                                        alpha: 0.4,
                                      ),
                                      blurRadius: 8,
                                    ),
                                  ]
                                : null,
                          ),
                          child: isSelected
                              ? const Icon(
                                  Icons.check_rounded,
                                  color: AppColors.accent,
                                  size: 24,
                                )
                              : null,
                        ),
                      );
                    },
                  ),
                ),
                const SizedBox(height: 16),
                if (thread.wallpaperPath != null ||
                    thread.wallpaperColor != null)
                  Center(
                    child: TextButton.icon(
                      icon: Icon(
                        Icons.refresh_rounded,
                        color: AppColors.faint,
                        size: 18,
                      ),
                      label: Text(
                        'Reset to Default Wallpaper',
                        style: TextStyle(color: AppColors.faint),
                      ),
                      onPressed: () {
                        Navigator.pop(ctx);
                        setState(() {
                          thread.wallpaperPath = null;
                          thread.wallpaperColor = null;
                          thread.themeIndex = 0;
                        });
                        ChatBook.instance.updateWallpaper(
                          thread,
                          wallpaperPath: null,
                          wallpaperColor: null,
                          themeIndex: 0,
                        );
                        _toast('Wallpaper reset to default');
                      },
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _toggleMessageReaction(ChatMessage message, String emoji) async {
    final msgId = message.id;
    if (msgId == null) return;
    final currentUserId = TokenStorage.instance.userId;
    setState(() {
      message.reactions ??= {};
      if (message.reactions![currentUserId] == emoji) {
        message.reactions!.remove(currentUserId);
      } else {
        message.reactions![currentUserId] = emoji;
      }
    });
    try {
      await ChatViewModel.instance.toggleReaction(msgId, emoji);
    } catch (e) {
      debugPrint('Reaction error: $e');
    }
  }

  Future<void> _toggleStar(ChatMessage message) async {
    setState(() => message.starred = !message.starred);
    try {
      final prefs = await SharedPreferences.getInstance();
      final starredKeys = prefs.getStringList('qapp_starred_messages') ?? [];
      final key =
          message.id ??
          message.clientId ??
          '${message.text}_${message.createdAt?.millisecondsSinceEpoch}';
      if (message.starred) {
        if (!starredKeys.contains(key)) starredKeys.add(key);
      } else {
        starredKeys.remove(key);
      }
      await prefs.setStringList('qapp_starred_messages', starredKeys);
    } catch (_) {}
  }

  Future<void> _showEditMessageDialog(ChatMessage message) async {
    final controller = TextEditingController(text: message.text);
    final updated = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.card,
        title: Text('Edit Message', style: TextStyle(color: AppColors.ink)),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLines: 4,
          minLines: 1,
          style: TextStyle(color: AppColors.ink),
          decoration: const InputDecoration(hintText: 'Update your message...'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, controller.text.trim()),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (updated == null || updated.isEmpty || updated == message.text || message.id == null) {
      return;
    }
    final res = await ChatViewModel.instance.editMessage(message.id!, updated);
    if (res != null && mounted) {
      setState(() {
        message.originalBody ??= message.text;
        message.text = res['body']?.toString() ?? updated;
        message.isEdited = true;
        message.editCount = (res['edit_count'] as num?)?.toInt() ?? (message.editCount + 1);
        message.editedAt = DateTime.now();
      });
    }
  }

  void _messageMenu(ChatMessage message) {
    final s = S.of(context);
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppColors.card,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (sheet) {
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (!message.deleted && message.id != null)
                Container(
                  margin: const EdgeInsets.fromLTRB(16, 14, 16, 8),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.background,
                    borderRadius: BorderRadius.circular(30),
                    border: Border.all(color: Colors.white12),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.25),
                        blurRadius: 10,
                        offset: const Offset(0, 3),
                      ),
                    ],
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      for (final emoji in ['👍', '❤️', '😂', '😮', '😢', '🙏'])
                        GestureDetector(
                          onTap: () {
                            Navigator.pop(sheet);
                            _toggleMessageReaction(message, emoji);
                          },
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            child: Text(
                              emoji,
                              style: const TextStyle(fontSize: 26),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              if (message.mine &&
                  !message.deleted &&
                  message.kind == ChatKind.text &&
                  message.id != null)
                ListTile(
                  leading: Icon(Icons.edit_rounded, color: AppColors.ink),
                  title: Text(
                    'Edit message',
                    style: TextStyle(
                      color: AppColors.ink,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  onTap: () {
                    Navigator.pop(sheet);
                    _showEditMessageDialog(message);
                  },
                ),
              if (message.isEdited && message.id != null)
                ListTile(
                  leading: Icon(Icons.history_rounded, color: AppColors.accent),
                  title: Text(
                    'Edit History (${message.editCount > 0 ? message.editCount : 1})',
                    style: TextStyle(
                      color: AppColors.ink,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  onTap: () {
                    Navigator.pop(sheet);
                    MessageEditHistorySheet.show(
                      context,
                      messageId: message.id!,
                      currentText: message.text,
                      isMine: message.mine,
                      initialOriginalBody: message.originalBody,
                      initialEditCount: message.editCount,
                    );
                  },
                ),
              ListTile(
                leading: Icon(Icons.star_rounded, color: AppColors.ink),
                title: Text(
                  s.starred,
                  style: TextStyle(
                    color: AppColors.ink,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                onTap: () {
                  _toggleStar(message);
                  Navigator.pop(sheet);
                },
              ),
              if (!message.deleted)
                ListTile(
                  leading: Icon(Icons.forward_rounded, color: AppColors.ink),
                  title: Text(
                    s.forward,
                    style: TextStyle(
                      color: AppColors.ink,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  onTap: () {
                    Navigator.pop(sheet);
                    _forward(message);
                  },
                ),
              if (!message.deleted)
                ListTile(
                  leading: Icon(Icons.copy_rounded, color: AppColors.ink),
                  title: Text(
                    'Copy',
                    style: TextStyle(
                      color: AppColors.ink,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  onTap: () {
                    Clipboard.setData(ClipboardData(text: message.text));
                    Navigator.pop(sheet);
                  },
                ),
              if (!message.deleted)
                ListTile(
                  leading: Icon(
                    Icons.delete_outline_rounded,
                    color: AppColors.ink,
                  ),
                  title: Text(
                    'Delete for Me',
                    style: TextStyle(
                      color: AppColors.ink,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  onTap: () {
                    Navigator.pop(sheet);
                    if (message.id != null) {
                      ChatViewModel.instance.deleteMessage(
                        message.id!,
                        deleteForEveryone: false,
                      );
                    }
                    setState(() {
                      widget.thread.messages.remove(message);
                    });
                    ChatBook.instance.ping();
                  },
                ),
              if (message.mine && !message.deleted)
                ListTile(
                  leading: const Icon(
                    Icons.delete_forever_rounded,
                    color: Colors.redAccent,
                  ),
                  title: const Text(
                    'Delete for Everyone',
                    style: TextStyle(
                      color: Colors.redAccent,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  onTap: () {
                    Navigator.pop(sheet);
                    if (message.id != null) {
                      ChatViewModel.instance.deleteMessage(
                        message.id!,
                        deleteForEveryone: true,
                      );
                    }
                    setState(() {
                      message.deleted = true;
                      message.fileUrl = null;
                    });
                    ChatBook.instance.ping();
                  },
                ),
            ],
          ),
        );
      },
    );
  }

  void _forward(ChatMessage message) {
    final targets = ChatBook.instance.threads
        .where((thread) => !identical(thread, widget.thread))
        .toList();

    final existingPeerIds = targets.map((t) => t.peerId).toSet();
    final extraPeers = ChatBook.instance.peers.where((p) {
      final pid = p['id']?.toString();
      return pid != null &&
          pid != widget.thread.peerId &&
          !existingPeerIds.contains(pid);
    }).toList();

    showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppColors.card,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (sheet) {
        return SafeArea(
          child: SizedBox(
            height: 420,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.forward_rounded,
                        color: AppColors.accent,
                        size: 22,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        'Forward to...',
                        style: TextStyle(
                          color: AppColors.ink,
                          fontWeight: FontWeight.w800,
                          fontSize: 18,
                        ),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: ListView(
                    children: [
                      for (final thread in targets)
                        ListTile(
                          leading: QAvatar(
                            name: thread.name,
                            size: 42,
                            colorIndex: thread.colorIndex,
                            photo: thread.photo,
                            bytes: thread.photoBytes,
                          ),
                          title: Text(
                            thread.name,
                            style: TextStyle(
                              color: AppColors.ink,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          subtitle: thread.phone.isNotEmpty
                              ? Text(thread.phone, style: AppText.subtitle)
                              : null,
                          onTap: () async {
                            Navigator.pop(sheet);
                            await _executeForward(message, thread);
                          },
                        ),
                      for (final p in extraPeers)
                        ListTile(
                          leading: QAvatar(
                            name: p['name']?.toString() ?? 'User',
                            size: 42,
                            colorIndex: 2,
                            photo:
                                p['profileImageUrl']?.toString() ??
                                p['photoUrl']?.toString(),
                          ),
                          title: Text(
                            p['name']?.toString() ?? 'User',
                            style: TextStyle(
                              color: AppColors.ink,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          subtitle: Text(
                            p['phone']?.toString() ?? '',
                            style: AppText.subtitle,
                          ),
                          onTap: () async {
                            Navigator.pop(sheet);
                            final peerId = p['id'].toString();
                            final direct = await ChatViewModel.instance
                                .openDirectChat(peerId);
                            if (direct != null) {
                              final newT = ChatThread(
                                chatId: direct['id']?.toString(),
                                peerId: peerId,
                                name: p['name']?.toString() ?? 'User',
                                header: p['name']?.toString() ?? 'User',
                                time: '',
                                preview: '',
                                colorIndex: 2,
                                phone: p['phone']?.toString() ?? '',
                                about: p['about']?.toString() ?? '',
                                messages: [],
                              );
                              ChatBook.instance.add(newT);
                              await _executeForward(message, newT);
                            }
                          },
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _executeForward(
    ChatMessage message,
    ChatThread targetThread,
  ) async {
    String? chatId = targetThread.chatId;
    if (chatId == null && targetThread.peerId != null) {
      final direct = await ChatViewModel.instance.openDirectChat(
        targetThread.peerId!,
      );
      if (direct != null && direct['id'] != null) {
        chatId = direct['id'].toString();
        targetThread.chatId = chatId;
      }
    }
    if (chatId == null) return;

    final kindStr = message.kind.name;
    final fileInfo = message.fileUrl != null
        ? {
            'url': message.fileUrl,
            'name':
                message.asset ??
                (message.path != null
                    ? message.path!.split(Platform.pathSeparator).last
                    : 'file'),
          }
        : null;

    final sent = await ChatViewModel.instance.sendMessage(
      chatId,
      body: message.text,
      kind: kindStr,
      fileInfo: fileInfo,
      forwarded: true,
    );

    final now = DateTime.now();
    final copy = ChatMessage(
      id: sent?['id']?.toString(),
      text: message.text,
      mine: true,
      time: formatMessageTime(now),
      createdAt: now,
      kind: message.kind,
      fileUrl: message.fileUrl,
      bytes: message.bytes,
      asset: message.asset,
      path: message.path,
      tick: Tick.sent,
      forwarded: true,
    );
    targetThread.messages.add(copy);
    targetThread.preview = message.text.isNotEmpty
        ? message.text
        : '[Forwarded ${message.kind.name}]';
    targetThread.time = formatMessageTime(now);
    ChatBook.instance.ping();
    _toast('Message forwarded to ${targetThread.name}');
  }

  Future<void> _shareLocation() async {
    Navigator.of(context).pop();

    final duration = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (context) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(
                      color: AppColors.faint.withOpacity(0.3),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    const Icon(
                      Icons.location_on_rounded,
                      color: AppColors.accent,
                      size: 22,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      'Share Live Location',
                      style: TextStyle(
                        color: AppColors.ink,
                        fontWeight: FontWeight.w800,
                        fontSize: 18,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  'Choose duration for how long your live location stays active.',
                  style: TextStyle(color: AppColors.inkSoft, fontSize: 13),
                ),
                const SizedBox(height: 14),
                ListTile(
                  leading: const Icon(
                    Icons.timer_outlined,
                    color: AppColors.accent,
                  ),
                  title: Text(
                    '15 Minutes',
                    style: TextStyle(
                      color: AppColors.ink,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  subtitle: Text(
                    'Temporary live share',
                    style: TextStyle(color: AppColors.faint, fontSize: 12),
                  ),
                  onTap: () => Navigator.pop(context, '15 Minutes'),
                ),
                ListTile(
                  leading: const Icon(
                    Icons.access_time_rounded,
                    color: AppColors.accent,
                  ),
                  title: Text(
                    '1 Hour',
                    style: TextStyle(
                      color: AppColors.ink,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  subtitle: Text(
                    'Standard live share (Recommended)',
                    style: TextStyle(color: AppColors.faint, fontSize: 12),
                  ),
                  trailing: const Icon(
                    Icons.check_circle_rounded,
                    color: AppColors.accent,
                    size: 18,
                  ),
                  onTap: () => Navigator.pop(context, '1 Hour'),
                ),
                ListTile(
                  leading: const Icon(
                    Icons.hourglass_bottom_rounded,
                    color: AppColors.accent,
                  ),
                  title: Text(
                    '8 Hours',
                    style: TextStyle(
                      color: AppColors.ink,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  subtitle: Text(
                    'Full workday / journey share',
                    style: TextStyle(color: AppColors.faint, fontSize: 12),
                  ),
                  onTap: () => Navigator.pop(context, '8 Hours'),
                ),
                ListTile(
                  leading: const Icon(
                    Icons.today_rounded,
                    color: AppColors.accent,
                  ),
                  title: Text(
                    '24 Hours (1 Day)',
                    style: TextStyle(
                      color: AppColors.ink,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  subtitle: Text(
                    'All day live location tracking',
                    style: TextStyle(color: AppColors.faint, fontSize: 12),
                  ),
                  onTap: () => Navigator.pop(context, '24 Hours (1 Day)'),
                ),
              ],
            ),
          ),
        );
      },
    );

    if (duration == null || !mounted) return;

    try {
      final res = await const MethodChannel(
        'qapp/location',
      ).invokeMethod('getLocation');
      if (res is Map) {
        final lat = res['lat'];
        final lng = res['lng'];
        if (lat != null && lng != null) {
          final mapsUrl = 'https://maps.google.com/?q=$lat,$lng';
          final now = DateTime.now();
          final timeStr = formatMessageTime(now);
          setState(() {
            _push(
              ChatMessage(
                text: '📍 Live Location (Valid for $duration)\n$mapsUrl',
                mine: true,
                time: timeStr,
                createdAt: now,
                kind: ChatKind.location,
                tick: Tick.sent,
              ),
            );
          });
          _jumpToEnd();
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Location error: $e')));
      }
    }
  }

  void _shareSheet() {
    final s = S.of(context);
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (context) {
        return Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                s.attach,
                style: TextStyle(
                  color: AppColors.ink,
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  _shareTile(
                    Icons.image_rounded,
                    s.image,
                    const Color(0xFF1C8F7C),
                    () => _pick(ChatKind.image),
                  ),
                  _shareTile(
                    Icons.photo_camera_rounded,
                    s.camera,
                    const Color(0xFF1FA37A),
                    _takePhoto,
                  ),
                  _shareTile(
                    Icons.videocam_rounded,
                    s.video,
                    const Color(0xFF8A5A2B),
                    () => _pick(ChatKind.video),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  _shareTile(
                    Icons.location_on_rounded,
                    'Location',
                    const Color(0xFF0F9D58),
                    _shareLocation,
                  ),
                  _shareTile(
                    Icons.picture_as_pdf_rounded,
                    s.pdf,
                    const Color(0xFFD4656A),
                    () => _pick(ChatKind.pdf),
                  ),
                  _shareTile(
                    Icons.person_rounded,
                    s.shareContact,
                    const Color(0xFF1C6B8A),
                    _sharePerson,
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _shareTile(
    IconData icon,
    String label,
    Color color,
    VoidCallback onTap,
  ) {
    return Expanded(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6),
        child: Material(
          color: AppColors.background,
          borderRadius: BorderRadius.circular(18),
          child: InkWell(
            borderRadius: BorderRadius.circular(18),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: Column(
                children: [
                  CircleAvatar(
                    backgroundColor: color,
                    child: Icon(icon, color: AppColors.ink),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    label,
                    style: TextStyle(
                      color: AppColors.ink,
                      fontWeight: FontWeight.w700,
                      fontSize: 13,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _pick(ChatKind kind) async {
    Navigator.of(context).pop();
    try {
      if (kind == ChatKind.video) {
        final file = await FilePicker.pickFile(type: FileType.video);
        if (!mounted || file == null) {
          return;
        }
        setState(
          () => _pending.add(
            _Pending(file.name, ChatKind.video, null, file.path),
          ),
        );
        return;
      }
      if (kind == ChatKind.image) {
        final files = await FilePicker.pickFiles(
          type: FileType.image,
          compressionQuality: 50,
        );
        final room = 10 - _pending.length;
        if (!mounted || files.isEmpty || room <= 0) {
          return;
        }
        final next = <_Pending>[];
        for (final file in files.take(room)) {
          final bytes = await file.readAsBytes();
          next.add(_Pending(file.name, kind, bytes, file.path));
        }
        if (!mounted || next.isEmpty) {
          return;
        }
        setState(() => _pending.addAll(next));
        return;
      }
      final file = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: kind == ChatKind.pdf
            ? const ['pdf']
            : const ['doc', 'docx', 'txt', 'ppt', 'pptx', 'xls', 'xlsx'],
      );
      if (!mounted || file == null) {
        return;
      }
      final bytes = await file.readAsBytes();
      if (!mounted) {
        return;
      }
      setState(() => _pending.add(_Pending(file.name, kind, bytes, file.path)));
    } catch (_) {}
  }

  Future<void> _takePhoto() async {
    Navigator.of(context).pop();
    final bytes = await Navigator.of(
      context,
    ).push<Uint8List>(qRoute(const _ChatCamera()));
    if (!mounted || bytes == null || bytes.isEmpty) {
      return;
    }
    setState(() => _pending.add(_Pending('photo.jpg', ChatKind.image, bytes)));
  }

  Future<void> _sharePerson() async {
    Navigator.of(context).pop();
    if (!mounted || widget.thread.blocked) {
      return;
    }

    final contactsList = <ShareContact>[];
    final seen = <String>{};
    for (final t in ChatBook.instance.threads) {
      if (t.phone.trim().isNotEmpty && !t.isGroup && !seen.contains(t.phone)) {
        seen.add(t.phone);
        contactsList.add(
          ShareContact(t.name, t.phone, t.colorIndex, photo: t.photo),
        );
      }
    }
    for (final p in ChatBook.instance.peers) {
      final phone = p['phone']?.toString() ?? '';
      if (phone.isNotEmpty && !seen.contains(phone)) {
        seen.add(phone);
        contactsList.add(
          ShareContact(
            p['name']?.toString() ?? 'User',
            phone,
            2,
            photo: p['profile_image_url']?.toString(),
          ),
        );
      }
    }
    try {
      final device = await ContactsService.instance.fetchContacts();
      for (final dc in device) {
        if (dc.phone.isNotEmpty && !seen.contains(dc.phone)) {
          seen.add(dc.phone);
          contactsList.add(ShareContact(dc.name, dc.phone, 1));
        }
      }
    } catch (_) {}

    final picked = await showModalBottomSheet<List<ShareContact>>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.card,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (sheet) {
        final chosen = <int>{};
        return StatefulBuilder(
          builder: (context, setSheet) {
            final s = S.of(context);
            return SafeArea(
              child: SizedBox(
                height: MediaQuery.sizeOf(sheet).height * 0.72,
                child: Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 14, 20, 6),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              s.shareContact,
                              style: TextStyle(
                                color: AppColors.ink,
                                fontSize: 18,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                          Text(
                            '${chosen.length}',
                            style: const TextStyle(
                              color: AppColors.accent,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Expanded(
                      child: contactsList.isEmpty
                          ? Center(
                              child: Text(
                                'No contacts available',
                                style: TextStyle(color: AppColors.faint),
                              ),
                            )
                          : ListView.builder(
                              itemCount: contactsList.length,
                              itemBuilder: (context, index) {
                                final person = contactsList[index];
                                final on = chosen.contains(index);
                                return ListTile(
                                  onTap: () {
                                    setSheet(() {
                                      if (on) {
                                        chosen.remove(index);
                                      } else {
                                        chosen.add(index);
                                      }
                                    });
                                  },
                                  leading: QAvatar(
                                    name: person.name,
                                    size: 44,
                                    colorIndex: person.colorIndex,
                                    photo: person.photo,
                                  ),
                                  title: Text(
                                    person.name,
                                    style: TextStyle(
                                      color: AppColors.ink,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  subtitle: Text(
                                    person.phone,
                                    style: AppText.subtitle,
                                  ),
                                  trailing: Icon(
                                    on
                                        ? Icons.check_circle_rounded
                                        : Icons.circle_outlined,
                                    color: on
                                        ? AppColors.accent
                                        : AppColors.faint,
                                  ),
                                );
                              },
                            ),
                    ),
                    if (chosen.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                        child: SizedBox(
                          width: double.infinity,
                          height: 48,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: AppColors.buttonGradient,
                              borderRadius: BorderRadius.circular(24),
                            ),
                            child: TextButton(
                              onPressed: () {
                                final order = chosen.toList()..sort();
                                Navigator.pop(sheet, [
                                  for (final index in order)
                                    if (index < contactsList.length)
                                      contactsList[index],
                                ]);
                              },
                              child: Text(
                                '${s.attach} (${chosen.length})',
                                style: AppText.button,
                              ),
                            ),
                          ),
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
    if (!mounted || picked == null || picked.isEmpty) {
      return;
    }
    final now = DateTime.now();
    final timeStr = formatMessageTime(now);
    setState(() {
      for (final person in picked) {
        _push(
          ChatMessage(
            text: '${person.name}\n${person.phone}',
            mine: true,
            time: timeStr,
            createdAt: now,
            kind: ChatKind.contact,
            tick: Tick.sent,
          ),
        );
      }
    });
    _jumpToEnd();
  }

  Future<void> _mic() async {
    if (widget.thread.blocked) {
      return;
    }
    if (_isVoiceTyping) {
      await _stopVoiceTyping();
    }
    if (_recording) {
      await _stopVoiceRecording();
      return;
    }
    try {
      final ok = await const MethodChannel(
        'qapp/audio',
      ).invokeMethod<bool>('grant');
      if (ok != true || !mounted) {
        return;
      }
      await const MethodChannel('qapp/audio').invokeMethod<String>('start');
      _recTimer?.cancel();
      _recTimer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) {
          setState(() => _recSeconds++);
        }
      });
      setState(() {
        _recording = true;
        _recSeconds = 0;
      });
    } catch (_) {}
  }

  Future<void> _stopVoiceRecording() async {
    _recTimer?.cancel();
    String? path;
    try {
      path = await const MethodChannel(
        'qapp/audio',
      ).invokeMethod<String>('stop');
    } catch (_) {}
    if (!mounted) {
      return;
    }
    setState(() {
      _recording = false;
      if (path != null && path.isNotEmpty) {
        _pendingVoicePath = path;
        _pendingVoiceSeconds = _recSeconds;
      }
    });
  }

  void _discardPendingVoice() {
    ChatAudioService.instance.stop();
    if (_pendingVoicePath != null) {
      try {
        File(_pendingVoicePath!).deleteSync();
      } catch (_) {}
    }
    setState(() {
      _pendingVoicePath = null;
      _pendingVoiceSeconds = 0;
    });
  }

  void _sendPendingVoice() {
    if (_pendingVoicePath == null) return;
    final path = _pendingVoicePath!;
    final seconds = _pendingVoiceSeconds;
    final now = DateTime.now();
    final timeStr = formatMessageTime(now);
    final label = _clock(seconds > 0 ? seconds : 1);

    ChatAudioService.instance.stop();
    setState(() {
      _pendingVoicePath = null;
      _pendingVoiceSeconds = 0;
      _push(
        ChatMessage(
          text: label,
          mine: true,
          time: timeStr,
          createdAt: now,
          kind: ChatKind.audio,
          path: path,
          tick: Tick.sent,
        ),
      );
    });
    _jumpToEnd();
  }

  Future<void> _cancelAudio() async {
    _recTimer?.cancel();
    try {
      await const MethodChannel('qapp/audio').invokeMethod<String>('cancel');
    } catch (_) {}
    if (mounted) {
      setState(() {
        _recording = false;
        _pendingVoicePath = null;
        _pendingVoiceSeconds = 0;
      });
    }
  }

  String _clock(int seconds) {
    final m = (seconds ~/ 60).toString().padLeft(2, '0');
    final s = (seconds % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  Future<void> _toggleVoiceTyping() async {
    if (widget.thread.blocked) {
      _toast('Cannot send messages to a blocked user');
      return;
    }
    if (_recording) {
      return;
    }

    if (_isVoiceTyping) {
      await _stopVoiceTyping();
    } else {
      await _startVoiceTyping();
    }
  }

  Future<void> _startVoiceTyping() async {
    HapticFeedback.lightImpact();
    final ok = await SpeechService.instance.initialize();
    if (!ok) {
      _toast('Microphone permission required for voice typing');
      return;
    }

    _baseTextForVoice = _controller.text;
    setState(() {
      _isVoiceTyping = true;
    });
    _voiceBlinkCtrl.repeat(reverse: true);

    final started = await SpeechService.instance.startListening(
      onResult: (text, isFinal) {
        if (!mounted || !_isVoiceTyping) return;
        setState(() {
          final prefix = _baseTextForVoice.trim();
          if (prefix.isNotEmpty) {
            _controller.text = '$prefix $text';
          } else {
            _controller.text = text;
          }
          _controller.selection = TextSelection.fromPosition(
            TextPosition(offset: _controller.text.length),
          );
        });
        _onInputChanged(_controller.text);
        if (isFinal) {
          _baseTextForVoice = _controller.text;
        }
      },
      onStatus: (status) {
        if (!mounted) return;
        if (status == 'notListening' || status == 'done' || status == 'error') {
          setState(() {
            _isVoiceTyping = false;
          });
          _voiceBlinkCtrl.stop();
          _voiceBlinkCtrl.value = 1.0;
        }
      },
    );

    if (!started && mounted) {
      setState(() {
        _isVoiceTyping = false;
      });
      _voiceBlinkCtrl.stop();
      _voiceBlinkCtrl.value = 1.0;
    }
  }

  Future<void> _stopVoiceTyping() async {
    HapticFeedback.lightImpact();
    await SpeechService.instance.stopListening();
    if (mounted) {
      setState(() {
        _isVoiceTyping = false;
      });
      _voiceBlinkCtrl.stop();
      _voiceBlinkCtrl.value = 1.0;
    }
  }

  Offset _getClampedFabOffset(
    Size size,
    EdgeInsets padding,
    EdgeInsets insets,
    Offset? fabOffset,
  ) {
    const fabSize = 54.0;
    final minX = 12.0;
    final maxX = (size.width - fabSize - 12.0).clamp(minX, double.infinity);
    final minY = padding.top + 50.0;
    final maxY = (size.height - insets.bottom - fabSize - 80.0).clamp(
      minY,
      double.infinity,
    );

    if (fabOffset == null) {
      return Offset(maxX - 4.0, maxY - 12.0);
    }

    final cx = fabOffset.dx.clamp(minX, maxX);
    final cy = fabOffset.dy.clamp(minY, maxY);
    return Offset(cx, cy);
  }

  Widget _buildDraggableVoiceFab(BuildContext context) {
    if (widget.thread.blocked || widget.thread.blockedByPeer) {
      return const SizedBox.shrink();
    }
    final media = MediaQuery.of(context);

    return ValueListenableBuilder<Offset?>(
      valueListenable: _voiceFabNotifier,
      builder: (context, fabOffset, _) {
        final currentOffset = _getClampedFabOffset(
          media.size,
          media.padding,
          media.viewInsets,
          fabOffset,
        );

        return Positioned(
          left: currentOffset.dx,
          top: currentOffset.dy,
          child: RepaintBoundary(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onPanStart: (details) {
                _fabDragPos = _getClampedFabOffset(
                  media.size,
                  media.padding,
                  media.viewInsets,
                  _voiceFabNotifier.value,
                );
              },
              onPanUpdate: (details) {
                final cur =
                    _fabDragPos ??
                    _getClampedFabOffset(
                      media.size,
                      media.padding,
                      media.viewInsets,
                      _voiceFabNotifier.value,
                    );
                final updated = _getClampedFabOffset(
                  media.size,
                  media.padding,
                  media.viewInsets,
                  cur + details.delta,
                );
                _fabDragPos = updated;
                _voiceFabNotifier.value = updated;
              },
              onPanEnd: (_) {
                _fabDragPos = null;
              },
              onTap: _toggleVoiceTyping,
              child: AnimatedBuilder(
                animation: _voiceBlinkCtrl,
                builder: (context, child) {
                  final isListening = _isVoiceTyping;
                  final pulse = isListening ? _voiceBlinkCtrl.value : 0.0;
                  const glowColor = Color(0xFFE36B6B);

                  return Material(
                    type: MaterialType.transparency,
                    child: Stack(
                      alignment: Alignment.center,
                      clipBehavior: Clip.none,
                      children: [
                        // Outer pulsating glow circle when listening
                        if (isListening)
                          Container(
                            width: 58 + (8 * pulse),
                            height: 58 + (8 * pulse),
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: glowColor.withValues(
                                alpha: 0.22 * (1.0 - pulse * 0.4),
                              ),
                              boxShadow: [
                                BoxShadow(
                                  color: glowColor.withValues(
                                    alpha: 0.38 * (1.0 - pulse * 0.3),
                                  ),
                                  blurRadius: 14 + (6 * pulse),
                                  spreadRadius: 2 + (4 * pulse),
                                ),
                              ],
                            ),
                          ),

                        // Draggable floating circular button
                        Container(
                          width: 52,
                          height: 52,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            gradient: isListening
                                ? const LinearGradient(
                                    colors: [
                                      Color(0xFFE36B6B),
                                      Color(0xFFD32F2F),
                                    ],
                                    begin: Alignment.topLeft,
                                    end: Alignment.bottomRight,
                                  )
                                : AppColors.buttonGradient,
                            boxShadow: [
                              BoxShadow(
                                color: isListening
                                    ? glowColor.withValues(alpha: 0.5)
                                    : Colors.black.withValues(alpha: 0.28),
                                blurRadius: 10,
                                offset: const Offset(0, 4),
                              ),
                            ],
                            border: Border.all(
                              color: isListening
                                  ? Colors.white.withValues(alpha: 0.85)
                                  : AppColors.ink.withValues(alpha: 0.14),
                              width: 1.5,
                            ),
                          ),
                          child: Center(
                            child: Opacity(
                              opacity: isListening
                                  ? (0.35 + 0.65 * pulse)
                                  : 1.0,
                              child: Icon(
                                isListening ? Icons.mic : Icons.mic_rounded,
                                color: isListening
                                    ? Colors.white
                                    : AppColors.ink,
                                size: 26,
                              ),
                            ),
                          ),
                        ),

                        // Small listening label below the floating button
                        if (isListening)
                          Positioned(
                            bottom: -22,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: Colors.black.withValues(alpha: 0.8),
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(
                                  color: glowColor.withValues(alpha: 0.6),
                                  width: 0.8,
                                ),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Container(
                                    width: 6,
                                    height: 6,
                                    decoration: const BoxDecoration(
                                      shape: BoxShape.circle,
                                      color: Color(0xFFE36B6B),
                                    ),
                                  ),
                                  const SizedBox(width: 4),
                                  const Text(
                                    'Listening...',
                                    style: TextStyle(
                                      color: Colors.white,
                                      fontSize: 10,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ),
        );
      },
    );
  }

  Future<void> _openContact() async {
    final result = await Navigator.of(
      context,
    ).push(qRoute(ContactScreen(thread: widget.thread)));
    if (!mounted) {
      return;
    }
    setState(() {
      if (result == 'search') {
        _finding = true;
      }
    });
  }

  Widget _activeVoicePlaybackBar() {
    return AnimatedBuilder(
      animation: ChatAudioService.instance,
      builder: (context, _) {
        final audio = ChatAudioService.instance;
        if (!audio.isPlaying && audio.currentPath == null) {
          return const SizedBox.shrink();
        }
        final duration = audio.totalDuration;
        final position = audio.currentPosition;
        final progress = duration > 0
            ? (position / duration).clamp(0.0, 1.0)
            : 0.0;
        final posStr = _clock((position / 1000).round());
        final durStr = duration > 0 ? _clock((duration / 1000).round()) : '...';

        return Container(
          width: double.infinity,
          decoration: BoxDecoration(
            color: const Color(0xFF132A2D),
            border: Border(
              bottom: BorderSide(
                color: AppColors.accent.withValues(alpha: 0.3),
                width: 1,
              ),
            ),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  GestureDetector(
                    onTap: () {
                      if (audio.isPlaying) {
                        audio.pause();
                      } else if (audio.currentPath != null) {
                        audio.play(audio.currentPath!);
                      }
                    },
                    child: Container(
                      width: 32,
                      height: 32,
                      decoration: const BoxDecoration(
                        shape: BoxShape.circle,
                        color: AppColors.accent,
                      ),
                      child: Icon(
                        audio.isPlaying
                            ? Icons.pause_rounded
                            : Icons.play_arrow_rounded,
                        color: Colors.white,
                        size: 20,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  const Icon(
                    Icons.graphic_eq_rounded,
                    color: AppColors.accent,
                    size: 20,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      audio.isPlaying
                          ? 'Playing Voice Message ($posStr / $durStr)'
                          : 'Voice Message Paused ($posStr)',
                      style: const TextStyle(
                        color: AppColors.accent,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  IconButton(
                    icon: const Icon(
                      Icons.close_rounded,
                      size: 18,
                      color: Colors.white70,
                    ),
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(),
                    onPressed: () => audio.stop(),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(
                  value: progress > 0 ? progress : null,
                  minHeight: 3,
                  backgroundColor: Colors.white12,
                  valueColor: const AlwaysStoppedAnimation<Color>(
                    AppColors.accent,
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Future<void> _confirmUnblock(ChatThread thread) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.card,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(
          'Unblock ${thread.name}?',
          style: TextStyle(color: AppColors.ink, fontWeight: FontWeight.bold),
        ),
        content: Text(
          'Do you want to unblock ${thread.name} so you can send and receive messages?',
          style: TextStyle(color: AppColors.inkSoft),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text(
              'Unblock',
              style: TextStyle(
                color: AppColors.accent,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      final peerId = thread.peerId;
      if (peerId != null) {
        await ChatViewModel.instance.unblockUser(peerId);
      }
      setState(() => thread.blocked = false);
      ChatBook.instance.ping();
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('${thread.name} unblocked')));
      }
    }
  }

  Widget _blockedBannerPill(ChatThread thread) {
    return Center(
      child: InkWell(
        onTap: () => _confirmUnblock(thread),
        borderRadius: BorderRadius.circular(10),
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: 12, horizontal: 24),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            color: const Color(0xFF1E2830),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: Colors.white12),
          ),
          child: const Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.block_rounded, size: 14, color: AppColors.accent),
              SizedBox(width: 8),
              Flexible(
                child: Text(
                  'You blocked this contact. Tap to unblock.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: Colors.white70,
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _blockedByPeerBannerPill() {
    return Center(
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 12, horizontal: 24),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: Colors.red.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: Colors.redAccent.withValues(alpha: 0.35)),
        ),
        child: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.block_rounded, size: 14, color: Colors.redAccent),
            SizedBox(width: 8),
            Flexible(
              child: Text(
                'You have been blocked by this user.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Colors.redAccent,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final thread = widget.thread;
    final s = S.of(context);
    return ListenableBuilder(
      listenable: ChatBook.instance,
      builder: (context, _) {
        // Sync live wallpaper/theme from ChatBook in case socket or another screen updated it
        for (final t in ChatBook.instance.threads) {
          final sameChat = (thread.chatId != null &&
                  thread.chatId!.isNotEmpty &&
                  t.chatId == thread.chatId) ||
              (!thread.isGroup &&
                  thread.peerId != null &&
                  thread.peerId!.isNotEmpty &&
                  t.peerId == thread.peerId);
          if (sameChat && !identical(t, thread)) {
            thread.wallpaperPath = t.wallpaperPath;
            thread.wallpaperColor = t.wallpaperColor;
            thread.themeIndex = t.themeIndex;
            break;
          }
        }
        final query = _find.text.trim().toLowerCase();
        final shown = query.isEmpty
            ? _messages
            : _messages
                  .where((message) => message.text.toLowerCase().contains(query))
                  .toList();

        return Scaffold(
      backgroundColor: AppColors.background,
      resizeToAvoidBottomInset: true,
      body: Stack(
        children: [
          QBackground(
            child: Column(
              children: [
                SafeArea(
                  bottom: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(4, 4, 8, 8),
                    child: Row(
                      children: [
                        IconButton(
                          onPressed: () {
                            if (_finding) {
                              setState(() {
                                _finding = false;
                                _find.clear();
                              });
                              return;
                            }
                            Navigator.of(context).pop();
                          },
                          icon: const Icon(Icons.arrow_back_ios_new_rounded),
                        ),
                        if (_finding)
                          Expanded(
                            child: TextField(
                              controller: _find,
                              autofocus: true,
                              onChanged: (_) => setState(() {}),
                              style: TextStyle(color: AppColors.ink),
                              cursorColor: AppColors.accent,
                              decoration: InputDecoration(
                                hintText: s.search,
                                hintStyle: TextStyle(color: AppColors.faint),
                                border: InputBorder.none,
                              ),
                            ),
                          )
                        else ...[
                          Expanded(
                            child: GestureDetector(
                              onTap: _openContact,
                              behavior: HitTestBehavior.opaque,
                              child: Row(
                                children: [
                                  QAvatar(
                                    name: thread.name,
                                    size: 40,
                                    colorIndex: thread.colorIndex,
                                    photo: thread.blockedByPeer ? null : thread.photo,
                                    bytes: thread.blockedByPeer ? null : thread.photoBytes,
                                    online: (!thread.blocked && !thread.blockedByPeer) && thread.online,
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          thread.header,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            color: Colors.white,
                                            fontSize: 17,
                                            fontWeight: FontWeight.w800,
                                          ),
                                        ),
                                        if (!thread.blocked && !thread.blockedByPeer)
                                          _peerTyping
                                              ? Text(
                                                  (thread.isGroup &&
                                                          _peerTypingName !=
                                                              null &&
                                                          _peerTypingName!
                                                              .isNotEmpty)
                                                      ? '$_peerTypingName is typing...'
                                                      : 'typing...',
                                                  style: const TextStyle(
                                                    color: AppColors.accent,
                                                    fontSize: 12,
                                                    fontWeight: FontWeight.w700,
                                                    fontStyle: FontStyle.italic,
                                                  ),
                                                )
                                              : thread.online
                                              ? Row(
                                                  mainAxisSize: MainAxisSize.min,
                                                  children: [
                                                    const PulsingOnlineDot(
                                                      size: 7,
                                                      showRing: true,
                                                    ),
                                                    const SizedBox(width: 5),
                                                    Text(
                                                      s.online,
                                                      style: TextStyle(
                                                        color: AppColors.accent,
                                                        fontSize: 12,
                                                        fontWeight:
                                                            FontWeight.w700,
                                                      ),
                                                    ),
                                                  ],
                                                )
                                              : Text(
                                                  thread.lastSeen != null
                                                      ? 'Last seen ${formatLastSeen(thread.lastSeen)}'
                                                      : (thread.time.isNotEmpty
                                                            ? thread.time
                                                            : ''),
                                                  softWrap: true,
                                                  style: TextStyle(
                                                    color: Colors.white
                                                        .withValues(alpha: 0.7),
                                                    fontSize: 12,
                                                    fontWeight: FontWeight.w600,
                                                  ),
                                                ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          IconButton(
                            onPressed: () => _startCallFromChat(false),
                            icon: const Icon(Icons.call_rounded),
                          ),
                          PopupMenuButton<String>(
                            color: AppColors.card,
                            icon: const Icon(Icons.more_vert_rounded),
                            onSelected: (value) => _headerAction(value),
                            itemBuilder: (context) => [
                              if (thread.isGroup)
                                PopupMenuItem(
                                  value: 'group_qr',
                                  child: Row(
                                    children: [
                                      Icon(Icons.qr_code_rounded, size: 18, color: AppColors.ink),
                                      const SizedBox(width: 8),
                                      Text(
                                        'Group QR Code',
                                        style: TextStyle(color: AppColors.ink),
                                      ),
                                    ],
                                  ),
                                ),
                              if (!thread.isGroup)
                                PopupMenuItem(
                                  value: 'edit_contact',
                                  child: Row(
                                    children: [
                                      Icon(Icons.edit_outlined, size: 18, color: AppColors.ink),
                                      const SizedBox(width: 8),
                                      Text(
                                        'Edit Contact',
                                        style: TextStyle(color: AppColors.ink),
                                      ),
                                    ],
                                  ),
                                ),
                              PopupMenuItem(
                                value: 'pin',
                                child: Text(
                                  thread.pinned ? s.unpin : s.pinned,
                                  style: TextStyle(color: AppColors.ink),
                                ),
                              ),
                              PopupMenuItem(
                                value: 'mute',
                                child: Text(
                                  thread.muted ? s.unmute : s.muteNotif,
                                  style: TextStyle(color: AppColors.ink),
                                ),
                              ),
                              PopupMenuItem(
                                value: 'clear',
                                child: Text(
                                  s.clearChat,
                                  style: TextStyle(color: AppColors.ink),
                                ),
                              ),
                              PopupMenuItem(
                                value: 'block',
                                child: Text(
                                  thread.blocked ? s.unblock : s.block,
                                  style: TextStyle(color: AppColors.ink),
                                ),
                              ),
                              PopupMenuItem(
                                value: 'theme',
                                child: Text(
                                  'Chat Theme & Wallpaper',
                                  style: TextStyle(color: AppColors.ink),
                                ),
                              ),
                              PopupMenuItem(
                                value: 'export',
                                child: Text(
                                  'Export Chat',
                                  style: TextStyle(color: AppColors.ink),
                                ),
                              ),
                              PopupMenuItem(
                                value: 'delete',
                                child: Text(
                                  s.deleteChat,
                                  style: TextStyle(color: AppColors.ink),
                                ),
                              ),
                            ],
                          ),
                          IconButton(
                            onPressed: () => _startCallFromChat(true),
                            icon: const Icon(Icons.videocam_rounded),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                _activeVoicePlaybackBar(),
                Expanded(
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      if (thread.wallpaperPath != null &&
                          thread.wallpaperPath!.isNotEmpty)
                        Positioned.fill(
                          child: Builder(
                            builder: (ctx) {
                              final wp = thread.wallpaperPath!.trim();
                              final isRemotePath =
                                  wp.startsWith('http://') ||
                                  wp.startsWith('https://') ||
                                  wp.startsWith('/uploads/') ||
                                  wp.startsWith('uploads/');
                              final isLocal =
                                  !isRemotePath && File(wp).existsSync();
                              if (isLocal) {
                                return Image.file(
                                  File(wp),
                                  key: ValueKey(wp),
                                  fit: BoxFit.cover,
                                );
                              }
                              final resolvedUrl = resolveMediaUrl(wp);
                              if (resolvedUrl.isNotEmpty) {
                                return Image.network(
                                  resolvedUrl,
                                  key: ValueKey(resolvedUrl),
                                  fit: BoxFit.cover,
                                  errorBuilder: (c, err, stack) =>
                                      const SizedBox.shrink(),
                                );
                              }
                              return const SizedBox.shrink();
                            },
                          ),
                        )
                      else if (thread.wallpaperColor != null)
                        Positioned.fill(
                          child: Container(
                            color: Color(thread.wallpaperColor!),
                          ),
                        ),
                      Column(
                        children: [
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 6, 16, 4),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                const Icon(
                                  Icons.lock_rounded,
                                  size: 13,
                                  color: AppColors.accent,
                                ),
                                const SizedBox(width: 6),
                                Flexible(
                                  child: Text(
                                    s.encrypted,
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      color: AppColors.inkSoft,
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Expanded(
                            child: ListView.builder(
                              controller: _scroll,
                              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                              keyboardDismissBehavior:
                                  ScrollViewKeyboardDismissBehavior.onDrag,
                              itemCount:
                                  shown.length +
                                  (_peerTyping ? 1 : 0) +
                                  (thread.blocked || thread.blockedByPeer
                                      ? 1
                                      : 0),
                              itemBuilder: (context, index) {
                                if ((thread.blocked || thread.blockedByPeer) &&
                                    index ==
                                        shown.length + (_peerTyping ? 1 : 0)) {
                                  return thread.blocked
                                      ? _blockedBannerPill(thread)
                                      : _blockedByPeerBannerPill();
                                }
                                if (index == shown.length) {
                                  return _TypingIndicatorBubble(
                                    userName: thread.isGroup
                                        ? _peerTypingName
                                        : null,
                                  );
                                }
                                final message = shown[index];
                                final showDate =
                                    index == 0 && message.createdAt != null ||
                                    (index > 0 &&
                                        message.createdAt != null &&
                                        shown[index - 1].createdAt != null &&
                                        !isSameDay(
                                          message.createdAt!,
                                          shown[index - 1].createdAt!,
                                        ));

                                final dateStr =
                                    showDate && message.createdAt != null
                                    ? formatDateDivider(message.createdAt!)
                                    : null;

                                return Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    if (dateStr != null) _dateBadge(dateStr),
                                    _Bubble(
                                      message: message,
                                      thread: thread,
                                      isGroup: thread.isGroup,
                                      color:
                                          AppColors.chatThemes[thread
                                                  .themeIndex %
                                              AppColors.chatThemes.length],
                                      onMenu: () => _messageMenu(message),
                                      onSwipeReply: () =>
                                          _onSlideReply(message),
                                    ),
                                  ],
                                );
                              },
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                if (thread.blocked)
                  Container(
                    width: double.infinity,
                    margin: EdgeInsets.fromLTRB(
                      16,
                      6,
                      16,
                      12 + MediaQuery.paddingOf(context).bottom,
                    ),
                    padding: const EdgeInsets.symmetric(
                      vertical: 14,
                      horizontal: 16,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.card,
                      borderRadius: BorderRadius.circular(24),
                      border: Border.all(
                        color: AppColors.ink.withValues(alpha: 0.08),
                      ),
                    ),
                    child: InkWell(
                      onTap: () => _confirmUnblock(thread),
                      child: const Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            Icons.block_rounded,
                            size: 16,
                            color: Colors.redAccent,
                          ),
                          SizedBox(width: 8),
                          Text(
                            'You blocked this contact. Tap to unblock.',
                            style: TextStyle(
                              color: AppColors.accent,
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                  )
                else if (thread.blockedByPeer)
                  Container(
                    width: double.infinity,
                    margin: EdgeInsets.fromLTRB(
                      16,
                      6,
                      16,
                      12 + MediaQuery.paddingOf(context).bottom,
                    ),
                    padding: const EdgeInsets.symmetric(
                      vertical: 14,
                      horizontal: 16,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.red.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(24),
                      border: Border.all(
                        color: Colors.redAccent.withValues(alpha: 0.35),
                      ),
                    ),
                    child: const Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          Icons.block_rounded,
                          size: 16,
                          color: Colors.redAccent,
                        ),
                        SizedBox(width: 8),
                        Text(
                          'You have been blocked by this user.',
                          style: TextStyle(
                            color: Colors.redAccent,
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  )
                else
                  Padding(
                    padding: EdgeInsets.fromLTRB(
                      12,
                      4,
                      12,
                      12 + MediaQuery.paddingOf(context).bottom,
                    ),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: AppColors.card,
                        borderRadius: BorderRadius.circular(28),
                        border: Border.all(
                          color: AppColors.ink.withValues(alpha: 0.06),
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.28),
                            blurRadius: 16,
                            offset: const Offset(0, 6),
                          ),
                        ],
                      ),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(6, 6, 6, 6),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (_reply != null)
                              Padding(
                                padding: const EdgeInsets.fromLTRB(12, 6, 8, 2),
                                child: Row(
                                  children: [
                                    Container(
                                      width: 3,
                                      height: 36,
                                      color: AppColors.accent,
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Text(
                                            _reply!.mine
                                                ? s.you
                                                : widget.thread.name,
                                            style: TextStyle(
                                              color: AppColors.accent,
                                              fontSize: 12,
                                              fontWeight: FontWeight.bold,
                                            ),
                                          ),
                                          const SizedBox(height: 1),
                                          Text(
                                            _reply!.deleted
                                                ? s.deletedMsg
                                                : _reply!.text,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              color: AppColors.inkSoft,
                                              fontSize: 13,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    IconButton(
                                      onPressed: () =>
                                          setState(() => _reply = null),
                                      icon: const Icon(
                                        Icons.close_rounded,
                                        size: 18,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            if (_pending.isNotEmpty)
                              SizedBox(
                                height: 78,
                                child: ListView.separated(
                                  scrollDirection: Axis.horizontal,
                                  padding: const EdgeInsets.fromLTRB(
                                    8,
                                    4,
                                    8,
                                    4,
                                  ),
                                  itemCount: _pending.length,
                                  separatorBuilder: (_, _) =>
                                      const SizedBox(width: 8),
                                  itemBuilder: (context, index) {
                                    final item = _pending[index];
                                    return Stack(
                                      clipBehavior: Clip.none,
                                      children: [
                                        ClipRRect(
                                          borderRadius: BorderRadius.circular(
                                            12,
                                          ),
                                          child: SizedBox(
                                            width: 68,
                                            height: 68,
                                            child:
                                                (item.kind == ChatKind.image &&
                                                    item.bytes != null)
                                                ? Image.memory(
                                                    item.bytes!,
                                                    fit: BoxFit.cover,
                                                    cacheWidth: 200,
                                                    filterQuality:
                                                        FilterQuality.low,
                                                  )
                                                : ColoredBox(
                                                    color: const Color(
                                                      0xFF132A32,
                                                    ),
                                                    child: Column(
                                                      mainAxisAlignment:
                                                          MainAxisAlignment
                                                              .center,
                                                      children: [
                                                        Icon(
                                                          item.kind ==
                                                                  ChatKind.pdf
                                                              ? Icons
                                                                    .picture_as_pdf_rounded
                                                              : (item.kind ==
                                                                        ChatKind
                                                                            .video
                                                                    ? Icons
                                                                          .videocam_rounded
                                                                    : (item.kind ==
                                                                              ChatKind.audio
                                                                          ? Icons.mic_rounded
                                                                          : (item.kind ==
                                                                                    ChatKind.contact
                                                                                ? Icons.person_rounded
                                                                                : Icons.description_rounded))),
                                                          color:
                                                              item.kind ==
                                                                  ChatKind.pdf
                                                              ? const Color(
                                                                  0xFFFF5252,
                                                                )
                                                              : AppColors
                                                                    .accent,
                                                          size: 28,
                                                        ),
                                                        const SizedBox(
                                                          height: 2,
                                                        ),
                                                        Padding(
                                                          padding:
                                                              const EdgeInsets.symmetric(
                                                                horizontal: 4,
                                                              ),
                                                          child: Text(
                                                            item.name,
                                                            maxLines: 1,
                                                            overflow:
                                                                TextOverflow
                                                                    .ellipsis,
                                                            style:
                                                                const TextStyle(
                                                                  color: Colors
                                                                      .white70,
                                                                  fontSize: 10,
                                                                  fontWeight:
                                                                      FontWeight
                                                                          .w600,
                                                                ),
                                                          ),
                                                        ),
                                                      ],
                                                    ),
                                                  ),
                                          ),
                                        ),
                                        Positioned(
                                          top: -4,
                                          right: -4,
                                          child: GestureDetector(
                                            onTap: () => setState(
                                              () => _pending.removeAt(index),
                                            ),
                                            child: CircleAvatar(
                                              radius: 10,
                                              backgroundColor: Colors.black87,
                                              child: Icon(
                                                Icons.close_rounded,
                                                size: 14,
                                                color: AppColors.ink,
                                              ),
                                            ),
                                          ),
                                        ),
                                      ],
                                    );
                                  },
                                ),
                              ),
                            if (_pendingVoicePath != null)
                              Container(
                                margin: const EdgeInsets.symmetric(
                                  horizontal: 4,
                                  vertical: 4,
                                ),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 6,
                                ),
                                decoration: BoxDecoration(
                                  color: AppColors.background,
                                  borderRadius: BorderRadius.circular(20),
                                ),
                                child: Row(
                                  children: [
                                    IconButton(
                                      icon: const Icon(
                                        Icons.delete_outline_rounded,
                                        color: Colors.redAccent,
                                      ),
                                      tooltip: 'Discard',
                                      onPressed: _discardPendingVoice,
                                    ),
                                    AnimatedBuilder(
                                      animation: ChatAudioService.instance,
                                      builder: (context, _) {
                                        final audio = ChatAudioService.instance;
                                        final isPlayingThis =
                                            audio.isPlaying &&
                                            audio.currentPath ==
                                                _pendingVoicePath;
                                        return IconButton(
                                          icon: Icon(
                                            isPlayingThis
                                                ? Icons
                                                      .pause_circle_filled_rounded
                                                : Icons
                                                      .play_circle_fill_rounded,
                                            color: AppColors.accent,
                                            size: 32,
                                          ),
                                          onPressed: () {
                                            if (isPlayingThis) {
                                              audio.pause();
                                            } else {
                                              audio.play(_pendingVoicePath!);
                                            }
                                          },
                                        );
                                      },
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Row(
                                        children: [
                                          const Icon(
                                            Icons.graphic_eq_rounded,
                                            color: AppColors.accent,
                                            size: 20,
                                          ),
                                          const SizedBox(width: 8),
                                          Text(
                                            _clock(_pendingVoiceSeconds),
                                            style: TextStyle(
                                              color: AppColors.ink,
                                              fontWeight: FontWeight.bold,
                                              fontSize: 14,
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          Text(
                                            '(Voice note)',
                                            style: TextStyle(
                                              color: AppColors.inkSoft,
                                              fontSize: 12,
                                              fontStyle: FontStyle.italic,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    GestureDetector(
                                      onTap: _sendPendingVoice,
                                      child: Container(
                                        width: 38,
                                        height: 38,
                                        decoration: const BoxDecoration(
                                          shape: BoxShape.circle,
                                          gradient: AppColors.buttonGradient,
                                        ),
                                        child: Icon(
                                          Icons.send_rounded,
                                          color: AppColors.ink,
                                          size: 18,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            if (widget.thread.isGroup &&
                                widget.thread.onlyAdminsCanSend &&
                                widget.thread.myRole != 'admin')
                              Container(
                                width: double.infinity,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 16,
                                  vertical: 12,
                                ),
                                decoration: BoxDecoration(
                                  color: const Color(
                                    0xFF1E293B,
                                  ).withValues(alpha: 0.95),
                                  borderRadius: BorderRadius.circular(16),
                                  border: Border.all(
                                    color: AppColors.ink.withValues(alpha: 0.1),
                                  ),
                                ),
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    const Icon(
                                      Icons.lock_rounded,
                                      color: Color(0xFF38BDF8),
                                      size: 18,
                                    ),
                                    const SizedBox(width: 8),
                                    Flexible(
                                      child: Text(
                                        'Only admins can send messages to this group',
                                        textAlign: TextAlign.center,
                                        style: TextStyle(
                                          color: AppColors.inkSoft,
                                          fontSize: 13.5,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              )
                            else
                              Row(
                                children: [
                                  IconButton(
                                    onPressed: _shareSheet,
                                    icon: const Icon(
                                      Icons.add_circle_rounded,
                                      color: AppColors.accent,
                                    ),
                                  ),
                                  if (_recording)
                                    Expanded(
                                      child: Row(
                                        children: [
                                          IconButton(
                                            onPressed: _cancelAudio,
                                            icon: Icon(
                                              Icons.close_rounded,
                                              color: AppColors.inkSoft,
                                            ),
                                          ),
                                          const Icon(
                                            Icons.fiber_manual_record,
                                            color: Color(0xFFE36B6B),
                                            size: 14,
                                          ),
                                          const SizedBox(width: 6),
                                          Text(
                                            _clock(_recSeconds),
                                            style: TextStyle(
                                              color: AppColors.ink,
                                              fontWeight: FontWeight.w800,
                                            ),
                                          ),
                                        ],
                                      ),
                                    )
                                  else ...[
                                    Expanded(
                                      child: TextField(
                                        controller: _controller,
                                        focusNode: _focusNode,
                                        onChanged: _onInputChanged,
                                        textCapitalization:
                                            TextCapitalization.sentences,
                                        style: TextStyle(
                                          color: AppColors.ink,
                                          fontSize: 15,
                                        ),
                                        cursorColor: AppColors.accent,
                                        decoration: InputDecoration(
                                          hintText: s.messageHint,
                                          hintStyle: TextStyle(
                                            color: AppColors.ink.withValues(
                                              alpha: 0.42,
                                            ),
                                          ),
                                          border: InputBorder.none,
                                          isCollapsed: true,
                                          contentPadding:
                                              const EdgeInsets.symmetric(
                                                vertical: 12,
                                              ),
                                        ),
                                        onSubmitted: (_) => _send(),
                                      ),
                                    ),
                                  ],
                                  GestureDetector(
                                    onTap: _mic,
                                    child: Icon(
                                      _recording
                                          ? Icons.stop_circle_rounded
                                          : Icons.mic_none_rounded,
                                      color: _recording
                                          ? const Color(0xFFE36B6B)
                                          : AppColors.inkSoft,
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  GestureDetector(
                                    onTap: _recording
                                        ? _stopVoiceRecording
                                        : _send,
                                    child: Container(
                                      width: 42,
                                      height: 42,
                                      decoration: const BoxDecoration(
                                        shape: BoxShape.circle,
                                        gradient: AppColors.buttonGradient,
                                      ),
                                      child: Icon(
                                        Icons.send_rounded,
                                        color: AppColors.ink,
                                        size: 18,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          _buildDraggableVoiceFab(context),
        ],
      ),
    );
      },
    );
  }

  Widget _dateBadge(String text) {
    return Center(
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 10),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
        decoration: BoxDecoration(
          color: AppColors.card.withValues(alpha: 0.92),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: AppColors.ink.withValues(alpha: 0.06)),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.18),
              blurRadius: 8,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: Text(
          text,
          style: TextStyle(
            color: AppColors.inkSoft,
            fontSize: 12,
            fontWeight: FontWeight.w600,
            letterSpacing: 0.2,
          ),
        ),
      ),
    );
  }
}

Future<void> showWhatsAppBlockDialog(
  BuildContext context,
  ChatThread thread, {
  VoidCallback? onBlocked,
}) async {
  bool reportContact = false;
  bool submitting = false;
  String selectedReason = 'Unwanted messages';
  final descCtrl = TextEditingController();
  const reportReasons = [
    'Unwanted messages',
    'Fake account',
    'Fraud / Scam',
    'Promotional spam',
    'Harassment / Abuse',
    'Suspicious links',
  ];

  await showDialog<void>(
    context: context,
    builder: (ctx) {
      return StatefulBuilder(
        builder: (dialogCtx, setDialogState) {
          return AlertDialog(
            backgroundColor: AppColors.card,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(18),
            ),
            title: Text(
              'Block ${thread.name}?',
              style: TextStyle(
                color: AppColors.ink,
                fontWeight: FontWeight.w800,
                fontSize: 18,
              ),
            ),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Blocked contacts will no longer be able to call you or send you messages. They will not be notified.',
                    style: TextStyle(
                      color: AppColors.inkSoft,
                      fontSize: 13.5,
                      height: 1.4,
                    ),
                  ),
                  const SizedBox(height: 12),
                  InkWell(
                    borderRadius: BorderRadius.circular(8),
                    onTap: submitting
                        ? null
                        : () => setDialogState(
                              () => reportContact = !reportContact,
                            ),
                    child: Row(
                      children: [
                        Checkbox(
                          value: reportContact,
                          activeColor: AppColors.accent,
                          onChanged: submitting
                              ? null
                              : (v) => setDialogState(
                                    () => reportContact = v ?? false,
                                  ),
                        ),
                        Expanded(
                          child: Text(
                            'Report spam / abuse',
                            style: TextStyle(
                              color: AppColors.ink,
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (reportContact) ...[
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: reportReasons.map((r) {
                        final active = selectedReason == r;
                        return ChoiceChip(
                          label: Text(
                            r,
                            style: TextStyle(
                              fontSize: 12,
                              color: active ? Colors.white : AppColors.inkSoft,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          selected: active,
                          selectedColor: const Color(0xFFFF6B6B),
                          backgroundColor: AppColors.surface,
                          onSelected: submitting
                              ? null
                              : (_) => setDialogState(() => selectedReason = r),
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: descCtrl,
                      maxLines: 2,
                      style: TextStyle(color: AppColors.ink, fontSize: 13),
                      decoration: InputDecoration(
                        hintText: 'Optional details for Admin review...',
                        hintStyle: TextStyle(color: AppColors.faint, fontSize: 12.5),
                        filled: true,
                        fillColor: AppColors.surface,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: BorderSide.none,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: submitting ? null : () => Navigator.pop(dialogCtx),
                child: Text(
                  'Cancel',
                  style: TextStyle(
                    color: AppColors.inkSoft,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              TextButton(
                onPressed: submitting
                    ? null
                    : () async {
                        setDialogState(() => submitting = true);
                        try {
                          if (reportContact &&
                              thread.peerId != null &&
                              thread.peerId!.isNotEmpty) {
                            await ChatViewModel.instance.reportAndBlockUser(
                              targetUserId: thread.peerId!,
                              category: selectedReason.toLowerCase().contains('harassment')
                                  ? 'harassment'
                                  : 'spam',
                              reason: selectedReason,
                              description: descCtrl.text.trim().isEmpty
                                  ? null
                                  : descCtrl.text.trim(),
                              block: true,
                            );
                            thread.blocked = true;
                            thread.online = false;
                            ChatBook.instance.ping();
                          } else if (!thread.blocked) {
                            await ChatBook.instance.toggleBlock(thread);
                          }
                          if (dialogCtx.mounted) {
                            Navigator.pop(dialogCtx);
                          }
                          onBlocked?.call();
                        } catch (e) {
                          if (dialogCtx.mounted) {
                            setDialogState(() => submitting = false);
                            ScaffoldMessenger.of(dialogCtx).showSnackBar(
                              SnackBar(
                                content: Text('Failed to block: $e'),
                              ),
                            );
                          }
                        }
                      },
                child: submitting
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Text(
                        reportContact ? 'Report & Block' : 'Block',
                        style: const TextStyle(
                          color: Color(0xFFFF6B6B),
                          fontWeight: FontWeight.w800,
                        ),
                      ),
              ),
            ],
          );
        },
      );
    },
  );
  descCtrl.dispose();
}

void showBlockReportDialog(
  BuildContext context,
  ChatThread thread, {
  VoidCallback? onBlocked,
}) {
  String selectedReason = 'Spam';
  final commentsCtrl = TextEditingController();

  showDialog<void>(
    context: context,
    builder: (ctx) {
      return StatefulBuilder(
        builder: (dialogCtx, setDialogState) {
          return Dialog(
            backgroundColor: Colors.white,
            elevation: 12,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(20),
            ),
            insetPadding: const EdgeInsets.symmetric(
              horizontal: 24,
              vertical: 24,
            ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 22, 20, 20),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // Top Avatar
                    Center(
                      child: Container(
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.12),
                              blurRadius: 8,
                              offset: const Offset(0, 3),
                            ),
                          ],
                        ),
                        child: QAvatar(
                          name: thread.name,
                          photo: thread.photo,
                          size: 58,
                          colorIndex: thread.colorIndex,
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),

                    // Dialog Title
                    Text(
                      'Report ${thread.name}?',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF212121),
                        letterSpacing: -0.2,
                      ),
                    ),
                    const SizedBox(height: 14),

                    // Light Divider Line
                    Divider(
                      color: Colors.grey.shade200,
                      height: 1,
                      thickness: 1,
                    ),
                    const SizedBox(height: 16),

                    // Reason for reporting label
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        'Reason for reporting',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: Colors.grey.shade700,
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),

                    // Dropdown with "Spam" and "Other"
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      decoration: BoxDecoration(
                        border: Border.all(
                          color: Colors.grey.shade300,
                          width: 1.1,
                        ),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: DropdownButtonHideUnderline(
                        child: DropdownButton<String>(
                          value: selectedReason,
                          isExpanded: true,
                          icon: Icon(
                            Icons.keyboard_arrow_down_rounded,
                            color: Colors.grey.shade700,
                          ),
                          dropdownColor: Colors.white,
                          style: const TextStyle(
                            color: Colors.black87,
                            fontSize: 14,
                            fontWeight: FontWeight.w500,
                          ),
                          items: const [
                            DropdownMenuItem(
                              value: 'Spam',
                              child: Text('Spam'),
                            ),
                            DropdownMenuItem(
                              value: 'Other',
                              child: Text('Other'),
                            ),
                          ],
                          onChanged: (val) {
                            if (val != null) {
                              setDialogState(() => selectedReason = val);
                            }
                          },
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),

                    // Additional Comments label
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        'Additional Comments',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: Colors.grey.shade700,
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),

                    // Comments Input (3-4 lines)
                    TextField(
                      controller: commentsCtrl,
                      maxLines: 3,
                      style: const TextStyle(
                        color: Colors.black87,
                        fontSize: 14,
                      ),
                      decoration: InputDecoration(
                        hintText: 'He is Spamming the Timeline!',
                        hintStyle: TextStyle(
                          color: Colors.grey.shade400,
                          fontSize: 13,
                        ),
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 12,
                        ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: BorderSide(
                            color: Colors.grey.shade300,
                            width: 1.1,
                          ),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: BorderSide(
                            color: Colors.grey.shade300,
                            width: 1.1,
                          ),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: const BorderSide(
                            color: Color(0xFFE65100),
                            width: 1.4,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 22),

                    // Action Buttons Row: Cancel and Submit Report
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton(
                            style: OutlinedButton.styleFrom(
                              padding: const EdgeInsets.symmetric(vertical: 12),
                              side: BorderSide(
                                color: Colors.grey.shade300,
                                width: 1.2,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(10),
                              ),
                            ),
                            onPressed: () => Navigator.of(ctx).pop(),
                            child: const Text(
                              'Cancel',
                              style: TextStyle(
                                color: Colors.black87,
                                fontSize: 14,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: ElevatedButton(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFFE65100),
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(vertical: 12),
                              elevation: 0,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(10),
                              ),
                            ),
                            onPressed: () async {
                              Navigator.of(ctx).pop();
                              final peerId = thread.peerId;
                              if (peerId != null) {
                                await ChatViewModel.instance.reportAndBlockUser(
                                  targetUserId: peerId,
                                  category: selectedReason.toLowerCase(),
                                  reason: selectedReason,
                                  description:
                                      commentsCtrl.text.trim().isNotEmpty
                                      ? commentsCtrl.text.trim()
                                      : null,
                                  block: true,
                                );
                              }
                              thread.blocked = true;
                              ChatBook.instance.ping();
                              onBlocked?.call();
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(
                                    '${thread.name} has been reported and blocked',
                                  ),
                                  backgroundColor: const Color(0xFFE65100),
                                ),
                              );
                            },
                            child: const Text(
                              'Submit Report',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 14,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      );
    },
  );
}

Color _getSenderColor(String name) {
  const colors = [
    Color(0xFFE57373),
    Color(0xFF81C784),
    Color(0xFF64B5F6),
    Color(0xFFFFB74D),
    Color(0xFFBA68C8),
    Color(0xFF4DB6AC),
    Color(0xFFFF8A65),
    Color(0xFF4DD0E1),
    Color(0xFFAED581),
    Color(0xFFFFD54F),
  ];
  return colors[name.hashCode.abs() % colors.length];
}

Widget _buildReactionsPill(Map<String, String> reactions) {
  final list = reactions.values.where((e) => e.isNotEmpty).toList();
  if (list.isEmpty) return const SizedBox.shrink();
  final unique = list.toSet().take(3).join();
  final count = list.length;
  return Container(
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
    decoration: BoxDecoration(
      color: Colors.black.withValues(alpha: 0.35),
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: Colors.white24, width: 0.5),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(unique, style: const TextStyle(fontSize: 12)),
        if (count > 1) ...[
          const SizedBox(width: 4),
          Text(
            '$count',
            style: const TextStyle(
              color: Colors.white,
              fontSize: 10,
              fontWeight: FontWeight.bold,
            ),
          ),
        ],
      ],
    ),
  );
}

class _Bubble extends StatelessWidget {
  const _Bubble({
    required this.message,
    required this.color,
    required this.onMenu,
    this.onSwipeReply,
    this.isGroup = false,
    this.thread,
  });

  final ChatMessage message;
  final Color color;
  final VoidCallback onMenu;
  final VoidCallback? onSwipeReply;
  final bool isGroup;
  final ChatThread? thread;

  @override
  Widget build(BuildContext context) {
    final mine = message.mine;
    if (message.kind == ChatKind.system) {
      return Center(
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: 6, horizontal: 20),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
          decoration: BoxDecoration(
            color: AppColors.card.withValues(alpha: 0.90),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: AppColors.ink.withValues(alpha: 0.08)),
          ),
          child: Text(
            message.text,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: AppColors.inkSoft,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      );
    }

    if (message.kind == ChatKind.call) {
      return _buildCallEventCard(context, mine);
    }

    final bubbleWidget = Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Align(
        alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
        child: GestureDetector(
          onLongPress: onMenu,
          onTap: () {
            if (message.deleted) {
              return;
            }
            final lower = message.text.toLowerCase();
            if (lower.contains('missed video call') && thread != null) {
              Navigator.of(context).push(
                qRoute(
                  VideoCallScreen(
                    name: thread!.header,
                    recipientId: thread!.peerId,
                    photo: thread!.photo,
                    chatId: thread!.chatId,
                  ),
                ),
              );
              return;
            } else if ((lower.contains('missed voice call') ||
                    lower.contains('missed call')) &&
                thread != null) {
              Navigator.of(context).push(
                qRoute(
                  VoiceCallScreen(
                    name: thread!.header,
                    recipientId: thread!.peerId,
                    photo: thread!.photo,
                    chatId: thread!.chatId,
                  ),
                ),
              );
              return;
            }
            if (message.kind == ChatKind.contact) {
              _contactCall(context, message);
              return;
            }
            if (message.kind == ChatKind.pdf || message.kind == ChatKind.doc) {
              openChatFile(message);
            }
          },
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: MediaQuery.sizeOf(context).width * 0.78,
            ),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: mine ? AppColors.bubbleMine(color) : AppColors.bubbleIn,
                borderRadius: BorderRadius.only(
                  topLeft: const Radius.circular(18),
                  topRight: const Radius.circular(18),
                  bottomLeft: Radius.circular(mine ? 18 : 6),
                  bottomRight: Radius.circular(mine ? 6 : 18),
                ),
                border: Border.all(
                  color: AppColors.ink.withValues(alpha: mine ? 0.08 : 0.06),
                ),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.22),
                    blurRadius: 10,
                    offset: const Offset(0, 4),
                  ),
                ],
              ),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(8, 8, 8, 6),
                child: IntrinsicWidth(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (message.deleted)
                        Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 4,
                            vertical: 2,
                          ),
                          child: Text(
                            S.of(context).deletedMsg,
                            style: TextStyle(
                              color: AppColors.inkSoft,
                              fontStyle: FontStyle.italic,
                            ),
                          ),
                        )
                      else ...[
                        if (message.forwarded)
                          Padding(
                            padding: const EdgeInsets.only(left: 4, bottom: 4),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.shortcut_rounded,
                                  size: 13,
                                  color: Colors.grey.shade400,
                                ),
                                const SizedBox(width: 4),
                                Text(
                                  'Forwarded',
                                  style: TextStyle(
                                    color: Colors.grey.shade400,
                                    fontSize: 11.5,
                                    fontStyle: FontStyle.italic,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        if (message.replyText != null)
                          Container(
                            margin: const EdgeInsets.only(bottom: 4),
                            padding: const EdgeInsets.all(6),
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.2),
                              borderRadius: BorderRadius.circular(8),
                              border: const Border(
                                left: BorderSide(
                                  color: AppColors.accent,
                                  width: 3,
                                ),
                              ),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                if (message.replyName != null &&
                                    message.replyName!.isNotEmpty)
                                  Text(
                                    message.replyName!,
                                    style: const TextStyle(
                                      color: AppColors.accent,
                                      fontSize: 11,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                Text(
                                  message.replyText!,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: AppColors.inkSoft,
                                    fontSize: 12,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        if (!mine &&
                            (isGroup ||
                                (message.senderName != null &&
                                    message.senderName!.isNotEmpty)))
                          Padding(
                            padding: const EdgeInsets.only(left: 4, bottom: 4),
                            child: Text(
                              message.senderName ?? 'Member',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 13,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                        _bubbleBody(message, mine: mine),
                      ],
                      const SizedBox(height: 2),
                      Align(
                        alignment: Alignment.centerRight,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (message.starred)
                              const Padding(
                                padding: EdgeInsets.only(right: 3),
                                child: Icon(
                                  Icons.star_rounded,
                                  size: 12,
                                  color: Color(0xFFE7C56A),
                                ),
                              ),
                            if (message.isEdited && message.id != null)
                              GestureDetector(
                                onTap: () {
                                  MessageEditHistorySheet.show(
                                    context,
                                    messageId: message.id!,
                                    currentText: message.text,
                                    isMine: message.mine,
                                    initialOriginalBody: message.originalBody,
                                    initialEditCount: message.editCount,
                                  );
                                },
                                child: Padding(
                                  padding: const EdgeInsets.only(right: 5),
                                  child: Text(
                                    'Edited',
                                    style: TextStyle(
                                      color: AppColors.accent,
                                      fontSize: 10.5,
                                      fontStyle: FontStyle.italic,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ),
                            if (message.time != null &&
                                message.time!.isNotEmpty)
                              Text(
                                message.time!,
                                style: TextStyle(
                                  color: AppColors.ink.withValues(alpha: 0.7),
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            if (mine) ...[
                              const SizedBox(width: 3),
                              TickMark(message.tick, size: 15),
                            ],
                          ],
                        ),
                      ),
                      if (message.reactions != null &&
                          message.reactions!.isNotEmpty) ...[
                        const SizedBox(height: 3),
                        Align(
                          alignment: Alignment.centerRight,
                          child: _buildReactionsPill(message.reactions!),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    if (onSwipeReply == null) {
      return bubbleWidget;
    }

    return Dismissible(
      key: ValueKey(
        'msg_${message.id ?? message.clientId ?? "${message.text}_${message.createdAt?.millisecondsSinceEpoch}_${message.hashCode}"}',
      ),
      direction: DismissDirection.startToEnd,
      dismissThresholds: const {DismissDirection.startToEnd: 0.15},
      confirmDismiss: (direction) async {
        if (direction == DismissDirection.startToEnd) {
          onSwipeReply!();
        }
        return false;
      },
      background: Container(
        alignment: Alignment.centerLeft,
        padding: const EdgeInsets.only(left: 16),
        child: Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(
            color: AppColors.accent.withValues(alpha: 0.15),
            shape: BoxShape.circle,
            border: Border.all(
              color: AppColors.accent.withValues(alpha: 0.4),
              width: 1.5,
            ),
          ),
          child: const Icon(
            Icons.reply_rounded,
            color: AppColors.accent,
            size: 20,
          ),
        ),
      ),
      child: bubbleWidget,
    );
  }

  Widget _buildCallEventCard(BuildContext context, bool mine) {
    Map<String, dynamic> info = {};
    try {
      final decoded = jsonDecode(message.text);
      if (decoded is Map) info = Map<String, dynamic>.from(decoded);
    } catch (_) {}

    final isVideo = info['callType'] == 'video' ||
        message.text.toLowerCase().contains('video');
    final status = info['status']?.toString() ?? 'ended';
    final durSec = (info['durationSec'] is num)
        ? (info['durationSec'] as num).toInt()
        : (int.tryParse(info['durationSec']?.toString() ?? '') ?? 0);
    final isMissed = status == 'missed' || status == 'no_answer';
    final isRejected = status == 'rejected';
    final isRed = isMissed || isRejected;

    final startDt = DateTime.tryParse(info['startedAt']?.toString() ?? '')?.toLocal() ??
        message.createdAt?.toLocal();
    final endDt = DateTime.tryParse(info['endedAt']?.toString() ?? '')?.toLocal();

    final startStr = startDt != null ? formatMessageTime(startDt) : (message.time ?? '');
    final endStr = endDt != null ? formatMessageTime(endDt) : '';

    String title;
    if (isMissed) {
      title = mine
          ? (isVideo ? 'Outgoing video call' : 'Outgoing voice call')
          : (isVideo ? 'Missed video call' : 'Missed voice call');
    } else if (isRejected) {
      title = isVideo ? 'Video call declined' : 'Voice call declined';
    } else {
      title = mine
          ? (isVideo ? 'Outgoing video call' : 'Outgoing voice call')
          : (isVideo ? 'Incoming video call' : 'Incoming voice call');
    }

    String durLabel = '';
    if (durSec > 0) {
      final mins = durSec ~/ 60;
      final secs = durSec % 60;
      durLabel = mins > 0 ? '${mins}m ${secs}s' : '${secs}s';
    }

    final timeDetail = StringBuffer();
    if (startStr.isNotEmpty && endStr.isNotEmpty && startStr != endStr) {
      timeDetail.write('$startStr → Cut $endStr');
    } else if (endStr.isNotEmpty) {
      timeDetail.write('Cut $endStr');
    } else if (startStr.isNotEmpty) {
      timeDetail.write(startStr);
    }
    if (durLabel.isNotEmpty) {
      if (timeDetail.isNotEmpty) timeDetail.write(' • ');
      timeDetail.write(durLabel);
    } else if (isMissed) {
      if (timeDetail.isNotEmpty) timeDetail.write(' • ');
      timeDetail.write('No answer');
    } else if (isRejected) {
      if (timeDetail.isNotEmpty) timeDetail.write(' • ');
      timeDetail.write('Declined');
    }

    final badgeColor = isRed ? const Color(0xFFEF4444) : const Color(0xFF25D366);
    final IconData iconData = isRed
        ? (isVideo ? Icons.missed_video_call_rounded : Icons.phone_missed_rounded)
        : (isVideo
              ? Icons.videocam_rounded
              : (mine ? Icons.call_made_rounded : Icons.call_received_rounded));

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Align(
        alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
        child: GestureDetector(
          onTap: () {
            if (thread == null || thread!.isGroup) return;
            Navigator.of(context).push(
              qRoute(
                isVideo
                    ? VideoCallScreen(
                        name: thread!.header,
                        recipientId: thread!.peerId,
                        photo: thread!.photo,
                        chatId: thread!.chatId,
                      )
                    : VoiceCallScreen(
                        name: thread!.header,
                        recipientId: thread!.peerId,
                        photo: thread!.photo,
                        chatId: thread!.chatId,
                      ),
              ),
            );
          },
          child: Container(
            constraints: BoxConstraints(
              maxWidth: MediaQuery.sizeOf(context).width * 0.76,
            ),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: mine ? AppColors.bubbleMine(color) : AppColors.bubbleIn,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: isRed
                    ? badgeColor.withValues(alpha: 0.45)
                    : AppColors.ink.withValues(alpha: 0.08),
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: badgeColor.withValues(alpha: 0.16),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(iconData, color: badgeColor, size: 20),
                ),
                const SizedBox(width: 10),
                Flexible(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        title,
                        style: TextStyle(
                          color: isRed && !mine
                              ? const Color(0xFFFF6B6B)
                              : AppColors.ink,
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        timeDetail.toString(),
                        style: TextStyle(
                          color: AppColors.inkSoft,
                          fontSize: 11.5,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _TypingIndicatorBubble extends StatefulWidget {
  const _TypingIndicatorBubble({this.userName});

  final String? userName;

  @override
  State<_TypingIndicatorBubble> createState() => _TypingIndicatorBubbleState();
}

class _TypingIndicatorBubbleState extends State<_TypingIndicatorBubble>
    with SingleTickerProviderStateMixin {
  late final AnimationController _anim;

  @override
  void initState() {
    super.initState();
    _anim = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
    )..repeat();
  }

  @override
  void dispose() {
    _anim.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Align(
        alignment: Alignment.centerLeft,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: AppColors.bubbleIn,
            borderRadius: const BorderRadius.only(
              topLeft: Radius.circular(18),
              topRight: Radius.circular(18),
              bottomLeft: Radius.circular(6),
              bottomRight: Radius.circular(18),
            ),
            border: Border.all(color: AppColors.ink.withValues(alpha: 0.06)),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.18),
                blurRadius: 8,
                offset: const Offset(0, 3),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (widget.userName != null && widget.userName!.isNotEmpty) ...[
                Text(
                  widget.userName!,
                  style: TextStyle(
                    color: _getSenderColor(widget.userName!),
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 4),
              ],
              AnimatedBuilder(
                animation: _anim,
                builder: (context, child) {
                  return Row(
                    mainAxisSize: MainAxisSize.min,
                    children: List.generate(3, (i) {
                      final offset = i * 0.2;
                      final val = ((_anim.value + offset) % 1.0);
                      final scale = 0.6 + 0.4 * (1 - (val - 0.5).abs() * 2);
                      return Container(
                        margin: const EdgeInsets.symmetric(horizontal: 2.5),
                        width: 7,
                        height: 7,
                        decoration: BoxDecoration(
                          color: AppColors.accent.withValues(
                            alpha: 0.4 + 0.6 * scale,
                          ),
                          shape: BoxShape.circle,
                        ),
                      );
                    }),
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

Widget _buildStoryReplyBubble(String text, {required bool mine}) {
  String storyQuote = 'Status update';
  String replyText = text;

  if (text.startsWith('Story reply to "')) {
    final endQuoteIdx = text.indexOf('":\n');
    if (endQuoteIdx != -1) {
      storyQuote = text.substring('Story reply to "'.length, endQuoteIdx);
      replyText = text.substring(endQuoteIdx + 3).trim();
    }
  } else if (text.startsWith('Story reply:\n')) {
    storyQuote = 'Status';
    replyText = text.substring('Story reply:\n'.length).trim();
  }

  return Container(
    constraints: const BoxConstraints(minWidth: 160),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          margin: const EdgeInsets.only(bottom: 6),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: mine ? 0.22 : 0.08),
            borderRadius: BorderRadius.circular(10),
            border: const Border(
              left: BorderSide(color: Color(0xFF25D366), width: 3.5),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.history_toggle_off_rounded,
                    size: 14,
                    color: Color(0xFF25D366),
                  ),
                  SizedBox(width: 4),
                  Text(
                    'Status Reply',
                    style: TextStyle(
                      color: Color(0xFF25D366),
                      fontWeight: FontWeight.w800,
                      fontSize: 11,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 2),
              Text(
                storyQuote,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: mine
                      ? Colors.white.withValues(alpha: 0.85)
                      : AppColors.inkSoft,
                  fontStyle: FontStyle.italic,
                  fontSize: 12.5,
                ),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
          child: Text(
            replyText,
            style: TextStyle(
              color: mine ? Colors.white : AppColors.ink,
              fontSize: 15,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
      ],
    ),
  );
}

Widget _bubbleBody(ChatMessage message, {bool mine = false}) {
  // Auto-detect audio / voice message (Highest priority - never gets hijacked by image)
  if (message.kind == ChatKind.audio ||
      isAudioUrl(message.text) ||
      (message.fileUrl != null && isAudioUrl(message.fileUrl!)) ||
      (message.path != null && isAudioUrl(message.path!))) {
    return ChatVoiceBubble(message: message, mine: mine);
  }

  // Auto-detect video
  if (message.kind == ChatKind.video ||
      isVideoUrl(message.text) ||
      (message.fileUrl != null && isVideoUrl(message.fileUrl!))) {
    return ChatVideoBubble(message: message, mine: mine);
  }

  // Auto-detect location
  if (message.kind == ChatKind.location || isLocationUrl(message.text)) {
    return ChatLocationBubble(message: message, mine: mine);
  }

  // Auto-detect image
  if (message.kind == ChatKind.image ||
      isImageUrl(message.text) ||
      (message.fileUrl != null && isImageUrl(message.fileUrl!))) {
    return ChatImageBubble(message: message);
  }

  // Auto-detect Story / Status reply
  if (message.text.startsWith('Story reply')) {
    return _buildStoryReplyBubble(message.text, mine: mine);
  }

  // Auto-detect Missed Call
  final lowerText = message.text.toLowerCase();
  if (lowerText.contains('missed voice call') ||
      lowerText.contains('missed video call') ||
      lowerText.contains('missed call')) {
    final isVideo = lowerText.contains('video');
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: Colors.redAccent.withValues(alpha: 0.15),
              shape: BoxShape.circle,
            ),
            child: Icon(
              isVideo ? Icons.videocam_off_rounded : Icons.phone_missed_rounded,
              color: Colors.redAccent,
              size: 20,
            ),
          ),
          const SizedBox(width: 10),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                isVideo ? 'Missed Video Call' : 'Missed Voice Call',
                style: const TextStyle(
                  color: Colors.redAccent,
                  fontWeight: FontWeight.w800,
                  fontSize: 14,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                'Tap to call back',
                style: TextStyle(
                  color: AppColors.inkSoft.withValues(alpha: 0.7),
                  fontSize: 11,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  switch (message.kind) {
    case ChatKind.pdf:
      return _fileCard(
        message,
        Icons.picture_as_pdf_rounded,
        const Color(0xFFD4656A),
      );
    case ChatKind.doc:
      return _fileCard(
        message,
        Icons.description_rounded,
        const Color(0xFF3D8FD1),
      );
    case ChatKind.contact:
      final lines = message.text.split('\n');
      final name = lines.first;
      final phone = lines.length > 1 ? lines[1] : '';
      return SizedBox(
        width: 210,
        child: Row(
          children: [
            QAvatar(name: name, size: 40, colorIndex: 2),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: AppColors.ink,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  if (phone.isNotEmpty)
                    Text(
                      phone,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: AppColors.inkSoft, fontSize: 12),
                    ),
                ],
              ),
            ),
          ],
        ),
      );
    case ChatKind.text:
    default:
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
        child: _LinkifiedText(text: message.text, mine: mine),
      );
  }
}

class _LinkifiedText extends StatefulWidget {
  const _LinkifiedText({required this.text, required this.mine});

  final String text;
  final bool mine;

  @override
  State<_LinkifiedText> createState() => _LinkifiedTextState();
}

class _LinkifiedTextState extends State<_LinkifiedText> {
  final List<TapGestureRecognizer> _recognizers = [];

  @override
  void dispose() {
    for (final r in _recognizers) {
      r.dispose();
    }
    super.dispose();
  }

  void _openUrl(String rawUrl) async {
    var url = rawUrl.trim();
    while (url.isNotEmpty &&
        RegExp(r'[.,;!?)]').hasMatch(url[url.length - 1])) {
      url = url.substring(0, url.length - 1);
    }
    if (!url.startsWith('http://') && !url.startsWith('https://')) {
      url = 'https://$url';
    }
    try {
      final uri = Uri.parse(url);
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    for (final r in _recognizers) {
      r.dispose();
    }
    _recognizers.clear();

    final text = widget.text;
    final regex = RegExp(
      r'(https?:\/\/[^\s]+|www\.[^\s]+)',
      caseSensitive: false,
    );
    final spans = <InlineSpan>[];
    int lastMatchEnd = 0;

    for (final match in regex.allMatches(text)) {
      if (match.start > lastMatchEnd) {
        spans.add(
          TextSpan(
            text: text.substring(lastMatchEnd, match.start),
            style: TextStyle(color: AppColors.ink, fontSize: 15, height: 1.3),
          ),
        );
      }
      final rawUrl = match.group(0)!;
      final recognizer = TapGestureRecognizer()..onTap = () => _openUrl(rawUrl);
      _recognizers.add(recognizer);

      final linkColor = widget.mine
          ? const Color(0xFF80D8FF)
          : const Color(0xFF29B6F6);
      spans.add(
        TextSpan(
          text: rawUrl,
          style: TextStyle(
            color: linkColor,
            fontSize: 15,
            height: 1.3,
            decoration: TextDecoration.underline,
            decorationColor: linkColor,
            fontWeight: FontWeight.w600,
          ),
          recognizer: recognizer,
        ),
      );
      lastMatchEnd = match.end;
    }

    if (lastMatchEnd < text.length) {
      spans.add(
        TextSpan(
          text: text.substring(lastMatchEnd),
          style: TextStyle(color: AppColors.ink, fontSize: 15, height: 1.3),
        ),
      );
    }

    if (spans.isEmpty) {
      return Text(
        text,
        style: TextStyle(color: AppColors.ink, fontSize: 15, height: 1.3),
      );
    }

    return Text.rich(TextSpan(children: spans));
  }
}

Widget _fileCard(ChatMessage message, IconData icon, Color color) {
  final label = message.kind == ChatKind.pdf
      ? 'PDF'
      : message.kind == ChatKind.video
      ? 'VID'
      : message.kind == ChatKind.image
      ? 'IMG'
      : 'DOC';
  return ClipRRect(
    borderRadius: BorderRadius.circular(12),
    child: SizedBox(
      width: 228,
      height: 78,
      child: Row(
        children: [
          Expanded(
            child: ColoredBox(
              color: color,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(icon, color: Colors.white, size: 26),
                  const SizedBox(height: 2),
                  Text(
                    label,
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w800,
                      fontSize: 11,
                    ),
                  ),
                ],
              ),
            ),
          ),
          Expanded(
            child: ColoredBox(
              color: Colors.black.withValues(alpha: 0.14),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    message.text,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: AppColors.ink,
                      fontWeight: FontWeight.w800,
                      fontSize: 13,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

Future<void> _contactCall(BuildContext context, ChatMessage message) async {
  final lines = message.text.split('\n');
  final name = lines.first.trim();
  final phone = lines.length > 1 ? lines.sublist(1).join(' ').trim() : '';
  final s = S.of(context);
  await showModalBottomSheet<void>(
    context: context,
    backgroundColor: AppColors.card,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (sheet) {
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 22, 24, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              QAvatar(name: name, size: 72, colorIndex: 2),
              const SizedBox(height: 12),
              Text(
                name,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: AppColors.ink,
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                ),
              ),
              if (phone.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(
                  phone,
                  style: TextStyle(color: AppColors.inkSoft, fontSize: 15),
                ),
              ],
              const SizedBox(height: 18),
              SizedBox(
                width: double.infinity,
                height: 48,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: AppColors.accent,
                    borderRadius: BorderRadius.circular(24),
                  ),
                  child: TextButton.icon(
                    onPressed: () async {
                      Navigator.pop(sheet);
                      final number = phone.replaceAll(RegExp(r'[^\d+]'), '');
                      if (number.isEmpty) {
                        return;
                      }
                      try {
                        await const MethodChannel(
                          'qapp/open_file',
                        ).invokeMethod<bool>('dial', {'number': number});
                      } catch (_) {}
                    },
                    icon: const Icon(
                      Icons.call_rounded,
                      color: AppColors.onAccent,
                    ),
                    label: Text(
                      s.voiceCall,
                      style: const TextStyle(
                        color: AppColors.onAccent,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}

class _ChatCamera extends StatefulWidget {
  const _ChatCamera();

  @override
  State<_ChatCamera> createState() => _ChatCameraState();
}

class _ChatCameraState extends State<_ChatCamera> {
  int? _viewId;
  var _busy = false;
  var _ready = false;

  @override
  void initState() {
    super.initState();
    _grant();
  }

  Future<void> _grant() async {
    try {
      final ok = await const MethodChannel(
        'qapp/camera_perm',
      ).invokeMethod<bool>('grant');
      if (mounted) {
        setState(() => _ready = ok == true);
      }
    } catch (_) {}
  }

  Future<void> _snap() async {
    final id = _viewId;
    if (id == null || _busy) {
      return;
    }
    setState(() => _busy = true);
    try {
      final raw = await MethodChannel(
        'qapp/camera_$id',
      ).invokeMethod<Uint8List>('snap');
      if (!mounted) {
        return;
      }
      Navigator.of(context).pop(raw);
    } catch (_) {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Column(
          children: [
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: IconButton(
                onPressed: () => Navigator.pop(context),
                icon: const Icon(Icons.close_rounded, color: Colors.white),
              ),
            ),
            Expanded(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(24),
                child: _ready && defaultTargetPlatform == TargetPlatform.android
                    ? _CamView(onReady: (id) => _viewId = id)
                    : const Center(
                        child: Icon(
                          Icons.photo_camera_rounded,
                          color: Colors.white54,
                          size: 48,
                        ),
                      ),
              ),
            ),
            const SizedBox(height: 16),
            GestureDetector(
              onTap: _busy ? null : _snap,
              child: Container(
                width: 68,
                height: 68,
                margin: const EdgeInsets.only(bottom: 16),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: AppColors.accent, width: 4),
                ),
                child: Icon(
                  Icons.circle,
                  color: _busy ? AppColors.faint : AppColors.accent,
                  size: 42,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CamView extends StatelessWidget {
  const _CamView({required this.onReady});

  final ValueChanged<int> onReady;

  @override
  Widget build(BuildContext context) {
    return PlatformViewLink(
      viewType: 'qapp/camera',
      surfaceFactory: (context, controller) {
        return AndroidViewSurface(
          controller: controller as AndroidViewController,
          gestureRecognizers: const <Factory<OneSequenceGestureRecognizer>>{},
          hitTestBehavior: PlatformViewHitTestBehavior.opaque,
        );
      },
      onCreatePlatformView: (params) {
        final view = PlatformViewsService.initExpensiveAndroidView(
          id: params.id,
          viewType: 'qapp/camera',
          layoutDirection: Directionality.of(context),
          creationParams: null,
          creationParamsCodec: const StandardMessageCodec(),
          onFocus: () => params.onFocusChanged(true),
        );
        view
          ..addOnPlatformViewCreatedListener((id) {
            params.onPlatformViewCreated(id);
            onReady(id);
          })
          ..create();
        return view;
      },
    );
  }
}
