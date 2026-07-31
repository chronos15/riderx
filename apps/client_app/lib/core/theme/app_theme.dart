import 'package:flutter/material.dart';

class AppTheme {
  static const Color primary = Color(0xFF276EF1);
  static const Color primaryDark = Color(0xFF174EA6);
  static const Color primarySoft = Color(0xFFEAF1FF);
  static const Color ink = Color(0xFF111111);
  static const Color navy = ink;
  static const Color textMuted = Color(0xFF767676);
  static const Color borderLight = Color(0xFFE7E7E7);
  static const Color lightBg = Color(0xFFFFFFFF);
  static const Color darkBg = Color(0xFF111111);
  static const Color darkCard = Color(0xFF171717);
  static const Color darkElevated = Color(0xFF242424);
  static const Color darkBorder = Color(0xFF2E2E2E);

  static const String font = 'Roboto';

  static bool isDark(BuildContext context) => Theme.of(context).brightness == Brightness.dark;
  static Color cardColor(BuildContext context) => isDark(context) ? darkCard : Colors.white;
  static Color softCardColor(BuildContext context) => isDark(context) ? darkElevated : const Color(0xFFF3F3F3);
  static Color borderColor(BuildContext context) => isDark(context) ? darkBorder : borderLight;
  static Color textColor(BuildContext context) => isDark(context) ? const Color(0xFFF5F5F5) : ink;
  static Color mutedColor(BuildContext context) => isDark(context) ? const Color(0xFFA5A5A5) : textMuted;
  static Color iconColor(BuildContext context) => isDark(context) ? const Color(0xFFF5F5F5) : ink;
  static Color inverseButtonColor(BuildContext context) => isDark(context) ? const Color(0xFFEDEDED) : const Color(0xFF111111);
  static Color inverseButtonTextColor(BuildContext context) => isDark(context) ? const Color(0xFF111111) : Colors.white;

