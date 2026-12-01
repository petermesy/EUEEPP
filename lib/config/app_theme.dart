import 'package:flutter/material.dart';

class AppTheme {
  static const Color green = Color(0xFF2D7035);
  static const Color deepGreen = Color(0xFF1E4F28);
  static const Color gold = Color(0xFFE0AE45);
  static const Color background = Color(0xFFF7F8F5);
  static const Color ink = Color(0xFF1E2B25);
  static const Color muted = Color(0xFF6D7972);

  static ThemeData get light {
    final colorScheme = ColorScheme.fromSeed(
      seedColor: green,
      primary: green,
      secondary: gold,
      surface: Colors.white,
    );

    return ThemeData(
      useMaterial3: true,
      colorScheme: colorScheme,
      scaffoldBackgroundColor: background,
      fontFamily: 'Roboto',
      appBarTheme: const AppBarTheme(
        backgroundColor: background,
        foregroundColor: ink,
        elevation: 0,
        centerTitle: false,
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: Colors.white,
        indicatorColor: green.withValues(alpha: 0.12),
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          return TextStyle(
            color: states.contains(WidgetState.selected) ? green : muted,
            fontSize: 12,
            fontWeight: states.contains(WidgetState.selected)
                ? FontWeight.w700
                : FontWeight.w500,
          );
        }),
      ),
      cardTheme: CardThemeData(
        color: Colors.white,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: const BorderSide(color: Color(0xFFE9EDE9)),
        ),
      ),
    );
  }
}
