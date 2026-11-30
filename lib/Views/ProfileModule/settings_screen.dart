import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:qapp/Services/account_moderation_service.dart';
import 'package:qapp/Services/call_feedback_service.dart';
import 'package:qapp/Utills/token_storage.dart';
import 'package:qapp/Views/AuthModule/model/auth_vm.dart';
import 'package:qapp/Views/AuthModule/welcome_screen.dart';
import 'package:qapp/Views/ChatModule/model/chat_vm.dart';
import 'package:qapp/data/demo_data.dart';
import 'package:qapp/l10n/app_lang.dart';
import 'package:qapp/l10n/app_messages.dart';
import 'package:qapp/l10n/packs.dart';
import 'package:qapp/theme/app_theme.dart';
import 'package:qapp/theme/q_route.dart';
import 'package:qapp/widgets/q_avatar.dart';
import 'package:qapp/widgets/q_background.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key, this.tab = false});

  final bool tab;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final code = LangScope.codeOf(context);
    return Scaffold(
      backgroundColor: AppColors.background,
      body: QBackground(
        child: SafeArea(
          bottom: !tab,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
            children: [
              if (tab)
                _YouHeader(name: MyProfile.name, bio: MyProfile.bio, photo: MyProfile.photo)
              else ...[
                Row(
                  children: [
                    IconButton(
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.arrow_back_ios_new_rounded),
                    ),
                    Expanded(child: Text(s.settings, style: AppText.title)),
                  ],
                ),
                const SizedBox(height: 8),
                _YouHeader(name: MyProfile.name, bio: MyProfile.bio, photo: MyProfile.photo),
              ],
              const SizedBox(height: 22),
              Text(
                s.language,
                style: TextStyle(
                  color: AppColors.ink,
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 4),
              Text(s.languageHint, style: AppText.subtitle),
              const SizedBox(height: 12),
              DecoratedBox(
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: DropdownButtonHideUnderline(
                    child: DropdownButton<String>(
                      value: code,
                      isExpanded: true,
                      menuMaxHeight: 380,
                      dropdownColor: AppColors.card,
                      borderRadius: BorderRadius.circular(16),
                      icon: Icon(
                        Icons.arrow_drop_down_rounded,
                        color: AppColors.ink,
                      ),
                      items: [
                        for (final language in appLanguages)
                          DropdownMenuItem(
                            value: language.code,
                            child: Text(
                              language.label,
                              style: TextStyle(
                                color: AppColors.ink,
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                      ],
                      onChanged: (value) {
                        if (value != null) {
                          AppLang.instance.use(value);
                        }
                      },
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 22),
              _NotificationToggleTile(
                title: s.notifications,
                subtitle: s.notificationsHint,
              ),
              _InfoTile(
                icon: Icons.rate_review_rounded,
                title: 'My Call Feedback',
                subtitle: 'View your call ratings & submitted feedback',
                onTap: () => _showMyCallFeedbackSheet(context),
              ),
              _AdminWarningsTile(
                onTap: () => _showAdminWarningsSheet(context),
              ),
              _InfoTile(
                icon: Icons.block_rounded,
                title: 'Blocked Contacts',
                subtitle: 'View, search & unblock blocked users',
                onTap: () => _showBlockedContactsSheet(context),
              ),
              _InfoTile(
                icon: Icons.lock_outline_rounded,
                title: s.privacy,
                subtitle: s.privacyHint,
                onTap: () => _showBlockedContactsSheet(context),
              ),
              _InfoTile(
                icon: Icons.info_outline_rounded,
                title: s.about,
                subtitle: s.aboutHint,
              ),
              const _LogoutTile(),
            ],
          ),
        ),
      ),
    );
  }
}

class _YouHeader extends StatefulWidget {
  const _YouHeader({
    required this.name,
    required this.bio,
    required this.photo,
  });

  final String name;
  final String bio;
  final Uint8List? photo;

  @override
  State<_YouHeader> createState() => _YouHeaderState();
}

class _YouHeaderState extends State<_YouHeader> {
  Uint8List? _photoBytes;
  bool _uploading = false;

  @override
  void initState() {
    super.initState();
    _photoBytes = widget.photo ?? MyProfile.photo;
  }

  Future<void> _pickAndUploadPhoto() async {
    if (_uploading) return;
    try {
      final file = await FilePicker.pickFile(
        type: FileType.image,
        compressionQuality: 70,
      );
      if (file == null || file.path == null) return;
      final bytes = await File(file.path!).readAsBytes();
      if (bytes.isEmpty) return;
      setState(() {
        _photoBytes = bytes;
        _uploading = true;
      });
      final updated = await AuthController.instance.updateUserPhoto(bytes);
      final userObj = updated['user'] is Map ? updated['user'] as Map : updated;
      final url = userObj['profile_image_url']?.toString() ?? userObj['photoUrl']?.toString() ?? '';
      if (url.isNotEmpty) {
        await TokenStorage.instance.updatePhotoUrl(url);
        MyProfile.photoUrl = url;
      }
      MyProfile.photo = bytes;
      if (mounted) {
        setState(() => _uploading = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(AppMessages.t('Profile photo updated!')),
            backgroundColor: AppColors.accent,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() => _uploading = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Photo update error: $e'),
            backgroundColor: Colors.redAccent,
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final shown = widget.name.trim().isEmpty ? S.of(context).you : widget.name.trim();
    return Column(
      children: [
        const SizedBox(height: 12),
        Center(
          child: Stack(
            children: [
              QAvatar(
                name: shown,
                size: 96,
                bytes: _photoBytes,
                photo: MyProfile.photoUrl,
              ),
              if (_uploading)
                Positioned.fill(
                  child: Container(
                    decoration: const BoxDecoration(
                      color: Colors.black45,
                      shape: BoxShape.circle,
                    ),
                    child: const Center(
                      child: CircularProgressIndicator(
                        strokeWidth: 2.5,
                        color: AppColors.accent,
                      ),
                    ),
                  ),
                ),
              Positioned(
                right: 0,
                bottom: 0,
                child: GestureDetector(
                  onTap: _pickAndUploadPhoto,
                  child: Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(
                      color: AppColors.accent,
                      shape: BoxShape.circle,
                      border: Border.all(color: AppColors.background, width: 2.5),
                    ),
                    child: const Icon(
                      Icons.camera_alt_rounded,
                      size: 16,
                      color: Colors.black,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Text(
          shown,
          textAlign: TextAlign.center,
          style: TextStyle(
            color: AppColors.ink,
            fontSize: 24,
            fontWeight: FontWeight.w800,
          ),
        ),
        if (widget.bio.trim().isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(widget.bio.trim(), textAlign: TextAlign.center, style: AppText.subtitle),
        ],
      ],
    );
  }
}

class _LogoutTile extends StatefulWidget {
  const _LogoutTile();

  @override
  State<_LogoutTile> createState() => _LogoutTileState();
}

class _LogoutTileState extends State<_LogoutTile> {
  bool _busy = false;

  Future<void> _logout() async {
    if (_busy) return;
    final s = S.of(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: AppColors.card,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: Text(
          s.logoutAsk,
          style: TextStyle(color: AppColors.ink, fontWeight: FontWeight.w800),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(s.cancel, style: TextStyle(color: AppColors.inkSoft)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(s.logout, style: const TextStyle(color: Color(0xFFFF8A80), fontWeight: FontWeight.w800)),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _busy = true);
    await AuthController.instance.logout();
    MyProfile.name = '';
    MyProfile.bio = '';
    MyProfile.photo = null;
    if (!mounted) return;
    Navigator.of(context).pushAndRemoveUntil(
      qRoute(const WelcomeScreen()),
      (route) => false,
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return _InfoTile(
      icon: Icons.logout_rounded,
      title: _busy ? '...' : s.logout,
      subtitle: s.logoutSub,
      onTap: _busy ? null : _logout,
    );
  }
}

class _InfoTile extends StatelessWidget {
  const _InfoTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        child: ListTile(
          onTap: onTap,
          leading: Icon(icon, color: AppColors.ink),
          title: Text(
            title,
            style: TextStyle(
              color: AppColors.ink,
              fontWeight: FontWeight.w700,
            ),
          ),
          subtitle: Text(subtitle, style: AppText.subtitle),
        ),
      ),
    );
  }
}

void _showBlockedContactsSheet(BuildContext context) {
  showModalBottomSheet<void>(
    context: context,
    backgroundColor: AppColors.surface,
    isScrollControlled: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
    ),
    builder: (sheetCtx) {
      return _BlockedContactsSheet();
    },
  );
}

class _BlockedContactsSheet extends StatefulWidget {
  @override
  State<_BlockedContactsSheet> createState() => _BlockedContactsSheetState();
}

class _BlockedContactsSheetState extends State<_BlockedContactsSheet> {
  List<Map<String, dynamic>> _blocked = [];
  bool _loading = true;
  String _search = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final list = await ChatViewModel.instance.getBlockedUsers();
    if (mounted) {
      setState(() {
        _blocked = list;
        _loading = false;
      });
    }
  }

  String _formatBlockedDate(dynamic raw) {
    if (raw == null) return '';
    final dt = DateTime.tryParse(raw.toString())?.toLocal();
    if (dt == null) return '';
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    return 'Blocked ${dt.day} ${months[dt.month - 1]} ${dt.year}';
  }

  Future<void> _unblock(Map<String, dynamic> user) async {
    final id = user['id']?.toString();
    if (id == null) return;
    await ChatViewModel.instance.unblockUser(id);
    for (final t in ChatBook.instance.threads) {
      if (t.peerId == id) {
        t.blocked = false;
      }
    }
    ChatBook.instance.ping();
    setState(() => _blocked.removeWhere((u) => u['id']?.toString() == id));
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('${user['name'] ?? 'User'} unblocked')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final q = _search.trim().toLowerCase();
    final filtered = q.isEmpty
        ? _blocked
        : _blocked.where((u) {
            final name = (u['name']?.toString() ?? '').toLowerCase();
            final phone = (u['phone']?.toString() ?? '').toLowerCase();
            return name.contains(q) || phone.contains(q);
          }).toList();

    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          16,
          16,
          16,
          MediaQuery.of(context).viewInsets.bottom + 24,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.block_rounded, color: Colors.redAccent),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Blocked Contacts (${_blocked.length})',
                    style: TextStyle(
                      color: AppColors.ink,
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (!_loading && _blocked.isNotEmpty) ...[
              TextField(
                onChanged: (v) => setState(() => _search = v),
                style: TextStyle(color: AppColors.ink, fontSize: 14),
                decoration: InputDecoration(
                  hintText: 'Search blocked contacts...',
                  hintStyle: TextStyle(color: AppColors.faint, fontSize: 13.5),
                  prefixIcon: Icon(Icons.search_rounded, color: AppColors.faint, size: 20),
                  filled: true,
                  fillColor: AppColors.card,
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
              const SizedBox(height: 10),
            ],
            if (_loading)
              const Padding(
                padding: EdgeInsets.all(24),
                child: Center(child: CircularProgressIndicator(color: AppColors.accent)),
              )
            else if (filtered.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 28),
                child: Center(
                  child: Text(
                    _blocked.isEmpty ? 'No blocked contacts' : 'No matching blocked user',
                    style: AppText.subtitle,
                  ),
                ),
              )
            else
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 380),
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: filtered.length,
                  itemBuilder: (ctx, idx) {
                    final u = filtered[idx];
                    final blockedDate = _formatBlockedDate(u['blocked_at']);
                    final phone = u['phone']?.toString() ?? '';
                    final sub = blockedDate.isNotEmpty
                        ? '$phone${phone.isNotEmpty ? ' • ' : ''}$blockedDate'
                        : phone;
                    return ListTile(
                      contentPadding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                      leading: QAvatar(
                        name: u['name']?.toString() ?? 'User',
                        photo: u['profile_image_url']?.toString(),
                        size: 42,
                      ),
                      title: Text(
                        u['name']?.toString() ?? 'User',
                        style: TextStyle(color: AppColors.ink, fontWeight: FontWeight.w700),
                      ),
                      subtitle: Text(sub, style: AppText.subtitle),
                      trailing: TextButton(
                        onPressed: () => _unblock(u),
                        child: const Text(
                          'Unblock',
                          style: TextStyle(color: AppColors.accent, fontWeight: FontWeight.w700),
                        ),
                      ),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _NotificationToggleTile extends StatefulWidget {
  const _NotificationToggleTile({required this.title, required this.subtitle});

  final String title;
  final String subtitle;

  @override
  State<_NotificationToggleTile> createState() => _NotificationToggleTileState();
}

class _NotificationToggleTileState extends State<_NotificationToggleTile> {
  bool _enabled = true;

  @override
  void initState() {
    super.initState();
    _loadState();
  }

  Future<void> _loadState() async {
    final prefs = await SharedPreferences.getInstance();
    if (mounted) {
      setState(() {
        _enabled = prefs.getBool('app_notifications_enabled') ?? true;
      });
    }
  }

  Future<void> _toggle(bool val) async {
    setState(() => _enabled = val);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('app_notifications_enabled', val);
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        child: ListTile(
          onTap: () => _toggle(!_enabled),
          leading: Icon(
            _enabled ? Icons.notifications_active_rounded : Icons.notifications_off_rounded,
            color: _enabled ? AppColors.accent : AppColors.inkSoft,
          ),
          title: Text(
            widget.title,
            style: TextStyle(
              color: AppColors.ink,
              fontWeight: FontWeight.w700,
            ),
          ),
          subtitle: Text(
            _enabled ? widget.subtitle : 'Notifications disabled',
            style: AppText.subtitle,
          ),
          trailing: Switch.adaptive(
            value: _enabled,
            activeTrackColor: AppColors.accent,
            onChanged: _toggle,
          ),
        ),
      ),
    );
  }
}

void _showMyCallFeedbackSheet(BuildContext context) {
  showModalBottomSheet<void>(
    context: context,
    backgroundColor: AppColors.surface,
    isScrollControlled: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (_) => const _MyCallFeedbackSheet(),
  );
}

class _MyCallFeedbackSheet extends StatefulWidget {
  const _MyCallFeedbackSheet();

  @override
  State<_MyCallFeedbackSheet> createState() => _MyCallFeedbackSheetState();
}

class _MyCallFeedbackSheetState extends State<_MyCallFeedbackSheet> {
  List<Map<String, dynamic>> _items = [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final list = await CallFeedbackService.instance.fetchMyFeedback(limit: 40);
      if (mounted) {
        setState(() {
          _items = list;
          _loading = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = 'Unable to load call feedback right now.';
        });
      }
    }
  }

  static const Map<String, String> _issueLabels = {
    'poor_audio': 'Poor audio quality',
    'voice_breaking': 'Voice breaking',
    'no_sound': 'No sound',
    'echo_noise': 'Echo or background noise',
    'network_problem': 'Network problem',
    'call_disconnected': 'Call disconnected unexpectedly',
    'poor_video': 'Poor video quality',
    'video_freezing': 'Video freezing',
    'camera_not_working': 'Camera not working',
    'audio_problem': 'Audio problem',
    'av_sync_issue': 'Audio-video synchronization issue',
    'audio_quality': 'Audio quality',
    'video_quality': 'Video quality',
    'connection_stability': 'Connection stability',
    'call_experience': 'Call experience',
    'good_audio': 'Good audio quality',
    'clear_video': 'Clear video',
    'smooth_connection': 'Smooth connection',
    'easy_calling': 'Easy calling experience',
    'excellent_overall': 'Excellent overall experience',
    'other': 'Other',
  };

  String _formatIssue(String key) {
    if (_issueLabels.containsKey(key)) return _issueLabels[key]!;
    if (key.isEmpty) return '';
    final spaced = key.replaceAll('_', ' ');
    return spaced[0].toUpperCase() + spaced.substring(1);
  }

  String _formatDate(dynamic raw) {
    final dt = DateTime.tryParse(raw?.toString() ?? '')?.toLocal();
    if (dt == null) return '';
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    final h = dt.hour % 12 == 0 ? 12 : dt.hour % 12;
    final m = dt.minute.toString().padLeft(2, '0');
    final ap = dt.hour >= 12 ? 'PM' : 'AM';
    return '${dt.day} ${months[dt.month - 1]} ${dt.year}, $h:$m $ap';
  }

  String _formatDuration(int sec) {
    if (sec <= 0) return '0s';
    final m = sec ~/ 60;
    final s = sec % 60;
    return m > 0 ? '${m}m ${s}s' : '${s}s';
  }

  Color _statusColor(String status) {
    switch (status.toLowerCase()) {
      case 'resolved':
        return AppColors.accent;
      case 'reviewed':
        return Colors.blueAccent;
      case 'dismissed':
        return Colors.grey;
      default:
        return Colors.amber.shade700;
    }
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                margin: const EdgeInsets.only(bottom: 14),
                decoration: BoxDecoration(
                  color: AppColors.inkSoft.withValues(alpha: 0.35),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: AppColors.accent.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(Icons.rate_review_rounded, color: AppColors.accent, size: 20),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'My Call Feedback',
                    style: TextStyle(
                      color: AppColors.ink,
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                IconButton(
                  onPressed: _load,
                  icon: Icon(Icons.refresh_rounded, color: AppColors.inkSoft, size: 20),
                  tooltip: 'Refresh',
                ),
              ],
            ),
            const SizedBox(height: 10),
            if (_loading)
              const Padding(
                padding: EdgeInsets.all(32),
                child: Center(child: CircularProgressIndicator(color: AppColors.accent)),
              )
            else if (_error != null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 28),
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(_error!, style: AppText.subtitle),
                      const SizedBox(height: 10),
                      TextButton(
                        onPressed: _load,
                        child: const Text('Retry', style: TextStyle(color: AppColors.accent)),
                      ),
                    ],
                  ),
                ),
              )
            else if (_items.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 34),
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.star_border_rounded, size: 40, color: AppColors.inkSoft),
                      const SizedBox(height: 8),
                      Text('No call feedback submitted yet', style: AppText.subtitle),
                    ],
                  ),
                ),
              )
            else
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.of(context).size.height * 0.62,
                ),
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: _items.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 10),
                  itemBuilder: (ctx, idx) {
                    final item = _items[idx];
                    final isVideo = item['callType']?.toString() == 'video';
                    final contact = item['contactName']?.toString() ?? 'Qapp User';
                    final rating = (item['rating'] as num?)?.toInt() ?? 0;
                    final durSec = (item['durationSec'] as num?)?.toInt() ?? 0;
                    final dateStr = _formatDate(item['callDate'] ?? item['createdAt']);
                    final status = item['status']?.toString() ?? 'pending';
                    final comment = item['comment']?.toString() ?? '';
                    final issues = (item['issueCategories'] as List? ?? [])
                        .map((e) => _formatIssue(e.toString()))
                        .where((s) => s.isNotEmpty)
                        .toList();
                    final statusClr = _statusColor(status);

                    return Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: AppColors.card,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: AppColors.accent.withValues(alpha: 0.16),
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              QAvatar(
                                name: contact,
                                photo: item['contactPhoto']?.toString(),
                                size: 38,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        Icon(
                                          isVideo ? Icons.videocam_rounded : Icons.call_rounded,
                                          size: 15,
                                          color: AppColors.accent,
                                        ),
                                        const SizedBox(width: 5),
                                        Expanded(
                                          child: Text(
                                            contact,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              color: AppColors.ink,
                                              fontWeight: FontWeight.w700,
                                              fontSize: 14.5,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      '$dateStr  •  ${_formatDuration(durSec)}',
                                      style: AppText.subtitle.copyWith(fontSize: 11.5),
                                    ),
                                  ],
                                ),
                              ),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                                decoration: BoxDecoration(
                                  color: statusClr.withValues(alpha: 0.14),
                                  borderRadius: BorderRadius.circular(20),
                                ),
                                child: Text(
                                  status[0].toUpperCase() + status.substring(1),
                                  style: TextStyle(
                                    color: statusClr,
                                    fontWeight: FontWeight.w700,
                                    fontSize: 11,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          Row(
                            children: [
                              for (int i = 1; i <= 5; i++)
                                Icon(
                                  i <= rating ? Icons.star_rounded : Icons.star_border_rounded,
                                  size: 18,
                                  color: i <= rating
                                      ? Colors.amber
                                      : AppColors.inkSoft.withValues(alpha: 0.45),
                                ),
                              const SizedBox(width: 8),
                              Text(
                                '$rating/5',
                                style: TextStyle(
                                  color: AppColors.ink,
                                  fontWeight: FontWeight.w700,
                                  fontSize: 12.5,
                                ),
                              ),
                              const SizedBox(width: 8),
                              Text(
                                isVideo ? 'Video Call' : 'Voice Call',
                                style: AppText.subtitle.copyWith(fontSize: 11.5),
                              ),
                            ],
                          ),
                          if (issues.isNotEmpty) ...[
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              children: issues
                                  .map(
                                    (label) => Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 4,
                                      ),
                                      decoration: BoxDecoration(
                                        color: AppColors.surface,
                                        borderRadius: BorderRadius.circular(10),
                                        border: Border.all(
                                          color: AppColors.inkSoft.withValues(alpha: 0.2),
                                        ),
                                      ),
                                      child: Text(
                                        label,
                                        style: TextStyle(
                                          color: AppColors.ink,
                                          fontSize: 11,
                                          fontWeight: FontWeight.w500,
                                        ),
                                      ),
                                    ),
                                  )
                                  .toList(),
                            ),
                          ],
                          if (comment.isNotEmpty) ...[
                            const SizedBox(height: 8),
                            Text(
                              '"$comment"',
                              style: AppText.subtitle.copyWith(
                                fontStyle: FontStyle.italic,
                                fontSize: 12.5,
                              ),
                            ),
                          ],
                        ],
                      ),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _AdminWarningsTile extends StatelessWidget {
  const _AdminWarningsTile({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: AccountModerationService.instance.totalWarningCount,
      builder: (context, total, _) {
        final hasWarnings = total > 0;
        final badgeColor =
            total >= 3 ? const Color(0xFFEF4444) : const Color(0xFFF59E0B);
        return Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Material(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(16),
            clipBehavior: Clip.antiAlias,
            child: ListTile(
              onTap: onTap,
              leading: Icon(
                Icons.warning_amber_rounded,
                color: hasWarnings ? badgeColor : AppColors.ink,
              ),
              title: Text(
                'Admin Warnings',
                style: TextStyle(
                  color: AppColors.ink,
                  fontWeight: FontWeight.w700,
                ),
              ),
              subtitle: Text(
                hasWarnings
                    ? '$total warning${total == 1 ? '' : 's'} received • View history'
                    : 'No admin warnings • Account in good standing',
                style: AppText.subtitle,
              ),
              trailing: hasWarnings
                  ? Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: badgeColor.withValues(alpha: 0.16),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(
                          color: badgeColor.withValues(alpha: 0.45),
                        ),
                      ),
                      child: Text(
                        '$total',
                        style: TextStyle(
                          color: badgeColor,
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    )
                  : Icon(
                      Icons.chevron_right_rounded,
                      color: AppColors.inkSoft,
                    ),
            ),
          ),
        );
      },
    );
  }
}

