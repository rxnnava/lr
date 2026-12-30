import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Picks white or near-black text, whichever contrasts more with
/// [background] (bright accents like amber get dark text).
Color foregroundOn(Color background) {
  final l = background.computeLuminance();
  final onWhite = 1.05 / (l + 0.05);
  final onBlack = (l + 0.05) / 0.05;
  return onWhite >= onBlack ? Colors.white : const Color(0xFF111318);
}

@immutable
class LumenColors extends ThemeExtension<LumenColors> {
  final Color bg;
  final Color text;
  final Color subtext;
  final Color accent;
  final Color accent2;
  final Color glass;
  final Color glassStrong;
  final Color border;
  final Color danger;
  final Color success;
  final Brightness brightness;

  /// Pure Black theme: #000000 with pure white ink and no background glow.
  final bool pureBlack;

  /// Liquid Glass (Settings > Customisation). When false every glass surface
  /// is drawn as a flat, solid panel with no backdrop filter or refraction.
  final bool glassEnabled;

  const LumenColors({
    required this.bg,
    required this.text,
    required this.subtext,
    required this.accent,
    required this.accent2,
    required this.glass,
    required this.glassStrong,
    required this.border,
    required this.danger,
    required this.success,
    required this.brightness,
    this.pureBlack = false,
    this.glassEnabled = true,
  });

  bool get isDark => brightness == Brightness.dark;

  /// Foreground colour that stays legible on top of [accent].
  Color get onAccent => foregroundOn(accent);

  static const light = LumenColors(
    bg: Color(0xFFF6F6F8),
    text: Color(0xFF14151A),
    subtext: Color(0xFF6B6F7B),
    accent: Color(0xFF4F5BD5),
    accent2: Color(0xFF12A8B8),
    glass: Color(0xFFFFFFFF),
    glassStrong: Color(0xFFF0F1F5),
    border: Color(0xFFE4E5EB),
    danger: Color(0xFFD94A55),
    success: Color(0xFF1D9B63),
    brightness: Brightness.light,
  );

  // Dark mode is pure black (#000000) with quiet dark-grey surfaces.
  static const dark = LumenColors(
    bg: Color(0xFF000000),
    text: Color(0xFFF2F2F4),
    subtext: Color(0xFF8E8E96),
    accent: Color(0xFF8E8CFF),
    accent2: Color(0xFF4FD8E8),
    glass: Color(0xFF0D0D10),
    glassStrong: Color(0xFF151518),
    border: Color(0xFF232327),
    danger: Color(0xFFFF6B78),
    success: Color(0xFF4ADEA0),
    brightness: Brightness.dark,
  );

  // Pure Black: same geometry as dark, pure white ink, glow-free background.
  static const pure = LumenColors(
    bg: Color(0xFF000000),
    text: Color(0xFFFFFFFF),
    subtext: Color(0xFF9A9AA2),
    accent: Color(0xFF8E8CFF),
    accent2: Color(0xFF4FD8E8),
    glass: Color(0xFF0A0A0B),
    glassStrong: Color(0xFF151517),
    border: Color(0xFF26262A),
    danger: Color(0xFFFF6B78),
    success: Color(0xFF4ADEA0),
    brightness: Brightness.dark,
    pureBlack: true,
  );

  @override
  LumenColors copyWith({
    Color? bg,
    Color? text,
    Color? subtext,
    Color? accent,
    Color? accent2,
    Color? glass,
    Color? glassStrong,
    Color? border,
    Color? danger,
    Color? success,
    Brightness? brightness,
    bool? pureBlack,
    bool? glassEnabled,
  }) {
    return LumenColors(
      bg: bg ?? this.bg,
      text: text ?? this.text,
      subtext: subtext ?? this.subtext,
      accent: accent ?? this.accent,
      accent2: accent2 ?? this.accent2,
      glass: glass ?? this.glass,
      glassStrong: glassStrong ?? this.glassStrong,
      border: border ?? this.border,
      danger: danger ?? this.danger,
      success: success ?? this.success,
      brightness: brightness ?? this.brightness,
      pureBlack: pureBlack ?? this.pureBlack,
      glassEnabled: glassEnabled ?? this.glassEnabled,
    );
  }

  @override
  LumenColors lerp(covariant LumenColors? other, double t) {
    if (other == null) return this;
    return LumenColors(
      bg: Color.lerp(bg, other.bg, t)!,
      text: Color.lerp(text, other.text, t)!,
      subtext: Color.lerp(subtext, other.subtext, t)!,
      accent: Color.lerp(accent, other.accent, t)!,
      accent2: Color.lerp(accent2, other.accent2, t)!,
      glass: Color.lerp(glass, other.glass, t)!,
      glassStrong: Color.lerp(glassStrong, other.glassStrong, t)!,
      border: Color.lerp(border, other.border, t)!,
      danger: Color.lerp(danger, other.danger, t)!,
      success: Color.lerp(success, other.success, t)!,
      brightness: t < 0.5 ? brightness : other.brightness,
      pureBlack: t < 0.5 ? pureBlack : other.pureBlack,
      glassEnabled: t < 0.5 ? glassEnabled : other.glassEnabled,
    );
  }
}

