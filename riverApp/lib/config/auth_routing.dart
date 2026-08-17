import 'package:flutter/widgets.dart';

import '../services/auth_service.dart';
import 'routes.dart';

/// Global navigator key so code without a BuildContext (AuthClient's
/// onSessionExpired, main.dart's startup routing) can still navigate.
final navigatorKey = GlobalKey<NavigatorState>();

/// Where to land right after a successful login, PIN unlock, or a
/// still-valid session found at cold start. Both LoginPage and main.dart's
/// startup routing funnel through this so the force-password-change and
/// app-lock rules only live in one place.
String postAuthRoute() {
  final auth = AuthService.instance;
  if (auth.forcePasswordChange) return Routes.changePassword;
  // ponytail: accounts with no PIN set skip the lock screen entirely rather
  // than forcing PIN setup — add a setup flow if that gap matters later.
  if (auth.hasPin && auth.pinLockActive) return Routes.lock;
  return Routes.home;
}
