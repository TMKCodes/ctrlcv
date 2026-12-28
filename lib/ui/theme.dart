import 'package:flutter/material.dart';

const _ink = Color(0xFF14191F);
const _amber = Color(0xFFFFB224);

ThemeData buildTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final scheme =
      ColorScheme.fromSeed(
        seedColor: const Color(0xFF5B6B7C),
        brightness: brightness,
        dynamicSchemeVariant: DynamicSchemeVariant.neutral,
      ).copyWith(
        primary: dark ? _amber : _ink,
        onPrimary: dark ? _ink : Colors.white,
        tertiary: dark ? _amber : const Color(0xFF9A5B00),
        surface: dark ? _ink : const Color(0xFFF3F5F7),
        surfaceContainer: dark ? const Color(0xFF1F262E) : Colors.white,
        outlineVariant: dark
            ? const Color(0xFF323B45)
            : const Color(0xFFD9DEE4),
      );
  return ThemeData(
    colorScheme: scheme,
    scaffoldBackgroundColor: scheme.surface,
    appBarTheme: AppBarTheme(
      backgroundColor: scheme.surface,
      scrolledUnderElevation: 0,
    ),
    snackBarTheme: const SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      width: 340,
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(48, 48),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
    ),
  );
}
