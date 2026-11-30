import 'package:flutter/material.dart';
import 'package:qapp/Views/ChatModule/model/chat_vm.dart';

class MessageEditHistorySheet extends StatefulWidget {
  const MessageEditHistorySheet({
    super.key,
    required this.messageId,
    required this.currentText,
    required this.isMine,
    this.initialOriginalBody,
    this.initialEditCount = 0,
  });

  final String messageId;
  final String currentText;
  final bool isMine;
  final String? initialOriginalBody;
  final int initialEditCount;

  static Future<void> show(
    BuildContext context, {
    required String messageId,
    required String currentText,
    required bool isMine,
    String? initialOriginalBody,
    int initialEditCount = 0,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF1F242D),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => MessageEditHistorySheet(
        messageId: messageId,
        currentText: currentText,
        isMine: isMine,
        initialOriginalBody: initialOriginalBody,
        initialEditCount: initialEditCount,
      ),
    );
  }

  @override
  State<MessageEditHistorySheet> createState() =>
      _MessageEditHistorySheetState();
}

class _MessageEditHistorySheetState extends State<MessageEditHistorySheet> {
  final ChatViewModel _chatVm = ChatViewModel.instance;
  bool _loading = true;
  bool _reporting = false;
  String? _error;
  Map<String, dynamic>? _history;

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
      final data = await _chatVm.getMessageEditHistory(widget.messageId);
      if (!mounted) return;
      setState(() {
        _history = data;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'Could not load edit history';
        _loading = false;
      });
    }
  }

  Future<void> _reportEdit() async {
    setState(() => _reporting = true);
    final ok = await _chatVm.reportEditedMessage(
      widget.messageId,
      reason: 'Abusive or misleading message edit',
    );
    if (!mounted) return;
    setState(() => _reporting = false);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          ok
              ? 'Edited message reported for authorized moderation.'
              : 'Could not submit report. Please try again.',
        ),
      ),
    );
  }

  String _formatDateHeader(DateTime dt) {
    const weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    final local = dt.toLocal();
    return '${weekdays[local.weekday - 1]} ${local.day} ${months[local.month - 1]}';
  }

  String _formatTime(DateTime dt) {
    final local = dt.toLocal();
    final h = local.hour.toString().padLeft(2, '0');
    final m = local.minute.toString().padLeft(2, '0');
    return '$h:$m';
  }

  /// Inline character-level diff (red strikethrough for removed, green for added)
  List<TextSpan> _buildDiffSpans(String oldText, String newText) {
    int prefix = 0;
    final minLen = oldText.length < newText.length ? oldText.length : newText.length;
    while (prefix < minLen && oldText[prefix] == newText[prefix]) {
      prefix++;
    }
    int oldEnd = oldText.length;
    int newEnd = newText.length;
    while (oldEnd > prefix &&
        newEnd > prefix &&
        oldText[oldEnd - 1] == newText[newEnd - 1]) {
      oldEnd--;
      newEnd--;
    }

    final spans = <TextSpan>[];
    if (prefix > 0) {
      spans.add(TextSpan(
        text: newText.substring(0, prefix),
        style: const TextStyle(color: Color(0xFFD1D5DB)),
      ));
    }
    if (oldEnd > prefix) {
      spans.add(TextSpan(
        text: oldText.substring(prefix, oldEnd),
        style: const TextStyle(
          color: Color(0xFFEF4444),
          decoration: TextDecoration.lineThrough,
          fontWeight: FontWeight.w600,
        ),
      ));
    }
    if (newEnd > prefix) {
      spans.add(TextSpan(
        text: newText.substring(prefix, newEnd),
        style: const TextStyle(
          color: Color(0xFF22C55E),
          fontWeight: FontWeight.w600,
        ),
      ));
    }
    if (newEnd < newText.length) {
      spans.add(TextSpan(
        text: newText.substring(newEnd),
        style: const TextStyle(color: Color(0xFFD1D5DB)),
      ));
    }
    return spans;
  }

  @override
  Widget build(BuildContext context) {
    final versions = (_history?['versions'] as List? ?? [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
    final originalBody = (_history?['originalBody'] ??
            widget.initialOriginalBody ??
            widget.currentText)
        .toString();
    final currentBody = (_history?['currentBody'] ?? widget.currentText).toString();
    final editCount = (_history?['editCount'] as num?)?.toInt() ??
        (versions.isNotEmpty ? versions.length : widget.initialEditCount);
    final createdAt = DateTime.tryParse((_history?['createdAt'] ?? '').toString());
    final editedAt = DateTime.tryParse((_history?['editedAt'] ?? '').toString());

    // Build chronological entries (newest first) grouped by date header
    final grouped = <String, List<Map<String, dynamic>>>{};
    for (final v in versions) {
      final dt = DateTime.tryParse((v['editedAt'] ?? '').toString()) ?? DateTime.now();
      final key = _formatDateHeader(dt);
      grouped.putIfAbsent(key, () => []).add({
        'time': _formatTime(dt),
        'oldText': (v['previousBody'] ?? '').toString(),
        'newText': (v['newBody'] ?? '').toString(),
        'isOriginal': false,
      });
    }
    if (createdAt != null) {
      final key = _formatDateHeader(createdAt);
      grouped.putIfAbsent(key, () => []).add({
        'time': _formatTime(createdAt),
        'oldText': originalBody,
        'newText': originalBody,
        'isOriginal': true,
      });
    }

    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.78,
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 12, 18, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 38,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 14),
                  decoration: BoxDecoration(
                    color: Colors.white24,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
              ),
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Message Edits',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 19,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: const Color(0xFF0F766E).withOpacity(0.28),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      '$editCount ${editCount == 1 ? 'edit' : 'edits'}',
                      style: const TextStyle(
                        color: Color(0xFF5EEAD4),
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              if (_loading)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 32),
                  child: Center(
                    child: CircularProgressIndicator(color: Color(0xFF5EEAD4)),
                  ),
                )
              else if (_error != null)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 20),
                  child: Text(_error!, style: const TextStyle(color: Colors.redAccent)),
                )
              else
                Flexible(
                  child: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: const Color(0xFF151921),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: Colors.white10),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              _metaRow('Original', originalBody),
                              const SizedBox(height: 6),
                              _metaRow('Updated', currentBody),
                              if (editedAt != null) ...[
                                const SizedBox(height: 6),
                                _metaRow(
                                  'Last edited',
                                  '${_formatDateHeader(editedAt)} at ${_formatTime(editedAt)}',
                                ),
                              ],
                            ],
                          ),
                        ),
                        const SizedBox(height: 14),
                        ...grouped.entries.map((entry) {
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Padding(
                                padding: const EdgeInsets.symmetric(vertical: 6),
                                child: Text(
                                  entry.key,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 14,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                              ...entry.value.map((item) {
                                final isOrig = item['isOriginal'] == true;
                                return Container(
                                  width: double.infinity,
                                  margin: const EdgeInsets.only(bottom: 8),
                                  padding: const EdgeInsets.all(12),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFF151921),
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          Text(
                                            item['time'].toString(),
                                            style: const TextStyle(
                                              color: Colors.white,
                                              fontSize: 13,
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                          if (isOrig) ...[
                                            const SizedBox(width: 8),
                                            const Text(
                                              'Original',
                                              style: TextStyle(
                                                color: Colors.white54,
                                                fontSize: 11,
                                              ),
                                            ),
                                          ],
                                        ],
                                      ),
                                      const SizedBox(height: 4),
                                      if (isOrig)
                                        Text(
                                          item['newText'].toString(),
                                          style: const TextStyle(
                                            color: Color(0xFFD1D5DB),
                                            fontSize: 14,
                                          ),
                                        )
                                      else
                                        RichText(
                                          text: TextSpan(
                                            style: const TextStyle(fontSize: 14),
                                            children: _buildDiffSpans(
                                              item['oldText'].toString(),
                                              item['newText'].toString(),
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                );
                              }),
                            ],
                          );
                        }),
                        if (!widget.isMine) ...[
                          const SizedBox(height: 8),
                          SizedBox(
                            width: double.infinity,
                            child: OutlinedButton.icon(
                              onPressed: _reporting ? null : _reportEdit,
                              icon: const Icon(Icons.flag_outlined, size: 18, color: Colors.orangeAccent),
                              label: Text(
                                _reporting ? 'Reporting...' : 'Report abusive edit',
                                style: const TextStyle(color: Colors.orangeAccent),
                              ),
                              style: OutlinedButton.styleFrom(
                                side: const BorderSide(color: Colors.orangeAccent),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(10),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _metaRow(String label, String value) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 82,
          child: Text(
            '$label:',
            style: const TextStyle(
              color: Colors.white54,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        Expanded(
          child: Text(
            value,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 13,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
      ],
    );
  }
}
