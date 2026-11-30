import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qapp/Services/account_moderation_service.dart';
import 'package:qapp/Services/api_service.dart';
import 'package:qapp/Services/call_manager_service.dart';
import 'package:qapp/Services/firebase_notification_service.dart';
import 'package:qapp/Services/network_monitor_service.dart';
import 'package:qapp/Utills/token_storage.dart';
import 'package:qapp/Views/HomeModule/home_shell.dart';
import 'package:qapp/data/demo_data.dart';
import 'package:qapp/l10n/app_lang.dart';
import 'package:qapp/Views/HomeModule/splash_view.dart';
import 'package:qapp/theme/app_theme.dart';

class GlobalVariable {
  static final GlobalKey<NavigatorState> navState = GlobalKey<NavigatorState>();
}

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  FlutterError.onError = (details) {
    FlutterError.presentError(details);
    ApiBaseService().reportError(
      message: details.exceptionAsString(),
      stack: details.stack?.toString(),
      service: 'Flutter Framework',
      level: 'error',
    );
  };

  try {
    await Firebase.initializeApp();
    debugPrint('🔥 [FIREBASE] Firebase.initializeApp() success');
  } catch (e) {
    debugPrint('⚠️ [FIREBASE] Init error: $e');
  }

  _paintBars();
  await AppLang.instance.init();

  Map<String, dynamic>? directCallData;
  try {
    final launchCall = await FirebaseNotificationService.extractLaunchCallPayload();
    if (launchCall != null) {
      await TokenStorage.instance.load();
      if (TokenStorage.instance.isLoggedIn) {
        MyProfile.name = TokenStorage.instance.name;
        MyProfile.bio = TokenStorage.instance.about;
        MyProfile.photoUrl = TokenStorage.instance.photoUrl;
        directCallData = launchCall;
      }
    }
  } catch (e) {
    debugPrint('⚠️ [BOOT CALL] Direct launch check error: $e');
  }

  runApp(Qapp(initialCallData: directCallData));
  SystemChrome.setPreferredOrientations(const [DeviceOrientation.portraitUp]);

  // Initialize global incoming call listener (voice & video calls)
  CallManagerService.instance.initialize();
  AccountModerationService.instance.initialize();
  NetworkMonitorService.instance.initialize();

  // Initialize FCM notifications & device token sync asynchronously in background
  FirebaseNotificationService.instance.initialize().catchError((e) {
    debugPrint('Firebase init error: $e');
  });
}

void _paintBars() {
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.light,
      statusBarBrightness: Brightness.dark,
      systemNavigationBarColor: Color(0xFF0C1F26),
      systemNavigationBarIconBrightness: Brightness.light,
    ),
  );
}

class Qapp extends StatelessWidget {
  const Qapp({super.key, this.initialCallData});

  final Map<String, dynamic>? initialCallData;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: AppLook.instance,
      builder: (context, _) {
        _paintBars();
        return MaterialApp(
          title: 'Qapp',
          navigatorKey: GlobalVariable.navState,
          debugShowCheckedModeBanner: false,
          theme: buildQappTheme(),
          builder: (context, child) {
            return LangScope(
              child: _AppDirection(
                child: _Stage(child: child ?? const SizedBox.shrink()),
              ),
            );
          },
          home: initialCallData != null
              ? HomeShell(initialCallData: initialCallData)
              : const SplashScreen(),
        );
      },
    );
  }
}

