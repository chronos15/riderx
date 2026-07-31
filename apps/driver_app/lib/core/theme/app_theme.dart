import 'package:flutter/material.dart';

class AppTheme {
  static const Color primary = Color(0xFF276EF1);
  static const Color primaryDark = Color(0xFF5B8FF9);
  static const Color primarySoft = Color(0xFFEAF1FF);
  static const Color ink = Color(0xFF050505);
  static const Color navy = ink;
  static const Color textMuted = Color(0xFF6B6B6B);
  static const Color borderLight = Color(0xFFE7E7E7);
  static const Color lightBg = Color(0xFFFFFFFF);
  static const Color lightSurface = Color(0xFFF4F4F4);
  static const Color darkBg = Color(0xFF080808);
  static const Color darkCard = Color(0xFF141414);
  static const Color darkElevated = Color(0xFF202020);
  static const Color darkBorder = Color(0xFF303030);

  static const String font = 'Roboto';

  static bool isDark(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark;
  static Color cardColor(BuildContext context) =>
      isDark(context) ? darkCard : Colors.white;
  static Color softCardColor(BuildContext context) =>
      isDark(context) ? darkElevated : lightSurface;
  static Color borderColor(BuildContext context) =>
      isDark(context) ? darkBorder : borderLight;
  static Color textColor(BuildContext context) =>
      isDark(context) ? const Color(0xFFF7F7F7) : ink;
  static Color mutedColor(BuildContext context) =>
      isDark(context) ? const Color(0xFFA9A9A9) : textMuted;
  static Color iconColor(BuildContext context) => textColor(context);
  static Color inverseButtonColor(BuildContext context) =>
      isDark(context) ? const Color(0xFFF1F1F1) : ink;
  static Color inverseButtonTextColor(BuildContext context) =>
      isDark(context) ? ink : Colors.white;

  static ThemeData get light {
    const scheme = ColorScheme.light(
      primary: ink,
      onPrimary: Colors.white,
      secondary: primary,
      onSecondary: Colors.white,
      surface: Colors.white,
      onSurface: ink,
      error: Color(0xFFC83242),
    );

    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.light,
      colorScheme: scheme,
      scaffoldBackgroundColor: lightBg,
      fontFamily: font,
      visualDensity: VisualDensity.adaptivePlatformDensity,
      splashColor: ink.withOpacity(.05),
      highlightColor: Colors.transparent,
      appBarTheme: const AppBarTheme(
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        foregroundColor: ink,
        titleTextStyle: TextStyle(
          color: ink,
          fontFamily: font,
          fontSize: 20,
          fontWeight: FontWeight.w500,
          letterSpacing: -.35,
        ),
      ),
      iconTheme: const IconThemeData(color: ink, size: 22),
      cardTheme: CardThemeData(
        color: Colors.white,
        elevation: 0,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          side: const BorderSide(color: borderLight),
          borderRadius: BorderRadius.circular(20),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: lightSurface,
        hintStyle: const TextStyle(
          color: Color(0xFF777777),
          fontWeight: FontWeight.w300,
        ),
        labelStyle: const TextStyle(
          color: textMuted,
          fontWeight: FontWeight.w300,
        ),
        floatingLabelStyle: const TextStyle(
          color: ink,
          fontWeight: FontWeight.w500,
        ),
        prefixIconColor: ink,
        suffixIconColor: textMuted,
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: const BorderSide(color: borderLight),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: const BorderSide(color: ink, width: 1.2),
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide.none,
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        height: 72,
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        indicatorColor: const Color(0xFFF0F0F0),
        labelTextStyle: WidgetStateProperty.resolveWith((states) => TextStyle(
              color: states.contains(WidgetState.selected) ? ink : textMuted,
              fontSize: 11,
              fontWeight: states.contains(WidgetState.selected)
                  ? FontWeight.w500
                  : FontWeight.w300,
            )),
        iconTheme: WidgetStateProperty.resolveWith((states) => IconThemeData(
              color: states.contains(WidgetState.selected) ? ink : textMuted,
              size: 24,
            )),
      ),
      dividerTheme: const DividerThemeData(color: borderLight, thickness: 1),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: ink,
        contentTextStyle: const TextStyle(
          color: Colors.white,
          fontWeight: FontWeight.w300,
        ),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
      textTheme: const TextTheme(
        displaySmall: TextStyle(
          fontSize: 42,
          height: 1.05,
          fontWeight: FontWeight.w500,
          color: ink,
          letterSpacing: -1.5,
        ),
        headlineLarge: TextStyle(
          fontSize: 34,
          height: 1.08,
          fontWeight: FontWeight.w500,
          color: ink,
          letterSpacing: -1.1,
        ),
        headlineMedium: TextStyle(
          fontSize: 28,
          height: 1.10,
          fontWeight: FontWeight.w500,
          color: ink,
          letterSpacing: -.8,
        ),
        headlineSmall: TextStyle(
          fontSize: 24,
          height: 1.12,
          fontWeight: FontWeight.w500,
          color: ink,
          letterSpacing: -.5,
        ),
        titleLarge: TextStyle(
          fontSize: 22,
          height: 1.15,
          fontWeight: FontWeight.w500,
          color: ink,
          letterSpacing: -.35,
        ),
        titleMedium: TextStyle(
          fontSize: 17,
          height: 1.25,
          fontWeight: FontWeight.w400,
          color: ink,
        ),
        titleSmall: TextStyle(
          fontSize: 14,
          height: 1.25,
          fontWeight: FontWeight.w400,
          color: ink,
        ),
        bodyLarge: TextStyle(
          fontSize: 16,
          color: Color(0xFF303030),
          height: 1.45,
          fontWeight: FontWeight.w300,
        ),
        bodyMedium: TextStyle(
          fontSize: 14,
          color: textMuted,
          height: 1.42,
          fontWeight: FontWeight.w300,
        ),
        bodySmall: TextStyle(
          fontSize: 12,
          color: Color(0xFF858585),
          height: 1.35,
          fontWeight: FontWeight.w300,
        ),
        labelLarge: TextStyle(
          fontSize: 15,
          color: ink,
          fontWeight: FontWeight.w500,
        ),
        labelMedium: TextStyle(
          fontSize: 12,
          color: textMuted,
          fontWeight: FontWeight.w300,
        ),
      ),
    );
  }

