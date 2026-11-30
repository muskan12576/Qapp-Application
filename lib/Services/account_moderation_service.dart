import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:qapp/Services/api_service.dart';
import 'package:qapp/Services/call_manager_service.dart';
import 'package:qapp/Services/chat_socket_service.dart';
import 'package:qapp/Utills/app_constants.dart';
import 'package:qapp/Utills/token_storage.dart';
import 'package:qapp/Views/AuthModule/welcome_screen.dart';
import 'package:qapp/data/demo_data.dart';
import 'package:qapp/l10n/app_messages.dart';
import 'package:qapp/main.dart';
import 'package:qapp/theme/q_route.dart';

/// Listens globally for admin moderation events (account suspension & warnings)
/// from HTTP / Socket.IO / FCM, displays non-dismissible Admin Warning alerts
/// until the user taps OK, and maintains live warning history for Settings.
class AccountModerationService {
  AccountModerationService._();

  static final AccountModerationService instance = AccountModerationService._();

  bool _initialized = false;
  bool _handlingSuspension = false;
  bool _showingWarningModal = false;
  bool _fetchingWarnings = false;
  StreamSubscription? _suspendedSub;
  StreamSubscription? _warningSub;

  final ValueNotifier<int> totalWarningCount = ValueNotifier<int>(0);
  final ValueNotifier<int> unackWarningCount = ValueNotifier<int>(0);
  List<Map<String, dynamic>> warningHistory = [];

  void initialize() {
    if (_initialized) return;
    _initialized = true;

    ApiBaseService.onAccountSuspended = (reason) {
      handleAccountSuspended(reason);
    };

    _suspendedSub = ChatSocketService.instance.onAccountSuspended.listen((data) {
      final reason = data['reason']?.toString().trim();
      handleAccountSuspended(
        (reason != null && reason.isNotEmpty)
            ? reason
            : AppMessages.t('Your account has been suspended or blocked.'),
      );
    });

    _warningSub = ChatSocketService.instance.onSystemWarning.listen((data) {
      handleLiveWarning(data);
    });
  }

  Future<void> handleLiveWarning(Map<String, dynamic> data) async {
    await checkPendingWarnings(fallbackLiveData: data);
  }

  Future<List<Map<String, dynamic>>> fetchWarningHistoryOnly() async {
    if (!TokenStorage.instance.isLoggedIn) return warningHistory;
    try {
      final res = await ApiBaseService().getRequest(
        AppConstants.userWarningsApi,
      );
      if (res != null && res.statusCode >= 200 && res.statusCode < 300) {
        final decoded = jsonDecode(res.body);
        if (decoded is Map && decoded['success'] == true && decoded['data'] is Map) {
          final data = Map<String, dynamic>.from(decoded['data'] as Map);
          _applyPayload(data);
        }
      }
    } catch (_) {}
    return warningHistory;
  }

  void _applyPayload(Map<String, dynamic> data) {
    final total = (data['totalWarnings'] as num?)?.toInt() ?? 0;
    final unack = (data['unacknowledgedCount'] as num?)?.toInt() ?? 0;
    final rawHist = data['history'];
    if (rawHist is List) {
      warningHistory = rawHist
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
    }
    totalWarningCount.value = total > warningHistory.length ? total : warningHistory.length;
    unackWarningCount.value = unack;
  }

