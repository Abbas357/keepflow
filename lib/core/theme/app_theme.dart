import 'package:flutter/cupertino.dart' show CupertinoPageTransitionsBuilder;
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';

class _Palette {
  final Color primary;
  final Color background;
  final Color surface;
  final Color text;
  final List<Color> greys;

  const _Palette({
    required this.primary,
    required this.background,
    required this.surface,
    required this.text,
    required this.greys,
  });
}

const _light = _Palette(
  primary: Color(0xFF006B3C),
  background: Color(0xFFF4F6F5),
  surface: Color(0xFFFFFFFF),
  text: Color(0xFF1A1A1A),
  greys: [
    Color(0xFFFAFAFA),
    Color(0xFFF5F5F5),
    Color(0xFFEEEEEE),
    Color(0xFFE0E0E0),
    Color(0xFFBDBDBD),
    Color(0xFF9E9E9E),
    Color(0xFF616161),
    Color(0xFF505050),
    Color(0xFF424242),
    Color(0xFF212121),
  ],
);

const _dark = _Palette(
  primary: Color(0xFF3DCB86),
  background: Color(0xFF0F1412),
  surface: Color(0xFF19201C),
  text: Color(0xFFE8ECEA),
  greys: [
    Color(0xFF1C2420),
    Color(0xFF212A25),
    Color(0xFF2B3530),
    Color(0xFF36413B),
    Color(0xFF56625C),
    Color(0xFF7F8A84),
    Color(0xFFA0AAA5),
    Color(0xFFB7C0BB),
    Color(0xFFD0D7D3),
    Color(0xFFE6EBE8),
  ],
);

/// One of the ten colours of a category tile (and, from Phase 2, of a note), as it looks in one theme.
class Swatch {
  final Color fill;
  final Color ink;

  const Swatch(this.fill, this.ink);
}

/// The ten colours, stored by these names. Each is quiet in light and in dark, and its ink stays readable on its fill.
class TileColors {
  TileColors._();

  static const names = ['fern', 'lagoon', 'harbor', 'iris', 'plum', 'berry', 'ember', 'amber', 'olive', 'pebble'];

  static const labels = {
    'fern': 'Fern',
    'lagoon': 'Lagoon',
    'harbor': 'Harbor',
    'iris': 'Iris',
    'plum': 'Plum',
    'berry': 'Berry',
    'ember': 'Ember',
    'amber': 'Amber',
    'olive': 'Olive',
    'pebble': 'Pebble',
  };

  /// What a name this version does not know shows, and what a new category starts with.
  static const fallback = 'fern';

  static const _light = {
    'fern': Swatch(Color(0xFFDDEFE3), Color(0xFF1E6B3F)),
    'lagoon': Swatch(Color(0xFFD5EDEC), Color(0xFF155F61)),
    'harbor': Swatch(Color(0xFFDCE6F4), Color(0xFF2A5891)),
    'iris': Swatch(Color(0xFFE5E2F6), Color(0xFF4B4398)),
    'plum': Swatch(Color(0xFFF1E0EF), Color(0xFF7E3474)),
    'berry': Swatch(Color(0xFFF8E0E3), Color(0xFF9B2F3E)),
    'ember': Swatch(Color(0xFFFAE4D5), Color(0xFF984511)),
    'amber': Swatch(Color(0xFFF6ECCB), Color(0xFF7D5A00)),
    'olive': Swatch(Color(0xFFE8EDD4), Color(0xFF55641A)),
    'pebble': Swatch(Color(0xFFE5E9E7), Color(0xFF4A5450)),
  };

  static const _dark = {
    'fern': Swatch(Color(0xFF1F3A2B), Color(0xFF8FD8AE)),
    'lagoon': Swatch(Color(0xFF173A3B), Color(0xFF86D2D1)),
    'harbor': Swatch(Color(0xFF1E2E45), Color(0xFF9EBFEA)),
    'iris': Swatch(Color(0xFF2A2846), Color(0xFFBAB3EE)),
    'plum': Swatch(Color(0xFF3A2337), Color(0xFFE2AAD9)),
    'berry': Swatch(Color(0xFF41232A), Color(0xFFEFA8B2)),
    'ember': Swatch(Color(0xFF42291C), Color(0xFFF0B68D)),
    'amber': Swatch(Color(0xFF3B321B), Color(0xFFE6CB7E)),
    'olive': Swatch(Color(0xFF2E3421), Color(0xFFC7D48C)),
    'pebble': Swatch(Color(0xFF2A302D), Color(0xFFBAC4BF)),
  };