  static ThemeData get light {
    final scheme = ColorScheme.fromSeed(
      seedColor: ink,
      brightness: Brightness.light,
      primary: ink,
      secondary: const Color(0xFF404040),
      surface: Colors.white,
      background: lightBg,
    );

    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.light,
      colorScheme: scheme,
      scaffoldBackgroundColor: lightBg,
      fontFamily: font,
      visualDensity: VisualDensity.adaptivePlatformDensity,
      appBarTheme: const AppBarTheme(
        elevation: 0,
        centerTitle: false,
        backgroundColor: Colors.transparent,
        foregroundColor: ink,
        titleTextStyle: TextStyle(color: ink, fontFamily: font, fontSize: 19, fontWeight: FontWeight.w600, letterSpacing: -.4),
      ),
      iconTheme: const IconThemeData(color: ink, size: 22),
      cardTheme: CardThemeData(color: Colors.white, elevation: 0, surfaceTintColor: Colors.transparent, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18))),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: const Color(0xFFF1F1F1),
        hintStyle: const TextStyle(color: Color(0xFF777777), fontWeight: FontWeight.w300),
        labelStyle: const TextStyle(color: textMuted, fontWeight: FontWeight.w300),
        floatingLabelStyle: const TextStyle(color: ink, fontWeight: FontWeight.w500),
        prefixIconColor: ink,
        suffixIconColor: textMuted,
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: const BorderSide(color: borderLight)),
        focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: const BorderSide(color: ink, width: 1.2)),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide.none),
      ),
      textButtonTheme: TextButtonThemeData(style: TextButton.styleFrom(foregroundColor: ink, textStyle: const TextStyle(fontWeight: FontWeight.w500, fontSize: 13))),
      outlinedButtonTheme: OutlinedButtonThemeData(style: OutlinedButton.styleFrom(foregroundColor: ink, side: const BorderSide(color: borderLight), textStyle: const TextStyle(fontWeight: FontWeight.w400), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)))),
      snackBarTheme: SnackBarThemeData(behavior: SnackBarBehavior.floating, backgroundColor: ink, contentTextStyle: const TextStyle(color: Colors.white, fontWeight: FontWeight.w300), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
      dividerTheme: const DividerThemeData(color: borderLight, thickness: 1),
      textTheme: const TextTheme(
        headlineLarge: TextStyle(fontSize: 32, height: 1.08, fontWeight: FontWeight.w600, color: ink, letterSpacing: -1.0),
        headlineMedium: TextStyle(fontSize: 27, height: 1.10, fontWeight: FontWeight.w600, color: ink, letterSpacing: -.7),
        headlineSmall: TextStyle(fontSize: 23, height: 1.12, fontWeight: FontWeight.w500, color: ink, letterSpacing: -.45),
        titleLarge: TextStyle(fontSize: 22, height: 1.12, fontWeight: FontWeight.w600, color: ink, letterSpacing: -.45),
        titleMedium: TextStyle(fontSize: 17, height: 1.25, fontWeight: FontWeight.w500, color: ink, letterSpacing: -.1),
        titleSmall: TextStyle(fontSize: 14, height: 1.25, fontWeight: FontWeight.w400, color: ink),
        bodyLarge: TextStyle(fontSize: 16, color: Color(0xFF2F2F2F), height: 1.45, fontWeight: FontWeight.w300),
        bodyMedium: TextStyle(fontSize: 14, color: textMuted, height: 1.42, fontWeight: FontWeight.w300),
        bodySmall: TextStyle(fontSize: 12, color: Color(0xFF8A8A8A), height: 1.35, fontWeight: FontWeight.w300),
        labelLarge: TextStyle(fontSize: 15, color: ink, fontWeight: FontWeight.w500),
        labelMedium: TextStyle(fontSize: 12, color: textMuted, fontWeight: FontWeight.w300),
      ),
    );
  }

  static ThemeData get dark {
    final scheme = ColorScheme.fromSeed(
      seedColor: Colors.white,
      brightness: Brightness.dark,
      primary: Colors.white,
      secondary: const Color(0xFFC9C9C9),
      surface: darkCard,
      background: darkBg,
    );

    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      colorScheme: scheme,
      scaffoldBackgroundColor: darkBg,
      fontFamily: font,
      visualDensity: VisualDensity.adaptivePlatformDensity,
      appBarTheme: const AppBarTheme(
        elevation: 0,
        centerTitle: false,
        backgroundColor: Colors.transparent,
        foregroundColor: Colors.white,
        titleTextStyle: TextStyle(color: Colors.white, fontFamily: font, fontSize: 19, fontWeight: FontWeight.w600, letterSpacing: -.4),
      ),
      iconTheme: const IconThemeData(color: Colors.white, size: 22),
      cardTheme: CardThemeData(color: darkCard, elevation: 0, surfaceTintColor: Colors.transparent, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18))),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: darkElevated,
        hintStyle: const TextStyle(color: Color(0xFF9A9A9A), fontWeight: FontWeight.w300),
        labelStyle: const TextStyle(color: Color(0xFFA5A5A5), fontWeight: FontWeight.w300),
        floatingLabelStyle: const TextStyle(color: Colors.white, fontWeight: FontWeight.w500),
        prefixIconColor: Colors.white,
        suffixIconColor: Color(0xFFA5A5A5),
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: const BorderSide(color: darkBorder)),
        focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: const BorderSide(color: Colors.white, width: 1.2)),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide.none),
      ),
      textButtonTheme: TextButtonThemeData(style: TextButton.styleFrom(foregroundColor: Colors.white, textStyle: const TextStyle(fontWeight: FontWeight.w500, fontSize: 13))),
      outlinedButtonTheme: OutlinedButtonThemeData(style: OutlinedButton.styleFrom(foregroundColor: Colors.white, side: const BorderSide(color: darkBorder), textStyle: const TextStyle(fontWeight: FontWeight.w400), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)))),
      snackBarTheme: SnackBarThemeData(behavior: SnackBarBehavior.floating, backgroundColor: darkElevated, contentTextStyle: const TextStyle(color: Colors.white, fontWeight: FontWeight.w300), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
      dividerTheme: const DividerThemeData(color: darkBorder, thickness: 1),
      textTheme: const TextTheme(
        headlineLarge: TextStyle(fontSize: 32, height: 1.08, fontWeight: FontWeight.w600, color: Colors.white, letterSpacing: -1.0),
        headlineMedium: TextStyle(fontSize: 27, height: 1.10, fontWeight: FontWeight.w600, color: Colors.white, letterSpacing: -.7),
        headlineSmall: TextStyle(fontSize: 23, height: 1.12, fontWeight: FontWeight.w500, color: Colors.white, letterSpacing: -.45),
        titleLarge: TextStyle(fontSize: 22, height: 1.12, fontWeight: FontWeight.w600, color: Colors.white, letterSpacing: -.45),
        titleMedium: TextStyle(fontSize: 17, height: 1.25, fontWeight: FontWeight.w500, color: Colors.white, letterSpacing: -.1),
        titleSmall: TextStyle(fontSize: 14, height: 1.25, fontWeight: FontWeight.w400, color: Colors.white),
        bodyLarge: TextStyle(fontSize: 16, color: Color(0xFFE4E4E4), height: 1.45, fontWeight: FontWeight.w300),
        bodyMedium: TextStyle(fontSize: 14, color: Color(0xFFA5A5A5), height: 1.42, fontWeight: FontWeight.w300),
        bodySmall: TextStyle(fontSize: 12, color: Color(0xFF8E8E8E), height: 1.35, fontWeight: FontWeight.w300),
        labelLarge: TextStyle(fontSize: 15, color: Colors.white, fontWeight: FontWeight.w500),
        labelMedium: TextStyle(fontSize: 12, color: Color(0xFFA5A5A5), fontWeight: FontWeight.w300),
      ),
    );
  }
}
