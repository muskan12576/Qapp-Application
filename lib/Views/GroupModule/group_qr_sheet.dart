import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:qapp/Views/GroupModule/model/group_vm.dart';

class GroupQrSheet extends StatefulWidget {
  const GroupQrSheet({
    super.key,
    required this.groupId,
    required this.groupTitle,
    this.isAdmin = false,
  });

  final String groupId;
  final String groupTitle;
  final bool isAdmin;

  static Future<void> show(
    BuildContext context, {
    required String groupId,
    required String groupTitle,
    bool isAdmin = false,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF141B24),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (_) => GroupQrSheet(
        groupId: groupId,
        groupTitle: groupTitle,
        isAdmin: isAdmin,
      ),
    );
  }

  @override
  State<GroupQrSheet> createState() => _GroupQrSheetState();
}

class _GroupQrSheetState extends State<GroupQrSheet> {
  final GroupViewModel _vm = GroupViewModel.instance;
  bool _loading = true;
  bool _resetting = false;
  String? _qrPayload;
  String? _inviteCode;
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
    final data = await _vm.getGroupInviteCode(widget.groupId);
    if (!mounted) return;
    if (data == null || data['qrPayload'] == null) {
      setState(() {
        _error = 'Could not load group QR code';
        _loading = false;
      });
      return;
    }
    setState(() {
      _qrPayload = data['qrPayload'].toString();
      _inviteCode = data['inviteCode']?.toString();
      _loading = false;
    });
  }

  Future<void> _resetCode() async {
    setState(() => _resetting = true);
    final data = await _vm.resetGroupInviteCode(widget.groupId);
    if (!mounted) return;
    setState(() {
      _resetting = false;
      if (data != null && data['qrPayload'] != null) {
        _qrPayload = data['qrPayload'].toString();
        _inviteCode = data['inviteCode']?.toString();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(22, 14, 22, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 40,
              height: 4,
              margin: const EdgeInsets.only(bottom: 16),
              decoration: BoxDecoration(
                color: Colors.white24,
                borderRadius: BorderRadius.circular(4),
              ),
            ),
            Text(
              widget.groupTitle,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 19,
                fontWeight: FontWeight.w700,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 6),
            const Text(
              'Scan this QR code in Qapp to join this group instantly',
              style: TextStyle(color: Colors.white60, fontSize: 13),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 20),
            if (_loading)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 48),
                child: CircularProgressIndicator(color: Color(0xFF3DDC97)),
              )
            else if (_error != null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 32),
                child: Text(_error!, style: const TextStyle(color: Colors.redAccent)),
              )
            else ...[
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: QrImageView(
                  data: _qrPayload!,
                  version: QrVersions.auto,
                  size: 220,
                  backgroundColor: Colors.white,
                ),
              ),
              const SizedBox(height: 14),
              if (_inviteCode != null)
                GestureDetector(
                  onTap: () {
                    Clipboard.setData(ClipboardData(text: _inviteCode!));
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Group invite code copied')),
                    );
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                    decoration: BoxDecoration(
                      color: Colors.white10,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          _inviteCode!,
                          style: const TextStyle(
                            color: Color(0xFF5EEAD4),
                            fontWeight: FontWeight.w700,
                            letterSpacing: 1.2,
                          ),
                        ),
                        const SizedBox(width: 8),
                        const Icon(Icons.copy_rounded, size: 16, color: Colors.white70),
                      ],
                    ),
                  ),
                ),
              if (widget.isAdmin) ...[
                const SizedBox(height: 14),
                TextButton.icon(
                  onPressed: _resetting ? null : _resetCode,
                  icon: const Icon(Icons.refresh_rounded, color: Colors.orangeAccent),
                  label: Text(
                    _resetting ? 'Resetting...' : 'Reset QR Code',
                    style: const TextStyle(color: Colors.orangeAccent),
                  ),
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }
}