  Future<void> checkPendingWarnings({
    Map<String, dynamic>? fallbackLiveData,
  }) async {
    if (!TokenStorage.instance.isLoggedIn) return;
    if (_fetchingWarnings) return;
    if (CallManagerService.instance.isDialogShowing ||
        CallManagerService.instance.hasActiveCall) {
      return;
    }

    _fetchingWarnings = true;
    try {
      final res = await ApiBaseService().getRequest(
        AppConstants.userWarningsApi,
      );
      if (res != null && res.statusCode >= 200 && res.statusCode < 300) {
        final decoded = jsonDecode(res.body);
        if (decoded is Map && decoded['success'] == true && decoded['data'] is Map) {
          final data = Map<String, dynamic>.from(decoded['data'] as Map);
          _applyPayload(data);
          final unackRaw = data['unacknowledged'];
          if (unackRaw is List && unackRaw.isNotEmpty) {
            final first = Map<String, dynamic>.from(unackRaw.first as Map);
            _openBlockingWarningModal(first);
            return;
          }
        }
      }
      if (fallbackLiveData != null) {
        final msg = (fallbackLiveData['reason'] ??
                fallbackLiveData['body'] ??
                fallbackLiveData['message'] ??
                '')
            .toString()
            .trim();
        if (msg.isNotEmpty) {
          _openBlockingWarningModal({
            'id': fallbackLiveData['id']?.toString() ?? '',
            'reason': msg,
            'actionType': fallbackLiveData['actionType']?.toString() ?? 'warning',
            'warningNumber': (fallbackLiveData['warningCount'] as num?)?.toInt() ??
                (totalWarningCount.value + 1),
          });
        }
      }
    } catch (_) {
    } finally {
      _fetchingWarnings = false;
    }
  }

  Future<bool> acknowledgeWarning(String warningId) async {
    if (warningId.trim().isEmpty) return true;
    try {
      final res = await ApiBaseService().postRequest(
        AppConstants.userWarningAckApi(warningId),
        {},
      );
      if (res != null && res.statusCode >= 200 && res.statusCode < 300) {
        final decoded = jsonDecode(res.body);
        if (decoded is Map && decoded['success'] == true) {
          final nowIso = DateTime.now().toIso8601String();
          for (final item in warningHistory) {
            if (item['id']?.toString() == warningId) {
              item['acknowledgedAt'] = nowIso;
            }
          }
          final remaining = warningHistory
              .where((e) =>
                  (e['actionType'] == 'warning' ||
                      e['actionType'] == 'temp_suspension') &&
                  e['acknowledgedAt'] == null)
              .length;
          unackWarningCount.value = remaining;
          return true;
        }
      }
    } catch (_) {}
    return false;
  }

  void _openBlockingWarningModal(Map<String, dynamic> warning) {
    if (_showingWarningModal) return;
    if (CallManagerService.instance.isDialogShowing ||
        CallManagerService.instance.hasActiveCall) {
      return;
    }
    final ctx = GlobalVariable.navState.currentContext;
    if (ctx == null || !ctx.mounted) return;

    _showingWarningModal = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final liveCtx = GlobalVariable.navState.currentContext;
      if (liveCtx == null || !liveCtx.mounted) {
        _showingWarningModal = false;
        return;
      }
      try {
        await showDialog<void>(
          context: liveCtx,
          barrierDismissible: false,
          barrierColor: Colors.black.withValues(alpha: 0.78),
          builder: (dCtx) => _BlockingAdminWarningDialog(
            warning: warning,
            totalWarnings: totalWarningCount.value,
            onAcknowledge: (id) => acknowledgeWarning(id),
          ),
        );
      } finally {
        _showingWarningModal = false;
      }
    });
  }

  Future<void> handleAccountSuspended(String reason) async {
    if (_handlingSuspension) return;
    if (!TokenStorage.instance.isLoggedIn) return;
    _handlingSuspension = true;

    try {
      ChatSocketService.instance.disconnect();
      ChatBook.instance.resetOnLogout();
      MyProfile.name = '';
      MyProfile.bio = '';
      MyProfile.photo = null;
      MyProfile.photoUrl = null;
      await TokenStorage.instance.clear();

      WidgetsBinding.instance.addPostFrameCallback((_) {
        final nav = GlobalVariable.navState.currentState;
        nav?.pushAndRemoveUntil(qRoute(const WelcomeScreen()), (route) => false);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          AppDialog.show(
            type: DialogType.error,
            title: AppMessages.t('Account Blocked'),
            message: reason,
            confirmText: AppMessages.t('OK'),
          );
        });
      });
    } finally {
      Future.delayed(const Duration(seconds: 2), () {
        _handlingSuspension = false;
      });
    }
  }

  void dispose() {
    _suspendedSub?.cancel();
    _warningSub?.cancel();
    _initialized = false;
  }
}

