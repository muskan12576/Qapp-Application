import 'dart:async';
import 'package:flutter/material.dart';
import 'package:qapp/Services/account_moderation_service.dart';
import 'package:qapp/Services/call_manager_service.dart';
import 'package:qapp/Services/chat_socket_service.dart';
import 'package:qapp/Services/firebase_notification_service.dart';
import 'package:qapp/Services/network_monitor_service.dart';
import 'package:qapp/Views/CallModule/calls_screen.dart';
import 'package:qapp/data/demo_data.dart';
import 'package:qapp/Views/ChatModule/chats_screen.dart';
import 'package:qapp/Views/GroupModule/groups_screen.dart';
import 'package:qapp/Views/ProfileModule/settings_screen.dart';
import 'package:qapp/Views/StatusModule/status_screen.dart';
import 'package:qapp/theme/app_theme.dart';
import 'package:qapp/Utills/token_storage.dart';
import 'package:qapp/widgets/birthday_celebration.dart';
import 'package:qapp/widgets/q_bottom_bar.dart';

class HomeShell extends StatefulWidget {
  const HomeShell({super.key, this.initialCallData});

  final Map<String, dynamic>? initialCallData;

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> with WidgetsBindingObserver {
  int _index = 2;
  int _statusTick = 0;
  StreamSubscription? _activitySub;
  StreamSubscription? _backOnlineSub;
  bool _coveringLaunchCall = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _activitySub = ChatSocketService.instance.onActivityNotification.listen((data) {
      FirebaseNotificationService.instance.showNotificationFromData(data);
    });
    _backOnlineSub = NetworkMonitorService.instance.onBackOnline.listen((_) {
      if (!mounted) return;
      ChatSocketService.instance.ensureConnected();
      ChatBook.instance.loadLiveChats();
      AccountModerationService.instance.checkPendingWarnings();
    });
    if (widget.initialCallData != null) {
      _coveringLaunchCall = true;
      final callPayload = Map<String, dynamic>.from(widget.initialCallData!);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        CallManagerService.instance.handleIncomingCall(callPayload, instant: true);
        if (_coveringLaunchCall) {
          setState(() => _coveringLaunchCall = false);
        }
      });
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        AccountModerationService.instance.checkPendingWarnings();
      });
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _activitySub?.cancel();
    _backOnlineSub?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached ||
        state == AppLifecycleState.hidden) {
      ChatSocketService.instance.notifyBackground();
    } else if (state == AppLifecycleState.resumed) {
      NetworkMonitorService.instance.checkReachability();
      ChatSocketService.instance.notifyForeground();
      ChatBook.instance.loadLiveChats();
      AccountModerationService.instance.checkPendingWarnings();
    }
  }

  void _addStatus() {
    setState(() {
      _index = 0;
      _statusTick++;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_coveringLaunchCall) {
      return const Scaffold(
        backgroundColor: Color(0xFF041315),
        body: SizedBox.expand(),
      );
    }
    final isBday = isBirthdayToday(TokenStorage.instance.dob);
    return Scaffold(
      backgroundColor: AppColors.background,
      body: Column(
        children: [
          if (isBday)
            SafeArea(
              bottom: false,
              child: HappyBirthdayProgressBanner(
                userName: MyProfile.name.isNotEmpty
                    ? MyProfile.name
                    : TokenStorage.instance.name,
              ),
            ),
          Expanded(
            child: IndexedStack(
              index: _index,
              children: [
                StatusScreen(focusTick: _statusTick),
                const GroupsScreen(),
                ChatsScreen(onAddStatus: _addStatus),
                const SettingsScreen(tab: true),
                const CallsScreen(),
              ],
            ),
          ),
        ],
      ),
      bottomNavigationBar: QBottomBar(
        index: _index,
        youName: MyProfile.name,
        youPhoto: MyProfile.photo,
        youPhotoUrl: MyProfile.photoUrl,
        onChanged: (value) => setState(() => _index = value),
        onAdd: () => setState(() => _index = 4),
      ),
    );
  }
}