void _showAdminWarningsSheet(BuildContext context) {
  showModalBottomSheet<void>(
    context: context,
    backgroundColor: AppColors.surface,
    isScrollControlled: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
    ),
    builder: (_) => const _AdminWarningsSheet(),
  );
}

class _AdminWarningsSheet extends StatefulWidget {
  const _AdminWarningsSheet();

  @override
  State<_AdminWarningsSheet> createState() => _AdminWarningsSheetState();
}

class _AdminWarningsSheetState extends State<_AdminWarningsSheet> {
  List<Map<String, dynamic>> _items = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final list =
        await AccountModerationService.instance.fetchWarningHistoryOnly();
    if (!mounted) return;
    setState(() {
      _items = list;
      _loading = false;
    });
  }

  String _fmtDate(dynamic raw) {
    if (raw == null) return '';
    final dt = DateTime.tryParse(raw.toString())?.toLocal();
    if (dt == null) return '';
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    final h12 = dt.hour % 12 == 0 ? 12 : dt.hour % 12;
    final min = dt.minute.toString().padLeft(2, '0');
    final ap = dt.hour >= 12 ? 'PM' : 'AM';
    return '${dt.day} ${months[dt.month - 1]} • $h12:$min $ap';
  }

  @override
  Widget build(BuildContext context) {
    final total = AccountModerationService.instance.totalWarningCount.value;
    final isHighRisk = total >= 3;
    final statusColor = total == 0
        ? AppColors.accent
        : (isHighRisk ? const Color(0xFFEF4444) : const Color(0xFFF59E0B));

    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          18,
          16,
          18,
          16 + MediaQuery.of(context).viewInsets.bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.warning_amber_rounded, color: statusColor),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Admin Warning History ($total)',
                    style: TextStyle(
                      color: AppColors.ink,
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: statusColor.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    total == 0
                        ? 'Good Standing'
                        : (isHighRisk ? '$total Warnings • Risk' : '$total Warned'),
                    style: TextStyle(
                      color: statusColor,
                      fontSize: 11.5,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            if (_loading)
              const Padding(
                padding: EdgeInsets.all(28),
                child: Center(
                  child: CircularProgressIndicator(color: AppColors.accent),
                ),
              )
            else if (_items.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 32),
                child: Center(
                  child: Column(
                    children: [
                      Icon(
                        Icons.verified_user_rounded,
                        size: 40,
                        color: AppColors.accent.withValues(alpha: 0.8),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        'No warnings from Admin',
                        style: TextStyle(
                          color: AppColors.ink,
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Your account has a clean safety record.',
                        style: AppText.subtitle,
                      ),
                    ],
                  ),
                ),
              )
            else
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 420),
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: _items.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 10),
                  itemBuilder: (ctx, idx) {
                    final item = _items[idx];
                    final id = item['id']?.toString() ?? '';
                    final action = item['actionType']?.toString() ?? 'warning';
                    final reason = item['reason']?.toString() ?? '';
                    final warnNo =
                        (item['warningNumber'] as num?)?.toInt() ?? (_items.length - idx);
                    final isAck = item['acknowledgedAt'] != null;
                    final dateStr = _fmtDate(item['createdAt']);
                    final itemColor = action == 'unblock'
                        ? AppColors.accent
                        : (warnNo >= 3 || action != 'warning'
                            ? const Color(0xFFEF4444)
                            : const Color(0xFFF59E0B));

                    return Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: AppColors.card,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: itemColor.withValues(alpha: isAck ? 0.25 : 0.65),
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Container(
                                padding: const EdgeInsets.all(6),
                                decoration: BoxDecoration(
                                  color: itemColor.withValues(alpha: 0.16),
                                  shape: BoxShape.circle,
                                ),
                                child: Icon(
                                  action == 'unblock'
                                      ? Icons.verified_user_rounded
                                      : Icons.warning_amber_rounded,
                                  color: itemColor,
                                  size: 18,
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      action == 'unblock'
                                          ? 'Account Restored'
                                          : 'Admin Warning #$warnNo',
                                      style: TextStyle(
                                        color: AppColors.ink,
                                        fontWeight: FontWeight.w800,
                                        fontSize: 14,
                                      ),
                                    ),
                                    if (dateStr.isNotEmpty)
                                      Text(
                                        dateStr,
                                        style: AppText.subtitle.copyWith(fontSize: 11),
                                      ),
                                  ],
                                ),
                              ),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 9,
                                  vertical: 4,
                                ),
                                decoration: BoxDecoration(
                                  color: (isAck ? AppColors.accent : itemColor)
                                      .withValues(alpha: 0.14),
                                  borderRadius: BorderRadius.circular(20),
                                ),
                                child: Text(
                                  isAck ? 'Acknowledged' : 'Pending OK',
                                  style: TextStyle(
                                    color: isAck ? AppColors.accent : itemColor,
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          if (reason.isNotEmpty) ...[
                            const SizedBox(height: 8),
                            Text(
                              reason,
                              style: TextStyle(
                                color: AppColors.inkSoft,
                                fontSize: 13,
                                height: 1.4,
                              ),
                            ),
                          ],
                          if (!isAck &&
                              (action == 'warning' || action == 'temp_suspension')) ...[
                            const SizedBox(height: 10),
                            Align(
                              alignment: Alignment.centerRight,
                              child: ElevatedButton(
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: itemColor,
                                  foregroundColor: Colors.white,
                                  elevation: 0,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 14,
                                    vertical: 6,
                                  ),
                                  minimumSize: const Size(0, 32),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                ),
                                onPressed: () async {
                                  await AccountModerationService.instance
                                      .acknowledgeWarning(id);
                                  await _load();
                                },
                                child: const Text(
                                  'OK',
                                  style: TextStyle(
                                    fontWeight: FontWeight.w800,
                                    fontSize: 12,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }
}
