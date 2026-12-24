import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';

import '../widgets/glass.dart';

/// Space to leave at the bottom of tab pages so content can scroll clear of the floating glass bar.
const double navClearance = 104;

class AppColors {
  static const primary = Color(0xFF008A45);
  static const primaryDark = Color(0xFF00602F);
  static const primaryLight = Color(0xFFE8F5E9);
  static const accent = Color(0xFFF9A825);
  static const accentDark = Color(0xFFF57F17);
  static const bg = Color(0xFFF5F7F2);
  static const card = Colors.white;
  // Near-black used for primary pill buttons (as in the reference designs)
  static const ink = Color(0xFF111814);
  // Logo green and a fresh lime accent
  static const leaf = Color(0xFF009D4E);
  static const lime = Color(0xFFB5D334);
  static const soft = Color(0xFFEFF3EA);
  static const text = Color(0xFF1F2A1F);
  static const muted = Color(0xFF6B7B6B);
  static const border = Color(0xFFE0E6DD);
  static const danger = Color(0xFFC62828);
  static const dangerLight = Color(0xFFFFEBEE);
  static const info = Color(0xFF1565C0);
  static const infoLight = Color(0xFFE3F2FD);
  static const warning = Color(0xFFEF6C00);
  static const warningLight = Color(0xFFFFF3E0);
  // Sale colour: used only for discounts, savings and low stock, so it always means "deal"
  static const coral = Color(0xFFFF5A36);
  static const coralSoft = Color(0xFFFFEDE7);
  static const sun = Color(0xFFFFC22E);
}

/// Gradient presets. Kept to the brand's own family (ink, greens) plus one sale colour, so the app
/// reads as one product rather than a rainbow: coral is reserved for prices, discounts and urgency.
class AppGradients {
  static const sale = LinearGradient(colors: [AppColors.coral, Color(0xFFEE4A2B)], begin: Alignment.topLeft, end: Alignment.bottomRight);
  static const night = LinearGradient(colors: [AppColors.ink, Color(0xFF1E3A2A)], begin: Alignment.topLeft, end: Alignment.bottomRight);
  static const deal = night;
  static const leaf = LinearGradient(colors: [AppColors.primary, AppColors.primaryDark], begin: Alignment.topLeft, end: Alignment.bottomRight);
  static const cta = night;
  static const sky = leaf;
}