extension LumenThemeX on BuildContext {
  LumenColors get lc => Theme.of(this).extension<LumenColors>() ?? LumenColors.light;
  TextTheme get tt => Theme.of(this).textTheme;
}

/// Accent colour choices offered in Settings › Appearance.
const List<Color> kAccentPresets = [
  Color(0xFF4F5BD5), // Indigo (default)
  Color(0xFF2F7BF6), // Blue
  Color(0xFF0E9F8A), // Teal
  Color(0xFF2E9E5B), // Green
  Color(0xFFD98A1F), // Amber
  Color(0xFFE0662B), // Orange
  Color(0xFFD6457F), // Pink
  Color(0xFF8B4FD8), // Purple
  Color(0xFFD94A55), // Red
  Color(0xFF5B6478), // Slate
];

const Color kDefaultLightAccent = Color(0xFF4F5BD5);
const Color kDefaultDarkAccent = Color(0xFF8E8CFF);

/// Resolves the accent used for [brightness]. Custom accents are lifted towards
/// white in dark mode so they keep enough contrast on pure black.
Color accentFor(Brightness brightness, Color? custom) {
  if (custom == null) return brightness == Brightness.dark ? kDefaultDarkAccent : kDefaultLightAccent;
  return brightness == Brightness.dark ? Color.lerp(custom, Colors.white, 0.36)! : custom;
}

ThemeData buildLumenTheme(Brightness brightness, {Color? accent, bool pureBlack = false, bool glass = true}) {
  final dark = brightness == Brightness.dark;
  final base = pureBlack && dark ? LumenColors.pure : (dark ? LumenColors.dark : LumenColors.light);
  final accent2 = accent == null
      ? base.accent2
      : Color.lerp(accent, dark ? const Color(0xFF4FD8E8) : const Color(0xFF12A8B8), 0.55)!;
  final c = base.copyWith(accent: accentFor(brightness, accent), accent2: accent2, glassEnabled: glass);
  final scheme = ColorScheme.fromSeed(
    seedColor: c.accent,
    brightness: brightness,
    surface: c.bg,
    primary: c.accent,
    secondary: c.accent2,
    error: c.danger,
  );
  final themeBase = ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: scheme,
    scaffoldBackgroundColor: Colors.transparent,
    canvasColor: Colors.transparent,
    splashFactory: InkRipple.splashFactory,
  );
  final sheet = dark ? const Color(0xFF0A0A0C) : Colors.white;
  final raised = dark ? const Color(0xFF141417) : Colors.white;
  return themeBase.copyWith(
    extensions: [c],
    // decoration: none guarantees no inherited underline can ever be painted.
    textTheme: themeBase.textTheme.apply(
      bodyColor: c.text,
      displayColor: c.text,
      decoration: TextDecoration.none,
      decorationColor: Colors.transparent,
    ),
    iconTheme: IconThemeData(color: c.text),
    dividerColor: c.border,
    appBarTheme: AppBarTheme(
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      foregroundColor: c.text,
      systemOverlayStyle: dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: sheet,
      surfaceTintColor: Colors.transparent,
      modalBackgroundColor: sheet,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(22))),
      showDragHandle: true,
      dragHandleColor: c.subtext.withValues(alpha: 0.35),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: raised,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: dark ? const Color(0xFF1C1C20) : const Color(0xFF1F2026),
      contentTextStyle: const TextStyle(color: Colors.white, fontSize: 14),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: c.glassStrong,
      hintStyle: TextStyle(color: c.subtext),
      labelStyle: TextStyle(color: c.subtext),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: c.border)),
      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: c.border)),
      focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: c.accent, width: 1.5)),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? Colors.white : c.subtext),
      trackColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? c.accent : c.glassStrong),
      trackOutlineColor: WidgetStatePropertyAll(c.border),
    ),
    sliderTheme: SliderThemeData(
      activeTrackColor: c.accent,
      inactiveTrackColor: c.glassStrong,
      thumbColor: c.accent,
      overlayColor: c.accent.withValues(alpha: 0.14),
      trackHeight: 4,
    ),
    chipTheme: ChipThemeData(
      backgroundColor: c.glass,
      selectedColor: c.accent.withValues(alpha: 0.22),
      side: BorderSide(color: c.border),
      labelStyle: TextStyle(color: c.text, fontWeight: FontWeight.w500),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: raised,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
    ),
  );
}

class ReaderPalette {
  final String id;
  final String name;
  final Color bg;
  final Color text;
  final Color muted;
  final Color accent;
  final bool dark;
  final bool system;