class _BlockingAdminWarningDialog extends StatefulWidget {
  final Map<String, dynamic> warning;
  final int totalWarnings;
  final Future<bool> Function(String id) onAcknowledge;

  const _BlockingAdminWarningDialog({
    required this.warning,
    required this.totalWarnings,
    required this.onAcknowledge,
  });

  @override
  State<_BlockingAdminWarningDialog> createState() =>
      _BlockingAdminWarningDialogState();
}

class _BlockingAdminWarningDialogState
    extends State<_BlockingAdminWarningDialog> {
  bool _submitting = false;

  bool get _isSevere {
    final actionType = widget.warning['actionType']?.toString() ?? '';
    final count = (widget.warning['warningNumber'] as num?)?.toInt() ??
        widget.totalWarnings;
    return actionType == 'temp_suspension' || count >= 3 || widget.totalWarnings >= 3;
  }

  Future<void> _pressOk() async {
    if (_submitting) return;
    setState(() => _submitting = true);
    final id = widget.warning['id']?.toString() ?? '';
    await widget.onAcknowledge(id);
    if (!mounted) return;
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final severe = _isSevere;
    final accent = severe ? const Color(0xFFEF4444) : const Color(0xFFF59E0B);
    final btnColor = severe ? const Color(0xFFFF5722) : const Color(0xFFFFA726);
    final reason = widget.warning['reason']?.toString().trim().isNotEmpty == true
        ? widget.warning['reason'].toString().trim()
        : 'You have violated Qapp community guidelines. Your account may be restricted if this behavior continues.';
    final warnNum = (widget.warning['warningNumber'] as num?)?.toInt() ??
        widget.totalWarnings;

    return PopScope(
      canPop: false,
      child: Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: const EdgeInsets.symmetric(horizontal: 24),
        child: Container(
          padding: const EdgeInsets.fromLTRB(22, 22, 22, 20),
          decoration: BoxDecoration(
            color: severe ? const Color(0xFF1A1114) : const Color(0xFF1C2129),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: accent, width: 1.6),
            boxShadow: [
              BoxShadow(
                color: accent.withValues(alpha: 0.30),
                blurRadius: 28,
                spreadRadius: 2,
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.warning_rounded, color: accent, size: 26),
                  const SizedBox(width: 8),
                  Text(
                    'ADMIN WARNING',
                    style: TextStyle(
                      color: accent,
                      fontSize: 19,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 1.0,
                    ),
                  ),
                ],
              ),
              if (severe) ...[
                const SizedBox(height: 10),
                Text(
                  'RESTRICTED NOTICE${warnNum > 0 ? ' • WARNING #$warnNum' : ''}',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.6,
                  ),
                ),
              ] else if (warnNum > 0) ...[
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                  decoration: BoxDecoration(
                    color: accent.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    'Warning #$warnNum',
                    style: TextStyle(
                      color: accent,
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 14),
              Text(
                'ADMIN WARNING: $reason\nYour account may be restricted if this behavior continues. Please acknowledge to proceed.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.90),
                  fontSize: 14,
                  height: 1.45,
                ),
              ),
              const SizedBox(height: 20),
              SizedBox(
                width: double.infinity,
                height: 46,
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: btnColor,
                    foregroundColor: severe ? Colors.white : const Color(0xFF111827),
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  onPressed: _submitting ? null : _pressOk,
                  child: _submitting
                      ? SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(
                            strokeWidth: 2.4,
                            color: severe ? Colors.white : const Color(0xFF111827),
                          ),
                        )
                      : Text(
                          severe ? 'I UNDERSTAND & AGREE' : 'OK',
                          style: const TextStyle(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w900,
                            letterSpacing: 0.5,
                          ),
                        ),
                ),
              ),
              const SizedBox(height: 12),
              Text(
                severe
                    ? 'You cannot close this alert or use the app without pressing I UNDERSTAND & AGREE.'
                    : 'You must acknowledge this warning to continue using the application. Press OK to dismiss this alert.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.62),
                  fontSize: 11.5,
                  height: 1.35,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
