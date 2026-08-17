import 'dart:async';

import 'package:flutter/material.dart';

import 'config/auth_routing.dart';
import 'config/routes.dart';
import 'config/theme.dart';
import 'presentation/pages/admin/user_management_page.dart';
import 'presentation/pages/change_password_page.dart';
import 'presentation/pages/comments_page.dart';
import 'presentation/pages/feed_page.dart';
import 'presentation/pages/home_page.dart';
import 'presentation/pages/hq_comments_page.dart';
import 'presentation/pages/lock_page.dart';
import 'presentation/pages/login_page.dart';
import 'presentation/pages/photos_page.dart';
import 'presentation/pages/shelter_code_page.dart';
import 'presentation/pages/sync_page.dart';
import 'presentation/pages/tasks_page.dart';
import 'services/auth_service.dart';

class CmmsRiverApp extends StatefulWidget {
  const CmmsRiverApp({super.key, required this.initialRoute});

  final String initialRoute;

  @override
  State<CmmsRiverApp> createState() => _CmmsRiverAppState();
}

class _CmmsRiverAppState extends State<CmmsRiverApp> with WidgetsBindingObserver {
  static const _inactivityLogoutAfter = Duration(minutes: 30);
  static const _backgroundRelockAfter = Duration(minutes: 5);

  Timer? _inactivityTimer;
  DateTime? _pausedAt;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _resetInactivityTimer();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _inactivityTimer?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      _pausedAt = DateTime.now();
      return;
    }
    if (state != AppLifecycleState.resumed) return;
    final pausedAt = _pausedAt;
    _pausedAt = null;
    if (pausedAt == null || !AuthService.instance.isLoggedIn) return;
    if (DateTime.now().difference(pausedAt) > _backgroundRelockAfter) {
      AuthService.instance.forceLock();
      navigatorKey.currentState
          ?.pushNamedAndRemoveUntil(Routes.lock, (route) => false);
    }
  }

  void _resetInactivityTimer() {
    _inactivityTimer?.cancel();
    _inactivityTimer = Timer(_inactivityLogoutAfter, _onInactivityTimeout);
  }

  Future<void> _onInactivityTimeout() async {
    if (!AuthService.instance.isLoggedIn) return;
    await AuthService.instance.logout();
    navigatorKey.currentState
        ?.pushNamedAndRemoveUntil(Routes.login, (route) => false);
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      navigatorKey: navigatorKey,
      title: 'CMMS RIVER',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.theme,
      initialRoute: widget.initialRoute,
      // Any touch anywhere resets the 30-minute inactivity logout.
      builder: (context, child) => Listener(
        onPointerDown: (_) => _resetInactivityTimer(),
        behavior: HitTestBehavior.translucent,
        child: child,
      ),
      routes: {
        Routes.login: (_) => const LoginPage(),
        Routes.lock: (_) => const LockPage(),
        Routes.changePassword: (_) => const ChangePasswordPage(),
        Routes.home: (_) => const HomePage(),
        Routes.shelter: (_) => const ShelterCodePage(),
        Routes.tasks: (_) => const TasksPage(),
        Routes.comments: (_) => const CommentsPage(),
        Routes.photos: (_) => const PhotosPage(),
        Routes.sync: (_) => const SyncPage(),
        Routes.feed: (_) => const FeedPage(),
        Routes.hqComments: (_) => const HqCommentsPage(),
        Routes.userManagement: (_) => const UserManagementPage(),
      },
    );
  }
}
