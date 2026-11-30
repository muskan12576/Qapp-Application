import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qapp/Services/call_feedback_service.dart';
import 'package:qapp/theme/app_theme.dart';
import 'package:qapp/widgets/q_avatar.dart';
import 'package:qapp/widgets/qapp_logo.dart';

class _IssueOption {
  const _IssueOption(this.key, this.label, this.icon);
  final String key;
  final String label;
  final IconData icon;
}

const _voiceLowIssues = <_IssueOption>[
  _IssueOption('poor_audio', 'Poor audio quality', Icons.volume_down_rounded),
  _IssueOption('voice_breaking', 'Voice breaking', Icons.graphic_eq_rounded),
  _IssueOption('no_sound', 'No sound', Icons.volume_off_rounded),
  _IssueOption('echo_noise', 'Echo or background noise', Icons.surround_sound_rounded),
  _IssueOption('network_problem', 'Network problem', Icons.signal_cellular_alt_1_bar_rounded),
  _IssueOption('call_disconnected', 'Call disconnected unexpectedly', Icons.call_end_rounded),
  _IssueOption('other', 'Other', Icons.more_horiz_rounded),
];

const _videoLowIssues = <_IssueOption>[
  _IssueOption('poor_video', 'Poor video quality', Icons.videocam_off_rounded),
  _IssueOption('video_freezing', 'Video freezing', Icons.pause_presentation_rounded),
  _IssueOption('camera_not_working', 'Camera not working', Icons.no_photography_rounded),
  _IssueOption('audio_problem', 'Audio problem', Icons.volume_off_rounded),
  _IssueOption('av_sync_issue', 'Audio-video synchronization issue', Icons.sync_problem_rounded),
  _IssueOption('network_problem', 'Network problem', Icons.signal_cellular_alt_1_bar_rounded),
  _IssueOption('call_disconnected', 'Call disconnected unexpectedly', Icons.call_end_rounded),
  _IssueOption('other', 'Other', Icons.more_horiz_rounded),
];

const _neutralIssues = <_IssueOption>[
  _IssueOption('audio_quality', 'Audio quality', Icons.hearing_rounded),
  _IssueOption('video_quality', 'Video quality', Icons.videocam_rounded),
  _IssueOption('connection_stability', 'Connection stability', Icons.network_check_rounded),
  _IssueOption('call_experience', 'Call experience', Icons.call_rounded),
  _IssueOption('other', 'Other', Icons.more_horiz_rounded),
];

const _positiveIssues = <_IssueOption>[
  _IssueOption('good_audio', 'Good audio quality', Icons.volume_up_rounded),
  _IssueOption('clear_video', 'Clear video', Icons.hd_rounded),
  _IssueOption('smooth_connection', 'Smooth connection', Icons.wifi_rounded),
  _IssueOption('easy_calling', 'Easy calling experience', Icons.thumb_up_alt_rounded),
  _IssueOption('excellent_overall', 'Excellent overall experience', Icons.auto_awesome_rounded),
  _IssueOption('other', 'Other', Icons.more_horiz_rounded),
];

class CallFeedbackSheet extends StatefulWidget {
  const CallFeedbackSheet({
    super.key,
    required this.callId,
    required this.callType,
    required this.contactName,
    this.contactPhoto,
    required this.durationSec,
    required this.config,
    this.endedReason,
    this.technicalMetadata,
  });

  final String callId;
  final String callType;
  final String contactName;
  final String? contactPhoto;
  final int durationSec;
  final CallFeedbackConfig config;
  final String? endedReason;
  final Map<String, dynamic>? technicalMetadata;

  @override
  State<CallFeedbackSheet> createState() => _CallFeedbackSheetState();
}

class _CallFeedbackSheetState extends State<CallFeedbackSheet> {
  int _step = 0; // 0: rating, 1: questions, 2: success
  int _rating = 0;
  final Set<String> _selectedIssues = {};
  final TextEditingController _commentCtrl = TextEditingController();
  bool _submitting = false;
  String? _errorMsg;

  @override
  void dispose() {
    _commentCtrl.dispose();
    super.dispose();
  }

