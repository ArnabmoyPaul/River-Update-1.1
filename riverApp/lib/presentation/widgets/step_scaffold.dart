import 'package:flutter/material.dart';

import 'bottom_nav_arrows.dart';

/// Shared chassis for the wizard screens: black global-nav AppBar with
/// save + overflow actions, body, and the << >> arrows at the bottom.
class StepScaffold extends StatelessWidget {
  const StepScaffold({
    super.key,
    required this.title,
    required this.body,
    this.onNext,
    this.floatingActionButton,
    this.appBarColor,
  });

  final String title;
  final Widget body;

  /// Overrides the theme's black global-nav AppBar (e.g. the spec'd green
  /// on the Tasks screen).
  final Color? appBarColor;

  /// Null renders the >> arrow disabled (screen not yet valid / last step).
  final VoidCallback? onNext;
  final Widget? floatingActionButton;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: appBarColor,
        title: Text(title),
      ),
      body: body,
      floatingActionButton: floatingActionButton,
      bottomNavigationBar: BottomNavArrows(
        onBack: () => Navigator.maybePop(context),
        onNext: onNext,
      ),
    );
  }
}
