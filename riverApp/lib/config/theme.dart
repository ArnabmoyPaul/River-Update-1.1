import 'package:flutter/material.dart';

/// Design tokens from `DESIGN (1).md` (Apple-style system):
/// single Action Blue accent, ink text, white/parchment canvases,
/// black global nav, pill-shaped actions, no decorative shadows.
abstract final class AppColors {
  static const primary = Color(0xFF0066CC); // Action Blue
  static const primaryFocus = Color(0xFF0071E3);
  static const primaryOnDark = Color(0xFF2997FF);
  static const ink = Color(0xFF1D1D1F);
  static const inkMuted80 = Color(0xFF333333);
  static const inkMuted48 = Color(0xFF7A7A7A);
  static const canvas = Color(0xFFFFFFFF);
  static const parchment = Color(0xFFF5F5F7);
  static const pearl = Color(0xFFFAFAFC);
  static const hairline = Color(0xFFE0E0E0);
  static const dividerSoft = Color(0xFFF0F0F0);
  static const navBlack = Color(0xFF000000);
  static const tileDark = Color(0xFF272729);
}

abstract final class AppTheme {
  // ponytail: system font stands in for SF Pro / Inter; bundle Inter when
  // pixel-fidelity to the design file matters.
  static ThemeData get theme => ThemeData(
        useMaterial3: true,
        scaffoldBackgroundColor: AppColors.canvas,
        colorScheme: const ColorScheme.light(
          primary: AppColors.primary,
          onPrimary: Colors.white,
          surface: AppColors.canvas,
          onSurface: AppColors.ink,
          outline: AppColors.hairline,
        ),
        appBarTheme: const AppBarTheme(
          // {component.global-nav}: true black, thin, quiet.
          backgroundColor: AppColors.navBlack,
          foregroundColor: Colors.white,
          elevation: 0,
          centerTitle: true,
          toolbarHeight: 48,
          titleTextStyle: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w600,
            letterSpacing: -0.374,
            color: Colors.white,
          ),
        ),
        textTheme: const TextTheme(
          // hero-display
          displayLarge: TextStyle(fontSize: 56, fontWeight: FontWeight.w600, height: 1.07, letterSpacing: -0.28, color: AppColors.ink),
          // display-lg
          displayMedium: TextStyle(fontSize: 40, fontWeight: FontWeight.w600, height: 1.1, color: AppColors.ink),
          // display-md
          headlineMedium: TextStyle(fontSize: 34, fontWeight: FontWeight.w600, height: 1.47, letterSpacing: -0.374, color: AppColors.ink),
          // lead
          headlineSmall: TextStyle(fontSize: 28, fontWeight: FontWeight.w400, height: 1.14, letterSpacing: 0.196, color: AppColors.ink),
          // tagline
          titleLarge: TextStyle(fontSize: 21, fontWeight: FontWeight.w600, height: 1.19, letterSpacing: 0.231, color: AppColors.ink),
          // body-strong
          titleMedium: TextStyle(fontSize: 17, fontWeight: FontWeight.w600, height: 1.24, letterSpacing: -0.374, color: AppColors.ink),
          // body — 17px, not 16
          bodyLarge: TextStyle(fontSize: 17, fontWeight: FontWeight.w400, height: 1.47, letterSpacing: -0.374, color: AppColors.ink),
          // caption
          bodyMedium: TextStyle(fontSize: 14, fontWeight: FontWeight.w400, height: 1.43, letterSpacing: -0.224, color: AppColors.ink),
          // fine-print
          bodySmall: TextStyle(fontSize: 12, fontWeight: FontWeight.w400, letterSpacing: -0.12, color: AppColors.inkMuted48),
          // button
          labelLarge: TextStyle(fontSize: 17, fontWeight: FontWeight.w400, letterSpacing: -0.374),
          // button-utility
          labelMedium: TextStyle(fontSize: 14, fontWeight: FontWeight.w400, height: 1.29, letterSpacing: -0.224),
        ),
        // {component.button-primary}: Action Blue pill.
        filledButtonTheme: FilledButtonThemeData(
          style: FilledButton.styleFrom(
            backgroundColor: AppColors.primary,
            foregroundColor: Colors.white,
            shape: const StadiumBorder(),
            padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 11),
            textStyle: const TextStyle(fontSize: 17, fontWeight: FontWeight.w400, letterSpacing: -0.374),
          ),
        ),
        // {component.button-secondary-pill}: ghost pill.
        outlinedButtonTheme: OutlinedButtonThemeData(
          style: OutlinedButton.styleFrom(
            foregroundColor: AppColors.primary,
            side: const BorderSide(color: AppColors.primary),
            shape: const StadiumBorder(),
            padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 11),
            textStyle: const TextStyle(fontSize: 17, fontWeight: FontWeight.w400, letterSpacing: -0.374),
          ),
        ),
        textButtonTheme: TextButtonThemeData(
          style: TextButton.styleFrom(foregroundColor: AppColors.primary),
        ),
        dividerTheme: const DividerThemeData(color: AppColors.dividerSoft, thickness: 1, space: 1),
        dialogTheme: const DialogThemeData(
          backgroundColor: AppColors.canvas,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.all(Radius.circular(18)),
          ),
        ),
        bottomSheetTheme: const BottomSheetThemeData(
          backgroundColor: AppColors.canvas,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
          ),
        ),
      );
}

/// {component.search-input}: pill-shaped field with hairline border.
InputDecoration pillInputDecoration({
  String? hint,
  Widget? prefixIcon,
  Widget? suffixIcon,
}) =>
    InputDecoration(
      hintText: hint,
      hintStyle: const TextStyle(
          color: AppColors.inkMuted48, fontSize: 17, fontWeight: FontWeight.w400),
      prefixIcon: prefixIcon,
      suffixIcon: suffixIcon,
      filled: true,
      fillColor: AppColors.canvas,
      contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(9999),
        borderSide: const BorderSide(color: AppColors.hairline),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(9999),
        borderSide: const BorderSide(color: AppColors.primaryFocus, width: 2),
      ),
    );