  static String known(String? name) => _light.containsKey(name) ? name! : fallback;

  static Swatch of(String? name, {required bool dark}) => (dark ? _dark : _light)[known(name)]!;
}

@immutable
class Tone extends ThemeExtension<Tone> {
  final Color hairline;
  final Color muted;
  final Color canvas;
  final bool dark;

  const Tone({required this.hairline, required this.muted, required this.canvas, required this.dark});

  /// Red words on the page itself: [AppTheme.errorColor] is too dark for that in the dark theme.
  Color get late => dark ? AppTheme.errorOnDark : AppTheme.errorColor;

  /// Quiet words on a note of this colour, or on one with none. Any fainter and they are hard to read.
  Color soft(Swatch? s) => s == null ? muted : s.ink.withValues(alpha: dark ? 0.8 : 0.92);

  Swatch swatch(String? name) => TileColors.of(name, dark: dark);

  /// A match of a search, and the one the person is at: readable on every note colour.
  Swatch get mark =>
      dark ? const Swatch(Color(0xFF6A5410), Color(0xFFFFF3CF)) : const Swatch(Color(0xFFFFE27A), Color(0xFF2B2100));
  Swatch get markNow =>
      dark ? const Swatch(Color(0xFFFFC24D), Color(0xFF1E1600)) : const Swatch(Color(0xFFF59E0B), Color(0xFF1E1600));

  /// In History: words the note has got since a version, and words it has lost since.
  Swatch get added =>
      dark ? const Swatch(Color(0xFF1D4A34), Color(0xFFCDF5DD)) : const Swatch(Color(0xFFD8F3E2), Color(0xFF0A4A2B));
  Swatch get removed =>
      dark ? const Swatch(Color(0xFF5A2622), Color(0xFFFFDAD6)) : const Swatch(Color(0xFFFCE2DF), Color(0xFF8A1C13));

  @override
  Tone copyWith() => this;

  @override
  Tone lerp(ThemeExtension<Tone>? other, double t) {
    if (other is! Tone) return this;
    Color l(Color a, Color b) => Color.lerp(a, b, t)!;
    return Tone(
      hairline: l(hairline, other.hairline),
      muted: l(muted, other.muted),
      canvas: l(canvas, other.canvas),
      dark: t < 0.5 ? dark : other.dark,
    );
  }
}

extension ToneX on BuildContext {
  Tone get tone => Theme.of(this).extension<Tone>()!;
}

class AppTheme {
  AppTheme._();

  static const Color brandColor = Color(0xFF006B3C);
  static const Color secondaryColor = Color(0xFF6DBE45);
  static const Color accentColor = Color(0xFF8FE3B4);
  static const Color errorColor = Color(0xFFC62828);
  static const Color errorOnDark = Color(0xFFFF8A80);

  static const double radius = 12;

  static ThemeData get lightTheme => _theme(_light, Brightness.light);
  static ThemeData get darkTheme => _theme(_dark, Brightness.dark);

  static OutlineInputBorder _inputBorder(Color color, [double width = 1]) =>
      OutlineInputBorder(
        borderRadius: BorderRadius.circular(radius),
        borderSide: BorderSide(color: color, width: width),
      );

