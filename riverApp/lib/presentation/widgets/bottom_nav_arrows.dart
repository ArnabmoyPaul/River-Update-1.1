import 'package:flutter/material.dart';

/// The << >> wizard arrows shown at the bottom of every form screen.
/// Ghost pill for back, Action Blue pill for next; next disables when
/// [onNext] is null (invalid screen state).
class BottomNavArrows extends StatelessWidget {
  const BottomNavArrows({super.key, this.onBack, this.onNext});

  final VoidCallback? onBack;
  final VoidCallback? onNext;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 8, 24, 16),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            OutlinedButton(
              onPressed: onBack,
              child: const Icon(Icons.arrow_back, size: 20),
            ),
            FilledButton(
              onPressed: onNext,
              child: const Icon(Icons.arrow_forward, size: 20),
            ),
          ],
        ),
      ),
    );
  }
}
