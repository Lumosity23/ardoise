import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:saber/components/theming/saber_theme.dart';

/// Ardoise's look: slate and paper, one ink colour, thin lines, no shadows.
///
/// The colours match the web board (`ardoise/web/style.css`).
abstract class ArdoiseTheme {
  static const ink = Color(0xFF2B45C4);
  static const inkOnSlate = Color(0xFFA9B6FF);

  /// A page in the dark: slate rather than black.
  static const slatePaper = Color(0xFF1A1D22);

  /// What the tools are made of, by day and by night: they are the slate, the
  /// sheet is the paper.
  static const slate = Color(0xFF262B33);
  static const chalk = Color(0xFFF3F4F1);
  static const dimChalk = Color(0xFFAEB6C1);

  /// Chalk on slate. What is chosen is written the other way round.
  static const slateColors = ColorScheme(
    brightness: .dark,
    primary: chalk,
    onPrimary: slate,
    primaryContainer: chalk,
    onPrimaryContainer: slate,
    secondary: Color(0xFFD5DAE0),
    onSecondary: slate,
    secondaryContainer: chalk,
    onSecondaryContainer: slate,
    tertiary: Color(0xFFCBA8F0),
    onTertiary: Color(0xFF34174F),
    error: Color(0xFFFFB4AB),
    onError: Color(0xFF3B0A0A),
    surface: slate,
    onSurface: Color(0xFFD5DAE0),
    onSurfaceVariant: dimChalk,
    surfaceContainerLowest: Color(0xFF20242B),
    surfaceContainerLow: slate,
    surfaceContainer: slate,
    surfaceContainerHigh: Color(0xFF39414C),
    surfaceContainerHighest: Color(0xFF39414C),
    outline: Color(0xFF7C838D),
    outlineVariant: Color(0xFF4A535F),
    surfaceTint: Color(0x00FFFFFF),
  );

  static final _slateThemes = <TargetPlatform, ThemeData>{};

  /// The theme of what is drawn on the slate.
  static ThemeData slateTheme(TargetPlatform platform) =>
      _slateThemes[platform] ??= _build(slateColors, platform);

  /// The clock and the battery of the phone, readable over a page of this
  /// [brightness]. A page says it again when its top has another colour: what
  /// the last page asked for would stay otherwise.
  static SystemUiOverlayStyle systemBar(Brightness brightness) =>
      SystemUiOverlayStyle(
        statusBarColor: const Color(0x00000000),
        statusBarBrightness: brightness,
        statusBarIconBrightness: brightness == .dark ? .light : .dark,
      );

  /// The height of the title at the top of the home pages.
  static const headerHeight = 124.0;

  static const _light = ColorScheme(
    brightness: .light,
    primary: ink,
    onPrimary: Color(0xFFFFFFFF),
    primaryContainer: Color(0xFFE7EBFC),
    onPrimaryContainer: Color(0xFF1C2F8F),
    secondary: Color(0xFF565C65),
    onSecondary: Color(0xFFFFFFFF),
    secondaryContainer: Color(0xFFE7EBFC),
    onSecondaryContainer: Color(0xFF1C2F8F),
    tertiary: Color(0xFF8046C4),
    onTertiary: Color(0xFFFFFFFF),
    tertiaryContainer: Color(0xFFF1E8FA),
    onTertiaryContainer: Color(0xFF532A85),
    error: Color(0xFFB91C1C),
    onError: Color(0xFFFFFFFF),
    errorContainer: Color(0xFFFBE9E7),
    onErrorContainer: Color(0xFF7A1212),
    surface: Color(0xFFFBFBFA),
    onSurface: Color(0xFF1F2227),
    onSurfaceVariant: Color(0xFF5F656E),
    surfaceDim: Color(0xFFECEDEE),
    surfaceBright: Color(0xFFFFFFFF),
    surfaceContainerLowest: Color(0xFFFFFFFF),
    surfaceContainerLow: Color(0xFFFFFFFF),
    surfaceContainer: Color(0xFFFFFFFF),
    surfaceContainerHigh: Color(0xFFF4F4F4),
    surfaceContainerHighest: Color(0xFFECEDEE),
    outline: Color(0xFF8A9099),
    outlineVariant: Color(0xFFE3E4E6),
    inverseSurface: Color(0xFF23272C),
    onInverseSurface: Color(0xFFF1F1F0),
    inversePrimary: inkOnSlate,
    surfaceTint: Color(0x00FFFFFF),
  );