  static ThemeData get dark {
    const scheme = ColorScheme.dark(
      primary: Colors.white,
      onPrimary: ink,
      secondary: primaryDark,
      onSecondary: Colors.white,
      surface: darkCard,
      onSurface: Colors.white,
      error: Color(0xFFFF7180),
    );

    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      colorScheme: scheme,
      scaffoldBackgroundColor: darkBg,
      fontFamily: font,
      visualDensity: VisualDensity.adaptivePlatformDensity,
      splashColor: Colors.white.withOpacity(.06),
      highlightColor: Colors.transparent,
      appBarTheme: const AppBarTheme(
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        backgroundColor: darkBg,
        surfaceTintColor: Colors.transparent,
        foregroundColor: Colors.white,
        titleTextStyle: TextStyle(
          color: Colors.white,
          fontFamily: font,
          fontSize: 20,
          fontWeight: FontWeight.w500,
          letterSpacing: -.35,
        ),
      ),
      iconTheme: const IconThemeData(color: Colors.white, size: 22),
      cardTheme: CardThemeData(
        color: darkCard,
        elevation: 0,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          side: const BorderSide(color: darkBorder),
          borderRadius: BorderRadius.circular(20),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: darkElevated,
        hintStyle: const TextStyle(
          color: Color(0xFF9A9A9A),
          fontWeight: FontWeight.w300,
        ),
        labelStyle: const TextStyle(
          color: Color(0xFFA9A9A9),
          fontWeight: FontWeight.w300,
        ),
        floatingLabelStyle: const TextStyle(
          color: Colors.white,
          fontWeight: FontWeight.w500,
        ),
        prefixIconColor: Colors.white,
        suffixIconColor: const Color(0xFFA9A9A9),
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: const BorderSide(color: darkBorder),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: const BorderSide(color: Colors.white, width: 1.2),
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide.none,
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        height: 72,
        backgroundColor: darkBg,
        surfaceTintColor: Colors.transparent,
        indicatorColor: darkElevated,
        labelTextStyle: WidgetStateProperty.resolveWith((states) => TextStyle(
              color: states.contains(WidgetState.selected)
                  ? Colors.white
                  : const Color(0xFF8D8D8D),
              fontSize: 11,
              fontWeight: states.contains(WidgetState.selected)
                  ? FontWeight.w500
                  : FontWeight.w300,
            )),
        iconTheme: WidgetStateProperty.resolveWith((states) => IconThemeData(
              color: states.contains(WidgetState.selected)
                  ? Colors.white
                  : const Color(0xFF8D8D8D),
              size: 24,
            )),
      ),
      dividerTheme: const DividerThemeData(color: darkBorder, thickness: 1),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: darkElevated,
        contentTextStyle: const TextStyle(
          color: Colors.white,
          fontWeight: FontWeight.w300,
        ),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
      textTheme: const TextTheme(
        displaySmall: TextStyle(
          fontSize: 42,
          height: 1.05,
          fontWeight: FontWeight.w500,
          color: Colors.white,
          letterSpacing: -1.5,
        ),
        headlineLarge: TextStyle(
          fontSize: 34,
          height: 1.08,
          fontWeight: FontWeight.w500,
          color: Colors.white,
          letterSpacing: -1.1,
        ),
        headlineMedium: TextStyle(
          fontSize: 28,
          height: 1.10,
          fontWeight: FontWeight.w500,
          color: Colors.white,
          letterSpacing: -.8,
        ),
        headlineSmall: TextStyle(
          fontSize: 24,
          height: 1.12,
          fontWeight: FontWeight.w500,
          color: Colors.white,
          letterSpacing: -.5,
        ),
        titleLarge: TextStyle(
          fontSize: 22,
          height: 1.15,
          fontWeight: FontWeight.w500,
          color: Colors.white,
          letterSpacing: -.35,
        ),
        titleMedium: TextStyle(
          fontSize: 17,
          height: 1.25,
          fontWeight: FontWeight.w400,
          color: Colors.white,
        ),
        titleSmall: TextStyle(
          fontSize: 14,
          height: 1.25,
          fontWeight: FontWeight.w400,
          color: Colors.white,
        ),
        bodyLarge: TextStyle(
          fontSize: 16,
          color: Color(0xFFE7E7E7),
          height: 1.45,
          fontWeight: FontWeight.w300,
        ),
        bodyMedium: TextStyle(
          fontSize: 14,
          color: Color(0xFFA9A9A9),
          height: 1.42,
          fontWeight: FontWeight.w300,
        ),
        bodySmall: TextStyle(
          fontSize: 12,
          color: Color(0xFF888888),
          height: 1.35,
          fontWeight: FontWeight.w300,
        ),
        labelLarge: TextStyle(
          fontSize: 15,
          color: Colors.white,
          fontWeight: FontWeight.w500,
        ),
        labelMedium: TextStyle(
          fontSize: 12,
          color: Color(0xFFA9A9A9),
          fontWeight: FontWeight.w300,
        ),
      ),
    );
  }
}