ThemeData buildTheme() {
  final scheme = ColorScheme.fromSeed(seedColor: AppColors.primary, primary: AppColors.primary, secondary: AppColors.accent);
  final radius = BorderRadius.circular(16);
  final base = ThemeData(useMaterial3: true, colorScheme: scheme);
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    textTheme: GoogleFonts.plusJakartaSansTextTheme(base.textTheme).apply(bodyColor: AppColors.text, displayColor: AppColors.text),
    scaffoldBackgroundColor: AppColors.bg,
    // One smooth transition everywhere: the new page glides in and fades up while the old one recedes
    pageTransitionsTheme: const PageTransitionsTheme(
      builders: {TargetPlatform.android: SmoothPageTransitionsBuilder(), TargetPlatform.iOS: SmoothPageTransitionsBuilder()},
    ),
    // Frosted-glass back and close buttons on every screen
    actionIconTheme: ActionIconThemeData(
      backButtonIconBuilder: (_) => const GlassIconBadge(Icons.arrow_back_rounded),
      closeButtonIconBuilder: (_) => const GlassIconBadge(Icons.close_rounded),
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: AppColors.bg,
      foregroundColor: AppColors.ink,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      systemOverlayStyle: SystemUiOverlayStyle.dark,
      titleTextStyle: GoogleFonts.plusJakartaSans(fontSize: 21, fontWeight: FontWeight.w800, color: AppColors.ink, letterSpacing: -0.4),
    ),
    cardTheme: CardThemeData(
      color: AppColors.card,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: Colors.white,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
      border: OutlineInputBorder(
        borderRadius: radius,
        borderSide: const BorderSide(color: AppColors.border),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: radius,
        borderSide: const BorderSide(color: AppColors.border),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: radius,
        borderSide: const BorderSide(color: AppColors.ink, width: 1.5),
      ),
      floatingLabelStyle: const TextStyle(color: AppColors.ink, fontWeight: FontWeight.w700),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: AppColors.ink,
        foregroundColor: Colors.white,
        disabledBackgroundColor: AppColors.border,
        minimumSize: const Size(48, 54),
        shape: const StadiumBorder(),
        textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(48, 54),
        foregroundColor: AppColors.ink,
        side: const BorderSide(color: AppColors.ink, width: 1.5),
        shape: const StadiumBorder(),
        textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: AppColors.primaryDark,
        textStyle: const TextStyle(fontWeight: FontWeight.w800),
      ),
    ),
    tabBarTheme: const TabBarThemeData(
      labelColor: AppColors.ink,
      unselectedLabelColor: AppColors.muted,
      indicatorColor: AppColors.ink,
      indicatorSize: TabBarIndicatorSize.label,
      dividerColor: Colors.transparent,
      labelStyle: TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
      unselectedLabelStyle: TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: AppColors.ink,
      actionTextColor: AppColors.lime,
      contentTextStyle: GoogleFonts.plusJakartaSans(color: Colors.white, fontWeight: FontWeight.w600),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(26)),
      titleTextStyle: GoogleFonts.plusJakartaSans(fontSize: 19, fontWeight: FontWeight.w800, color: AppColors.ink),
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? AppColors.lime : Colors.white),
      trackColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? AppColors.ink : AppColors.border),
      trackOutlineColor: WidgetStateProperty.all(Colors.transparent),
    ),
    progressIndicatorTheme: const ProgressIndicatorThemeData(color: AppColors.primary),
    dividerTheme: const DividerThemeData(color: AppColors.border, thickness: 1, space: 20),
    listTileTheme: const ListTileThemeData(iconColor: AppColors.ink),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: Colors.white,
      indicatorColor: AppColors.primaryLight,
      labelTextStyle: WidgetStateProperty.all(const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
    ),
    chipTheme: ChipThemeData(
      selectedColor: AppColors.ink,
      backgroundColor: Colors.white,
      side: const BorderSide(color: AppColors.border),
      labelStyle: const TextStyle(fontWeight: FontWeight.w700),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(999)),
      showCheckmark: false,
    ),
  );
}

/// Lime pill button for highlighted actions.
final ButtonStyle accentButton = FilledButton.styleFrom(backgroundColor: AppColors.lime, foregroundColor: AppColors.ink, shape: const StadiumBorder());

/// Page transition used across the app: the incoming page glides in from the right while the page
/// underneath drifts back and recedes a touch, on a soft quartic curve both ways.
class SmoothPageTransitionsBuilder extends PageTransitionsBuilder {
  const SmoothPageTransitionsBuilder();

  @override
  Duration get transitionDuration => const Duration(milliseconds: 420);

  @override
  Duration get reverseTransitionDuration => const Duration(milliseconds: 340);

  @override
  Widget buildTransitions<T>(PageRoute<T> route, BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation, Widget child) {
    final incoming = CurvedAnimation(parent: animation, curve: Curves.easeOutQuart, reverseCurve: Curves.easeInQuart);
    final behind = CurvedAnimation(parent: secondaryAnimation, curve: Curves.easeOutQuart, reverseCurve: Curves.easeInQuart);
    // Transforms only (no page-wide fade), so the GPU never has to repaint whole pages while they move:
    // the new page slides in over the old one, which drifts back a little and shrinks a touch.
    return SlideTransition(
      position: Tween(begin: const Offset(1, 0), end: Offset.zero).animate(incoming),
      child: SlideTransition(
        position: Tween(begin: Offset.zero, end: const Offset(-0.25, 0)).animate(behind),
        child: ScaleTransition(scale: Tween(begin: 1.0, end: 0.97).animate(behind), child: child),
      ),
    );
  }
}

/// Smooth, springy scrolling with a soft bounce at the ends, on every list in the app.
class SmoothScrollBehavior extends MaterialScrollBehavior {
  const SmoothScrollBehavior();

  @override
  ScrollPhysics getScrollPhysics(BuildContext context) => const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics());

  // The bounce replaces Android's stretch/glow at the ends
  @override
  Widget buildOverscrollIndicator(BuildContext context, Widget child, ScrollableDetails details) => child;
}