  String _fmtDuration(int sec) {
    final m = (sec ~/ 60).toString().padLeft(2, '0');
    final s = (sec % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  String _ratingMoodLabel(int stars) {
    switch (stars) {
      case 1:
        return 'Very Poor';
      case 2:
        return 'Needs Work';
      case 3:
        return 'Okay';
      case 4:
        return 'Very Good';
      case 5:
        return 'Crystal Clear!';
      default:
        return 'Tap a star to rate';
    }
  }

  List<_IssueOption> _optionsForRating() {
    if (_rating <= 2) {
      return widget.callType == 'video' ? _videoLowIssues : _voiceLowIssues;
    }
    if (_rating == 3) {
      return _neutralIssues;
    }
    return _positiveIssues;
  }

  String _questionHeading() {
    if (_rating <= 2) return 'What went wrong?';
    if (_rating == 3) return 'What can we improve?';
    return 'Great to hear!';
  }

  String _questionSubtitle() {
    if (_rating <= 2) return 'Select all issues you faced during this call';
    if (_rating == 3) return 'Help us make your next call even better';
    return 'What did you like about this call?';
  }

  Future<void> _skip() async {
    HapticFeedback.selectionClick();
    CallFeedbackService.instance.skipFeedback(widget.callId);
    if (mounted) Navigator.of(context).pop();
  }

  void _goNext() {
    if (widget.config.mandatoryRating && _rating == 0) {
      setState(() => _errorMsg = 'Please select a star rating first');
      return;
    }
    HapticFeedback.selectionClick();
    setState(() {
      _errorMsg = null;
      _selectedIssues.clear();
      _step = 1;
    });
  }

  Future<void> _submit() async {
    if (_submitting) return;
    if (widget.config.mandatoryRating && (_rating < 1 || _rating > 5)) {
      setState(() => _errorMsg = 'Please select a rating');
      return;
    }
    if (widget.config.mandatoryIssuesLowRating &&
        _rating <= 2 &&
        _selectedIssues.isEmpty) {
      setState(() => _errorMsg = 'Please select at least one issue above');
      return;
    }

    HapticFeedback.mediumImpact();
    setState(() {
      _submitting = true;
      _errorMsg = null;
    });

    final err = await CallFeedbackService.instance.submitFeedback(
      callId: widget.callId,
      callType: widget.callType,
      rating: _rating,
      issueCategories: _selectedIssues.toList(),
      comment: widget.config.commentsEnabled ? _commentCtrl.text : null,
      technicalMetadata: widget.technicalMetadata,
      endedReason: widget.endedReason,
    );

    if (!mounted) return;
    if (err != null) {
      setState(() {
        _submitting = false;
        _errorMsg = err;
      });
      return;
    }

    setState(() {
      _submitting = false;
      _step = 2;
    });
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    final isVideo = widget.callType == 'video';

    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.only(bottom: bottomInset),
        child: Container(
          decoration: BoxDecoration(
            color: AppColors.card,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
            border: Border(
              top: BorderSide(color: AppColors.accent.withValues(alpha: 0.35), width: 1.5),
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.38),
                blurRadius: 24,
                offset: const Offset(0, -6),
              ),
            ],
          ),
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 22),
          child: SingleChildScrollView(
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 240),
              child: _step == 2
                  ? _buildSuccessStep()
                  : _step == 1
                      ? _buildQuestionsStep(isVideo)
                      : _buildRatingStep(isVideo),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(bool isVideo) {
    return Column(
      children: [
        Container(
          width: 40,
          height: 4,
          margin: const EdgeInsets.only(bottom: 14),
          decoration: BoxDecoration(
            color: AppColors.line,
            borderRadius: BorderRadius.circular(4),
          ),
        ),
        Row(
          children: [
            const QappLogo(width: 24),
            const SizedBox(width: 8),
            Text(
              'QAPP',
              style: TextStyle(
                color: AppColors.ink,
                fontWeight: FontWeight.w900,
                fontSize: 14,
                letterSpacing: 0.8,
              ),
            ),
            const Spacer(),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: AppColors.accent.withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: AppColors.accent.withValues(alpha: 0.4)),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.call_end_rounded, size: 14, color: AppColors.accent),
                  const SizedBox(width: 5),
                  Text(
                    isVideo ? 'Video Call Ended' : 'Voice Call Ended',
                    style: const TextStyle(
                      color: AppColors.accent,
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: AppColors.background,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: AppColors.line),
          ),
          child: Row(
            children: [
              QAvatar(
                name: widget.contactName,
                photo: widget.contactPhoto,
                size: 48,
                colorIndex: 1,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.contactName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: AppColors.ink,
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Row(
                      children: [
                        Icon(
                          isVideo ? Icons.videocam_rounded : Icons.call_rounded,
                          size: 14,
                          color: AppColors.accent,
                        ),
                        const SizedBox(width: 5),
                        Text(
                          '${_fmtDuration(widget.durationSec)} • ${isVideo ? "Video Call" : "Voice Call"}',
                          style: TextStyle(
                            color: AppColors.muted,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildRatingStep(bool isVideo) {
    return Column(
      key: const ValueKey('cf_step_0'),
      mainAxisSize: MainAxisSize.min,
      children: [
        _buildHeader(isVideo),
        const SizedBox(height: 20),
        Text(
          'How was your call?',
          textAlign: TextAlign.center,
          style: TextStyle(
            color: AppColors.ink,
            fontSize: 20,
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          _ratingMoodLabel(_rating),
          style: TextStyle(
            color: _rating > 0 ? AppColors.accent : AppColors.muted,
            fontSize: 13.5,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 16),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: List.generate(5, (i) {
            final star = i + 1;
            final active = star <= _rating;
            return GestureDetector(
              onTap: () {
                HapticFeedback.selectionClick();
                setState(() {
                  _rating = star;
                  _errorMsg = null;
                });
              },
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                margin: const EdgeInsets.symmetric(horizontal: 5),
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: active
                      ? AppColors.accent.withValues(alpha: 0.14)
                      : AppColors.background,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: active ? AppColors.accent : AppColors.line,
                    width: active ? 1.5 : 1,
                  ),
                ),
                child: Icon(
                  active ? Icons.star_rounded : Icons.star_outline_rounded,
                  size: 34,
                  color: active ? const Color(0xFFF59E0B) : AppColors.faint,
                ),
              ),
            );
          }),
        ),
        if (_errorMsg != null) ...[
          const SizedBox(height: 10),
          Text(_errorMsg!, style: const TextStyle(color: Colors.redAccent, fontSize: 12.5)),
        ],
        const SizedBox(height: 20),
        Row(
          children: [
            Expanded(
              child: OutlinedButton(
                onPressed: _skip,
                style: OutlinedButton.styleFrom(
                  side: BorderSide(color: AppColors.line),
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                ),
                child: Text(
                  'Skip',
                  style: TextStyle(color: AppColors.inkSoft, fontWeight: FontWeight.w700),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              flex: 2,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: AppColors.buttonGradient,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: ElevatedButton(
                  onPressed: _goNext,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.transparent,
                    shadowColor: Colors.transparent,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                  ),
                  child: const Text(
                    'Next',
                    style: TextStyle(
                      color: AppColors.onAccent,
                      fontWeight: FontWeight.w800,
                      fontSize: 15,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildQuestionsStep(bool isVideo) {
    final options = _optionsForRating();
    return Column(
      key: const ValueKey('cf_step_1'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            IconButton(
              onPressed: _submitting ? null : () => setState(() => _step = 0),
              icon: Icon(Icons.arrow_back_ios_new_rounded, size: 18, color: AppColors.ink),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _questionHeading(),
                    style: TextStyle(color: AppColors.ink, fontSize: 18, fontWeight: FontWeight.w800),
                  ),
                  Text(
                    _questionSubtitle(),
                    style: TextStyle(color: AppColors.muted, fontSize: 12),
                  ),
                ],
              ),
            ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: List.generate(
                5,
                (i) => Icon(
                  i < _rating ? Icons.star_rounded : Icons.star_outline_rounded,
                  size: 16,
                  color: i < _rating ? const Color(0xFFF59E0B) : AppColors.faint,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: options.map((opt) {
            final selected = _selectedIssues.contains(opt.key);
            return InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: _submitting
                  ? null
                  : () {
                      HapticFeedback.selectionClick();
                      setState(() {
                        if (selected) {
                          _selectedIssues.remove(opt.key);
                        } else {
                          _selectedIssues.add(opt.key);
                        }
                        _errorMsg = null;
                      });
                    },
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 140),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                decoration: BoxDecoration(
                  color: selected
                      ? AppColors.accent.withValues(alpha: 0.18)
                      : AppColors.background,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: selected ? AppColors.accent : AppColors.line,
                    width: selected ? 1.5 : 1,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      opt.icon,
                      size: 16,
                      color: selected ? AppColors.accent : AppColors.inkSoft,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      opt.label,
                      style: TextStyle(
                        color: selected ? AppColors.accent : AppColors.ink,
                        fontSize: 12.5,
                        fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            );
          }).toList(),
        ),
        if (widget.config.commentsEnabled) ...[
          const SizedBox(height: 14),
          TextField(
            controller: _commentCtrl,
            maxLines: 3,
            minLines: 2,
            maxLength: 500,
            style: TextStyle(color: AppColors.ink, fontSize: 13.5),
            decoration: InputDecoration(
              hintText: 'Add an optional comment...',
              hintStyle: TextStyle(color: AppColors.faint, fontSize: 13),
              counterText: '',
              filled: true,
              fillColor: AppColors.background,
              contentPadding: const EdgeInsets.all(12),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: BorderSide(color: AppColors.line),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: BorderSide(color: AppColors.line),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: const BorderSide(color: AppColors.accent, width: 1.4),
              ),
            ),
          ),
        ],
        if (_errorMsg != null) ...[
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: Colors.redAccent.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              children: [
                const Icon(Icons.error_outline_rounded, size: 16, color: Colors.redAccent),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _errorMsg!,
                    style: const TextStyle(color: Colors.redAccent, fontSize: 12),
                  ),
                ),
                TextButton(
                  onPressed: _submitting ? null : _submit,
                  child: const Text('Retry', style: TextStyle(color: AppColors.accent)),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 16),
        Row(
          children: [
            TextButton(
              onPressed: _submitting ? null : _skip,
              child: Text('Skip', style: TextStyle(color: AppColors.muted, fontWeight: FontWeight.w700)),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: AppColors.buttonGradient,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: ElevatedButton(
                  onPressed: _submitting ? null : _submit,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.transparent,
                    shadowColor: Colors.transparent,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                  ),
                  child: _submitting
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2.2, color: AppColors.onAccent),
                        )
                      : const Text(
                          'Submit Feedback',
                          style: TextStyle(
                            color: AppColors.onAccent,
                            fontWeight: FontWeight.w800,
                            fontSize: 15,
                          ),
                        ),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildSuccessStep() {
    return Column(
      key: const ValueKey('cf_step_2'),
      mainAxisSize: MainAxisSize.min,
      children: [
        const SizedBox(height: 8),
        TweenAnimationBuilder<double>(
          tween: Tween(begin: 0.6, end: 1.0),
          duration: const Duration(milliseconds: 350),
          curve: Curves.elasticOut,
          builder: (context, scale, child) => Transform.scale(scale: scale, child: child),
          child: Container(
            width: 72,
            height: 72,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: AppColors.accent.withValues(alpha: 0.18),
              border: Border.all(color: AppColors.accent, width: 2),
            ),
            child: const Icon(Icons.check_rounded, size: 40, color: AppColors.accent),
          ),
        ),
        const SizedBox(height: 16),
        Text(
          'Thank you for your feedback!',
          textAlign: TextAlign.center,
          style: TextStyle(color: AppColors.ink, fontSize: 19, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 6),
        Text(
          'Your diagnostics help Qapp deliver clearer voice & video calls.',
          textAlign: TextAlign.center,
          style: TextStyle(color: AppColors.muted, fontSize: 13),
        ),
        const SizedBox(height: 14),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
          decoration: BoxDecoration(
            color: AppColors.background,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: AppColors.line),
          ),
          child: Text(
            'Rated $_rating/5 (${_ratingMoodLabel(_rating)})',
            style: TextStyle(color: AppColors.inkSoft, fontSize: 12.5, fontWeight: FontWeight.w700),
          ),
        ),
        const SizedBox(height: 20),
        SizedBox(
          width: double.infinity,
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: AppColors.buttonGradient,
              borderRadius: BorderRadius.circular(14),
            ),
            child: ElevatedButton(
              onPressed: () => Navigator.of(context).pop(),
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.transparent,
                shadowColor: Colors.transparent,
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
              ),
              child: const Text(
                'Done',
                style: TextStyle(
                  color: AppColors.onAccent,
                  fontWeight: FontWeight.w800,
                  fontSize: 15,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