class _AppDirection extends StatelessWidget {
  const _AppDirection({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final rtl = AppLang.instance.rtl;
    LangScope.codeOf(context);
    return Directionality(
      textDirection: rtl ? TextDirection.rtl : TextDirection.ltr,
      child: child,
    );
  }
}

class _Stage extends StatelessWidget {
  const _Stage({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth > 480 ? 480.0 : constraints.maxWidth;
        final media = MediaQuery.of(context);
        return ColoredBox(
          color: AppColors.stage,
          child: Center(
            child: MediaQuery(
              data: media.copyWith(size: Size(width, constraints.maxHeight)),
              child: SizedBox(
                width: width,
                height: constraints.maxHeight,
                child: ListenableBuilder(
                  listenable: Listenable.merge([
                    CallManagerService.instance,
                    NetworkMonitorService.instance,
                  ]),
                  builder: (context, _) {
                    final mgr = CallManagerService.instance;
                    final net = NetworkMonitorService.instance;
                    final showCallBar = mgr.hasActiveCall && mgr.isMinimized;
                    final showOfflineBar = net.isOffline;
                    if (!showCallBar && !showOfflineBar) {
                      return child;
                    }
                    return Column(
                      children: [
                        if (showCallBar) _OngoingCallTopBar(manager: mgr),
                        if (showOfflineBar) _OfflineStatusBanner(monitor: net, hasTopBarAbove: showCallBar),
                        Expanded(
                          child: MediaQuery.removePadding(
                            context: context,
                            removeTop: true,
                            child: child,
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _OfflineStatusBanner extends StatelessWidget {
  const _OfflineStatusBanner({
    required this.monitor,
    required this.hasTopBarAbove,
  });

  final NetworkMonitorService monitor;
  final bool hasTopBarAbove;

  @override
  Widget build(BuildContext context) {
    final msg = !monitor.hasDeviceNetwork
        ? 'No internet connection'
        : 'Server unreachable • Connecting...';
    return Material(
      color: const Color(0xFFB45309),
      elevation: 2,
      child: SafeArea(
        top: !hasTopBarAbove,
        bottom: false,
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
          child: Row(
            children: [
              const Icon(Icons.wifi_off_rounded, color: Colors.white, size: 15),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  msg,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              InkWell(
                onTap: monitor.isChecking
                    ? null
                    : () => monitor.checkReachability(force: true),
                borderRadius: BorderRadius.circular(12),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  child: Text(
                    monitor.isChecking ? 'Checking...' : 'Retry',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 11.5,
                      fontWeight: FontWeight.w800,
                      decoration: TextDecoration.underline,
                      decorationColor: Colors.white,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _OngoingCallTopBar extends StatelessWidget {
  const _OngoingCallTopBar({required this.manager});

  final CallManagerService manager;

  @override
  Widget build(BuildContext context) {
    final statusText = manager.isConnected ? manager.formattedDuration : 'Calling...';
    return Material(
      color: const Color(0xFF075E54),
      elevation: 4,
      child: SafeArea(
        bottom: false,
        child: InkWell(
          onTap: manager.restoreCallScreen,
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            child: Row(
              children: [
                Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.16),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    manager.activeIsVideo ? Icons.videocam_rounded : Icons.call_rounded,
                    color: Colors.white,
                    size: 18,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        manager.activeTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Text(
                        '$statusText • Tap to return to call',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.85),
                          fontSize: 11.5,
                        ),
                      ),
                    ],
                  ),
                ),
                Material(
                  color: Colors.white.withValues(alpha: 0.14),
                  shape: const CircleBorder(),
                  child: InkWell(
                    customBorder: const CircleBorder(),
                    onTap: manager.toggleBannerMute,
                    child: Padding(
                      padding: const EdgeInsets.all(7),
                      child: Icon(
                        manager.isMuted ? Icons.mic_off_rounded : Icons.mic_rounded,
                        color: manager.isMuted ? const Color(0xFFFCA5A5) : Colors.white,
                        size: 18,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Material(
                  color: const Color(0xFFEF4444),
                  shape: const CircleBorder(),
                  child: InkWell(
                    customBorder: const CircleBorder(),
                    onTap: manager.endActiveCallFromBanner,
                    child: const Padding(
                      padding: EdgeInsets.all(7),
                      child: Icon(
                        Icons.call_end_rounded,
                        color: Colors.white,
                        size: 17,
                      ),
                    ),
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