  static ThemeData _theme(_Palette p, Brightness brightness) {
    final g = p.greys;
    final text = p.text;
    final dark = brightness == Brightness.dark;
    final error = dark ? errorOnDark : errorColor;
    final onPrimary = dark ? const Color(0xFF06150D) : Colors.white;

    // A style that takes the place of a default one loses its font: titles and buttons get the one of all other text.
    final font = Typography.material2021(platform: defaultTargetPlatform).black.bodyMedium!.fontFamily;

    final tone = Tone(hairline: g[2], muted: g[6], canvas: p.background, dark: dark);

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      primaryColor: p.primary,
      scaffoldBackgroundColor: p.background,
      canvasColor: p.surface,
      splashFactory: InkRipple.splashFactory,
      extensions: [tone],
      colorScheme:
          ColorScheme.fromSeed(
            seedColor: _light.primary,
            brightness: brightness,
          ).copyWith(
            primary: p.primary,
            onPrimary: onPrimary,
            secondary: secondaryColor,
            surface: p.surface,
            onSurface: text,
            onSurfaceVariant: g[6],
            outline: g[3],
            outlineVariant: g[2],
            surfaceContainerLowest: p.surface,
            surfaceContainerLow: p.surface,
            surfaceContainer: p.surface,
            surfaceContainerHigh: g[1],
            surfaceContainerHighest: g[1],
            error: error,
            onError: dark ? const Color(0xFF2A0705) : Colors.white,
          ),

      appBarTheme: AppBarTheme(
        backgroundColor: p.background,
        foregroundColor: text,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: TextStyle(
          fontFamily: font,
          fontWeight: FontWeight.w600,
          fontSize: 18,
          color: text,
        ),
        iconTheme: IconThemeData(color: text, size: 24),
        actionsIconTheme: IconThemeData(color: text, size: 24),
      ),

      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: p.primary,
          foregroundColor: onPrimary,
          disabledBackgroundColor: g[2],
          disabledForegroundColor: g[5],
          minimumSize: const Size(64, 52),
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(radius),
          ),
          textStyle: TextStyle(fontFamily: font, fontSize: 16, fontWeight: FontWeight.w600),
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: p.primary,
          foregroundColor: onPrimary,
          disabledBackgroundColor: g[2],
          disabledForegroundColor: g[5],
          minimumSize: const Size(64, 52),
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(radius),
          ),
          textStyle: TextStyle(fontFamily: font, fontSize: 16, fontWeight: FontWeight.w600),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: p.primary,
          disabledForegroundColor: g[4],
          textStyle: TextStyle(fontFamily: font, fontSize: 15, fontWeight: FontWeight.w600),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(radius),
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: p.primary,
          disabledForegroundColor: g[4],
          side: BorderSide(color: g[3]),
          minimumSize: const Size(64, 52),
          textStyle: TextStyle(fontFamily: font, fontSize: 16, fontWeight: FontWeight.w600),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(radius),
          ),
        ),
      ),

      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: p.primary,
        foregroundColor: onPrimary,
        elevation: 0,
        highlightElevation: 0,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),

      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: p.surface,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 18,
        ),
        border: _inputBorder(g[3]),
        enabledBorder: _inputBorder(g[3]),
        focusedBorder: _inputBorder(p.primary, 1.5),
        errorBorder: _inputBorder(error),
        focusedErrorBorder: _inputBorder(error, 1.5),
        disabledBorder: _inputBorder(g[2]),
        labelStyle: TextStyle(color: g[6]),
        hintStyle: TextStyle(color: g[6], fontSize: 15),
        errorStyle: TextStyle(color: error),
        errorMaxLines: 4,
        helperMaxLines: 4,
        prefixIconColor: WidgetStateColor.resolveWith(
          (states) => states.contains(WidgetState.focused) ? p.primary : g[6],
        ),
        suffixIconColor: p.primary,
      ),

      snackBarTheme: SnackBarThemeData(
        backgroundColor: dark
            ? const Color(0xFF2C3631)
            : const Color(0xFF212121),
        actionTextColor: accentColor,
        contentTextStyle: TextStyle(fontFamily: font, color: Colors.white),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(radius),
        ),
        elevation: 0,
        behavior: SnackBarBehavior.floating,
        width: 420,
      ),

      chipTheme: ChipThemeData(
        backgroundColor: p.surface,
        selectedColor: p.primary.withValues(alpha: 0.14),
        side: BorderSide(color: g[3]),
        labelStyle: TextStyle(
          fontFamily: font,
          fontSize: 14,
          color: text,
          fontWeight: FontWeight.w500,
        ),
        shape: const StadiumBorder(),
        showCheckmark: false,
      ),

      dividerTheme: DividerThemeData(color: g[2], thickness: 1, space: 1),

      cardTheme: CardThemeData(
        color: p.surface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: g[2]),
        ),
      ),

      dialogTheme: DialogThemeData(
        backgroundColor: p.surface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      ),

      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: p.surface,
        surfaceTintColor: Colors.transparent,
        showDragHandle: true,
        constraints: const BoxConstraints(maxWidth: 640),
      ),

      popupMenuTheme: PopupMenuThemeData(
        color: p.surface,
        surfaceTintColor: Colors.transparent,
        elevation: 3,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(radius),
        ),
      ),

      drawerTheme: DrawerThemeData(
        backgroundColor: p.surface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.only(
            topRight: Radius.circular(24),
            bottomRight: Radius.circular(24),
          ),
        ),
      ),

      navigationDrawerTheme: NavigationDrawerThemeData(
        backgroundColor: p.surface,
        surfaceTintColor: Colors.transparent,
        indicatorColor: p.primary.withValues(alpha: 0.12),
        labelTextStyle: WidgetStateProperty.resolveWith(
          (states) => TextStyle(
            fontFamily: font,
            fontSize: 14,
            fontWeight: states.contains(WidgetState.selected)
                ? FontWeight.w600
                : FontWeight.w500,
            color: states.contains(WidgetState.selected) ? p.primary : g[7],
          ),
        ),
        iconTheme: WidgetStateProperty.resolveWith(
          (states) => IconThemeData(
            color: states.contains(WidgetState.selected) ? p.primary : g[7],
          ),
        ),
      ),

      listTileTheme: ListTileThemeData(
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
        iconColor: g[7],
        textColor: text,
        subtitleTextStyle: TextStyle(fontFamily: font, fontSize: 13, color: g[6]),
      ),

      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: p.primary,
        linearTrackColor: g[2],
        circularTrackColor: g[2],
      ),

      segmentedButtonTheme: SegmentedButtonThemeData(
        style: SegmentedButton.styleFrom(
          selectedBackgroundColor: p.primary.withValues(alpha: 0.14),
          selectedForegroundColor: p.primary,
          foregroundColor: g[7],
          side: BorderSide(color: g[3]),
        ),
      ),

      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith(
          (states) =>
              states.contains(WidgetState.selected) ? Colors.white : g[5],
        ),
        trackColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected) ? p.primary : g[2],
        ),
        trackOutlineColor: WidgetStateProperty.all(Colors.transparent),
      ),

      radioTheme: RadioThemeData(
        fillColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected) ? p.primary : g[6],
        ),
      ),

      checkboxTheme: CheckboxThemeData(
        fillColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? p.primary
              : Colors.transparent,
        ),
        checkColor: WidgetStateProperty.all(onPrimary),
        side: BorderSide(color: g[6], width: 1.5),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
      ),

      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.android: ZoomPageTransitionsBuilder(),
          TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
        },
      ),

      textSelectionTheme: TextSelectionThemeData(
        cursorColor: p.primary,
        selectionColor: p.primary.withValues(alpha: 0.25),
        selectionHandleColor: p.primary,
      ),

      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: dark ? const Color(0xFF2C3631) : const Color(0xFF212121),
          borderRadius: BorderRadius.circular(8),
        ),
        textStyle: TextStyle(fontFamily: font, color: Colors.white, fontSize: 12),
      ),

      textTheme: TextTheme(
        displaySmall: TextStyle(
          fontSize: 28,
          fontWeight: FontWeight.w700,
          color: text,
        ),
        headlineMedium: TextStyle(
          fontSize: 24,
          fontWeight: FontWeight.w700,
          color: text,
        ),
        headlineSmall: TextStyle(
          fontSize: 20,
          fontWeight: FontWeight.w700,
          color: text,
        ),
        titleLarge: TextStyle(
          fontSize: 18,
          fontWeight: FontWeight.w600,
          color: text,
        ),
        titleMedium: TextStyle(
          fontSize: 16,
          fontWeight: FontWeight.w600,
          color: text,
        ),
        titleSmall: TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w600,
          color: text,
        ),
        bodyLarge: TextStyle(fontSize: 16, color: text),
        bodyMedium: TextStyle(fontSize: 14, color: text),
        bodySmall: TextStyle(fontSize: 12, color: g[6]),
        labelLarge: TextStyle(
          fontSize: 15,
          fontWeight: FontWeight.w600,
          color: text,
        ),
        labelMedium: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w500,
          color: g[6],
        ),
        labelSmall: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w500,
          color: g[6],
        ),
      ),
    );
  }
}
