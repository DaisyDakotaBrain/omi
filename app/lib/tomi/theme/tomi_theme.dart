/// T-Omi app-wide theme — adopts Omi's own design tokens
/// ([ResponsiveHelper] palette + [AppStyles] scale) into a single [ThemeData]
/// so the T-Omi shell matches the stock Omi look: near-black surfaces, a purple
/// accent, SF Pro Display, and radius-12 controls. Mirrors the structure of the
/// stock app theme (`main.dart:361-386`), retuned to the premium dark palette.
library;

import 'package:flutter/material.dart';

import 'package:omi/utils/responsive/responsive_helper.dart';
import 'package:omi/utils/ui_guidelines.dart';

/// The shared T-Omi [ThemeData]. Built from Omi tokens; purple-on-dark.
ThemeData tomiTheme() {
  const purple = ResponsiveHelper.purplePrimary; // #8B5CF6
  const purpleAccent = ResponsiveHelper.purpleAccent; // #7C3AED
  const bg = ResponsiveHelper.backgroundPrimary; // #0F0F0F
  const surface = ResponsiveHelper.backgroundSecondary; // #1A1A1A
  const textPrimary = ResponsiveHelper.textPrimary; // #FFFFFF

  const radius = BorderRadius.all(Radius.circular(AppStyles.radiusLarge)); // 12

  return ThemeData(
    useMaterial3: false,
    fontFamily: 'SF Pro Display',
    scaffoldBackgroundColor: bg,
    colorScheme: const ColorScheme.dark(
      primary: purple,
      secondary: purple,
      surface: surface,
      onPrimary: textPrimary,
      onSecondary: textPrimary,
      onSurface: textPrimary,
    ),
    appBarTheme: const AppBarTheme(
      backgroundColor: bg,
      foregroundColor: textPrimary,
      elevation: 0,
      centerTitle: false,
      titleTextStyle: TextStyle(
        fontFamily: 'SF Pro Display',
        fontSize: 18,
        fontWeight: FontWeight.w600,
        color: textPrimary,
      ),
    ),
    textTheme: const TextTheme(
      titleLarge: TextStyle(fontSize: 18, fontWeight: FontWeight.w600, color: ResponsiveHelper.textPrimary),
      titleMedium: TextStyle(fontSize: 16, fontWeight: FontWeight.w500, color: ResponsiveHelper.textPrimary),
      bodyMedium: TextStyle(fontSize: 14, color: ResponsiveHelper.textSecondary),
      bodySmall: TextStyle(fontSize: 12, color: ResponsiveHelper.textTertiary),
      labelMedium: TextStyle(fontSize: 12, color: ResponsiveHelper.textQuaternary),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: purple,
        foregroundColor: textPrimary,
        shape: const RoundedRectangleBorder(borderRadius: radius),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: ResponsiveHelper.textSecondary,
        side: const BorderSide(color: ResponsiveHelper.backgroundQuaternary),
        shape: const RoundedRectangleBorder(borderRadius: radius),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(foregroundColor: purpleAccent),
    ),
    inputDecorationTheme: const InputDecorationTheme(
      filled: true,
      fillColor: surface,
      contentPadding: EdgeInsets.symmetric(horizontal: AppStyles.spacingL, vertical: AppStyles.spacingM),
      border: OutlineInputBorder(borderRadius: radius, borderSide: BorderSide.none),
      enabledBorder: OutlineInputBorder(borderRadius: radius, borderSide: BorderSide.none),
      focusedBorder: OutlineInputBorder(
        borderRadius: radius,
        borderSide: BorderSide(color: purple),
      ),
    ),
    textSelectionTheme: const TextSelectionThemeData(
      cursorColor: textPrimary,
      selectionColor: purpleAccent,
      selectionHandleColor: textPrimary,
    ),
  );
}