  const ReaderPalette({
    required this.id,
    required this.name,
    required this.bg,
    required this.text,
    required this.muted,
    required this.accent,
    this.dark = false,
    this.system = false,
  });
}

class ReaderPalettes {
  static const paper = ReaderPalette(
    id: 'paper', name: 'Paper', bg: Color(0xFFF8F3E9), text: Color(0xFF2A2520), muted: Color(0xFF786E62), accent: Color(0xFF4F5BD5),
  );
  static const sepia = ReaderPalette(
    id: 'sepia', name: 'Sepia', bg: Color(0xFFF0E0C4), text: Color(0xFF473621), muted: Color(0xFF856B4A), accent: Color(0xFF9A5B22),
  );
  static const softDark = ReaderPalette(
    id: 'softDark', name: 'Soft Dark', bg: Color(0xFF161618), text: Color(0xFFE6E6E4), muted: Color(0xFF9A9A96), accent: Color(0xFF9C9BFF), dark: true,
  );
  static const pureDark = ReaderPalette(
    id: 'pureDark', name: 'Pure Black', bg: Color(0xFF000000), text: Color(0xFFE6E6E6), muted: Color(0xFF8C8C8C), accent: Color(0xFFB9B8FF), dark: true,
  );
  static const midnight = ReaderPalette(
    id: 'midnight', name: 'Midnight', bg: Color(0xFF0C1524), text: Color(0xFFD9E4F7), muted: Color(0xFF8395B4), accent: Color(0xFF6BC7FF), dark: true,
  );
  static const auto = ReaderPalette(
    id: 'auto', name: 'Auto', bg: Color(0xFFF8F3E9), text: Color(0xFF2A2520), muted: Color(0xFF786E62), accent: Color(0xFF4F5BD5), system: true,
  );

  static const all = [auto, paper, sepia, softDark, pureDark, midnight];
  static const explicit = [paper, sepia, softDark, pureDark, midnight];

  /// Auto follows the app theme: Paper in light mode, Pure Black (#000) in dark mode.
  static ReaderPalette resolve(String id, Brightness appBrightness, {Color? customAccent}) {
    ReaderPalette p;
    if (id == 'auto' || id.isEmpty) {
      p = appBrightness == Brightness.dark ? pureDark : paper;
    } else {
      p = all.firstWhere((e) => e.id == id, orElse: () => appBrightness == Brightness.dark ? pureDark : paper);
    }
    if (customAccent == null) return p;
    return ReaderPalette(
      id: p.id,
      name: p.name,
      bg: p.bg,
      text: p.text,
      muted: p.muted,
      accent: accentFor(p.dark ? Brightness.dark : Brightness.light, customAccent),
      dark: p.dark,
      system: p.system,
    );
  }
}

const List<Color> kReaderSwatches = [
  Color(0xFFFFFFFF),
  Color(0xFFF3E9D2),
  Color(0xFF2A2520),
  Color(0xFF000000),
  Color(0xFF52627A),
];

const List<Color> kReaderDarkSwatches = [
  Color(0xFFE8E6E1),
  Color(0xFFFFFFFF),
  Color(0xFFD9E4F7),
  Color(0xFFB8C4D9),
  Color(0xFF8C8C8C),
];

/// Colour for text text-to-speech has already read aloud: pure white in dark
/// reader palettes, or the reader's ink colour on light paper / custom colours.
Color spokenTextColor(Color textColor, {required bool dark, bool custom = false}) =>
    dark && !custom ? Colors.white : textColor;

/// Opacity applied to text text-to-speech has not reached yet.
double unreadTextOpacity(bool dark) => dark ? 0.34 : 0.36;

/// Read-aloud shading for one paragraph.
class TtsShading {
  /// The whole paragraph has been read aloud.
  final bool read;

  /// The paragraph speech is on right now (or paused on).
  final bool partial;

  /// Characters at the start of a [partial] paragraph already spoken.
  final int spokenChars;

  const TtsShading({required this.read, required this.partial, required this.spokenChars});

  static const unread = TtsShading(read: false, partial: false, spokenChars: 0);
  static const readAll = TtsShading(read: true, partial: false, spokenChars: 0);
}

/// Shades paragraph [index] like Apple Books read-aloud: everything speech has
/// passed is read (white in dark palettes), the remainder is dimmed. The
/// paragraph right after [readUpTo] is partially read when [partialChars] >= 0.
TtsShading ttsShadingFor(int index, {required int readUpTo, required int partialChars}) {
  if (index <= readUpTo) return TtsShading.readAll;
  if (index == readUpTo + 1 && partialChars >= 0) {
    return TtsShading(read: false, partial: true, spokenChars: partialChars);
  }
  return TtsShading.unread;
}

FontWeight readerWeight(bool bold, {bool heading = false}) {
  if (bold) return heading ? FontWeight.w800 : FontWeight.w600;
  return heading ? FontWeight.w700 : FontWeight.w400;
}