  static const _dark = ColorScheme(
    brightness: .dark,
    primary: inkOnSlate,
    onPrimary: Color(0xFF14204F),
    primaryContainer: Color(0xFF2A3154),
    onPrimaryContainer: Color(0xFFD9DFFF),
    secondary: Color(0xFFA6ACB5),
    onSecondary: Color(0xFF1B1E23),
    secondaryContainer: Color(0xFF2A3154),
    onSecondaryContainer: Color(0xFFD9DFFF),
    tertiary: Color(0xFFCBA8F0),
    onTertiary: Color(0xFF34174F),
    tertiaryContainer: Color(0xFF3F2A57),
    onTertiaryContainer: Color(0xFFEBDCFA),
    error: Color(0xFFF87171),
    onError: Color(0xFF3B0A0A),
    errorContainer: Color(0xFF4A1D1D),
    onErrorContainer: Color(0xFFFBD5D5),
    surface: Color(0xFF14161A),
    onSurface: Color(0xFFECEDEE),
    onSurfaceVariant: Color(0xFFA2A8B1),
    surfaceDim: Color(0xFF0F1114),
    surfaceBright: Color(0xFF2B2F36),
    surfaceContainerLowest: Color(0xFF0F1114),
    surfaceContainerLow: Color(0xFF191C20),
    surfaceContainer: Color(0xFF1C1F24),
    surfaceContainerHigh: Color(0xFF23272D),
    surfaceContainerHighest: Color(0xFF2B2F36),
    outline: Color(0xFF7C838D),
    outlineVariant: Color(0xFF2D3138),
    inverseSurface: Color(0xFFECEDEE),
    onInverseSurface: Color(0xFF1F2227),
    inversePrimary: ink,
    surfaceTint: Color(0x00FFFFFF),
  );

  /// [accent] replaces the ink colour if the user chose their own.
  static ColorScheme colors(Brightness brightness, [Color? accent]) {
    final base = brightness == .light ? _light : _dark;
    if (accent == null) return base;
    final own = ColorScheme.fromSeed(seedColor: accent, brightness: brightness);
    return base.copyWith(
      primary: own.primary,
      onPrimary: own.onPrimary,
      primaryContainer: own.primaryContainer,
      onPrimaryContainer: own.onPrimaryContainer,
      secondaryContainer: own.primaryContainer,
      onSecondaryContainer: own.onPrimaryContainer,
      inversePrimary: own.inversePrimary,
    );
  }

  static ThemeData of(
    Brightness brightness,
    TargetPlatform platform, [
    Color? accent,
  ]) => _build(ArdoiseTheme.colors(brightness, accent), platform);

  static ThemeData _build(ColorScheme colors, TargetPlatform platform) {
    final base = SaberTheme.createTheme(colors, platform);
    final text = base.textTheme.copyWith(
      headlineMedium: base.textTheme.headlineMedium?.copyWith(
        fontWeight: .w600,
      ),
      titleLarge: base.textTheme.titleLarge?.copyWith(fontWeight: .w600),
      titleMedium: base.textTheme.titleMedium?.copyWith(fontWeight: .w600),
    );
    const radius = BorderRadius.all(.circular(12));
    const buttonShape = RoundedRectangleBorder(borderRadius: radius);
    const minimumSize = Size(64, 48);

    return base.copyWith(
      colorScheme: colors,
      textTheme: text,
      scaffoldBackgroundColor: colors.surface,
      canvasColor: colors.surface,
      cardColor: colors.surfaceContainer,
      dividerColor: colors.outlineVariant,
      splashFactory: InkSparkle.splashFactory,
      appBarTheme: AppBarThemeData(
        centerTitle: false,
        elevation: 0,
        scrolledUnderElevation: 0,
        backgroundColor: colors.surface,
        foregroundColor: colors.onSurface,
        titleTextStyle: text.titleLarge?.copyWith(color: colors.onSurface),
      ),
      cardTheme: base.cardTheme.copyWith(color: colors.surfaceContainer),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          shape: buttonShape,
          minimumSize: minimumSize,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          shape: buttonShape,
          minimumSize: minimumSize,
          side: BorderSide(color: colors.outlineVariant),
        ),
      ),
      inputDecorationTheme: InputDecorationThemeData(
        filled: true,
        fillColor: colors.surfaceContainerHigh,
        border: const OutlineInputBorder(
          borderRadius: radius,
          borderSide: .none,
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: colors.surfaceContainer,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: const .all(.circular(20)),
          side: BorderSide(color: colors.outlineVariant),
        ),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: colors.surfaceContainer,
        elevation: 0,
        shape: const RoundedRectangleBorder(
          borderRadius: .vertical(top: .circular(20)),
        ),
      ),
      snackBarTheme: const SnackBarThemeData(
        behavior: .floating,
        elevation: 0,
        shape: buttonShape,
      ),
    );
  }
}
