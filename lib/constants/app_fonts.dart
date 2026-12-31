import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

/// Offline bundled Tamil fallback font registered in `pubspec.yaml`.
///
/// Using this fallback alongside Latin primary fonts (Inter / Roboto Mono)
/// ensures mixed English + Tamil names such as `"Parotta பரோட்டா"` render
/// reliably on Android, Windows, iOS, and Web — even without internet access
/// or system Tamil fonts.
const String kTamilFontFamily = 'NotoSansTamil';
const List<String> kTamilFontFallback = [kTamilFontFamily];

/// Ensures any [TextTheme] carries [kTamilFontFallback] on every text role.
TextTheme withTamilFallback(TextTheme theme) {
  TextStyle? apply(TextStyle? style) =>
      style?.copyWith(fontFamilyFallback: kTamilFontFallback);

  return theme.copyWith(
    displayLarge: apply(theme.displayLarge),
    displayMedium: apply(theme.displayMedium),
    displaySmall: apply(theme.displaySmall),
    headlineLarge: apply(theme.headlineLarge),
    headlineMedium: apply(theme.headlineMedium),
    headlineSmall: apply(theme.headlineSmall),
    titleLarge: apply(theme.titleLarge),
    titleMedium: apply(theme.titleMedium),
    titleSmall: apply(theme.titleSmall),
    bodyLarge: apply(theme.bodyLarge),
    bodyMedium: apply(theme.bodyMedium),
    bodySmall: apply(theme.bodySmall),
    labelLarge: apply(theme.labelLarge),
    labelMedium: apply(theme.labelMedium),
    labelSmall: apply(theme.labelSmall),
  );
}

/// Drop-in wrapper around [GoogleFonts.inter] that always includes
/// [kTamilFontFallback] so mixed English + Tamil text renders offline.
TextStyle appTextStyle({
  TextStyle? textStyle,
  Color? color,
  Color? backgroundColor,
  double? fontSize,
  FontWeight? fontWeight,
  FontStyle? fontStyle,
  double? letterSpacing,
  double? wordSpacing,
  TextBaseline? textBaseline,
  double? height,
  TextDecoration? decoration,
  Color? decorationColor,
  TextDecorationStyle? decorationStyle,
  double? decorationThickness,
  List<Shadow>? shadows,
}) {
  return GoogleFonts.inter(
    textStyle: (textStyle ?? const TextStyle()).copyWith(
      fontFamilyFallback: kTamilFontFallback,
    ),
    color: color,
    backgroundColor: backgroundColor,
    fontSize: fontSize,
    fontWeight: fontWeight,
    fontStyle: fontStyle,
    letterSpacing: letterSpacing,
    wordSpacing: wordSpacing,
    textBaseline: textBaseline,
    height: height,
    decoration: decoration,
    decorationColor: decorationColor,
    decorationStyle: decorationStyle,
    decorationThickness: decorationThickness,
    shadows: shadows,
  ).copyWith(fontFamilyFallback: kTamilFontFallback);
}
