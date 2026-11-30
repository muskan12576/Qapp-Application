import 'package:flutter/material.dart';

/// Returns true if [dob] (YYYY-MM-DD or ISO string) matches today's month & day.
bool isBirthdayToday(String? dob) {
  if (dob == null || dob.trim().isEmpty) return false;
  final parsed = DateTime.tryParse(dob.trim().length >= 10
      ? dob.trim().substring(0, 10)
      : dob.trim());
  if (parsed == null) return false;
  final now = DateTime.now();
  return parsed.month == now.month && parsed.day == now.day;
}

/// Animated "Happy Birthday" progress bar banner displayed on the user's birthday.
class HappyBirthdayProgressBanner extends StatefulWidget {
  const HappyBirthdayProgressBanner({
    super.key,
    required this.userName,
  });

  final String userName;

  @override
  State<HappyBirthdayProgressBanner> createState() =>
      _HappyBirthdayProgressBannerState();
}

class _HappyBirthdayProgressBannerState
    extends State<HappyBirthdayProgressBanner>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 4),
    )..repeat();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final displayName =
        widget.userName.trim().isEmpty ? 'Friend' : widget.userName.trim();
    return Container(
      margin: const EdgeInsets.fromLTRB(14, 8, 14, 6),
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFFEC4899), Color(0xFF8B5CF6), Color(0xFFF59E0B)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(14),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFFEC4899).withOpacity(0.28),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              const Icon(Icons.cake_rounded, color: Colors.white, size: 22),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Happy Birthday, $displayName! 🎉',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              const Icon(Icons.celebration_rounded,
                  color: Colors.amberAccent, size: 20),
            ],
          ),
          const SizedBox(height: 8),
          AnimatedBuilder(
            animation: _controller,
            builder: (context, _) {
              return ClipRRect(
                borderRadius: BorderRadius.circular(999),
                child: LinearProgressIndicator(
                  value: _controller.value,
                  minHeight: 7,
                  backgroundColor: Colors.white24,
                  valueColor: const AlwaysStoppedAnimation<Color>(
                    Colors.amberAccent,
                  ),
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}
