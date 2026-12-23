import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

ThemeData notesTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final accent = dark ? const Color(0xFFFFD052) : const Color(0xFFAA6B00);
  final background = dark ? const Color(0xFF101011) : const Color(0xFFF3F3F7);
  final card = dark ? const Color(0xFF202022) : Colors.white;
  final scheme =
      ColorScheme.fromSeed(
        seedColor: const Color(0xFFFFBE22),
        brightness: brightness,
      ).copyWith(
        primary: accent,
        surface: card,
        onSurface: dark ? Colors.white : const Color(0xFF19191B),
        onSurfaceVariant: dark
            ? const Color(0xFFB3B3BB)
            : const Color(0xFF707078),
        outlineVariant: dark
            ? const Color(0xFF343437)
            : const Color(0xFFE8E8EB),
      );
  return ThemeData(
    colorScheme: scheme,
    brightness: brightness,
    scaffoldBackgroundColor: background,
    popupMenuTheme: PopupMenuThemeData(
      color: dark ? const Color(0xFF2C2C2E) : card,
      surfaceTintColor: Colors.transparent,
      shadowColor: Colors.black.withValues(alpha: dark ? .42 : .20),
      elevation: 8,
      menuPadding: const EdgeInsets.symmetric(vertical: 4),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(15),
        side: BorderSide(width: .5, color: scheme.outlineVariant),
      ),
    ),
    cupertinoOverrideTheme: CupertinoThemeData(
      primaryColor: accent,
      brightness: brightness,
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: background,
      surfaceTintColor: Colors.transparent,
      foregroundColor: accent,
      centerTitle: true,
      elevation: 0,
      titleTextStyle: TextStyle(
        fontSize: 17,
        fontWeight: FontWeight.w600,
        color: scheme.onSurface,
      ),
    ),
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: accent,
      selectionColor: accent.withValues(alpha: 0.2),
      selectionHandleColor: accent,
    ),
    inputDecorationTheme: const InputDecorationTheme(border: InputBorder.none),
    dividerTheme: DividerThemeData(
      color: scheme.outlineVariant,
      space: 1,
      thickness: 0.5,
    ),
    splashFactory: NoSplash.splashFactory,
    useMaterial3: true,
  );
}
