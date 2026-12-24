import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

const brandBlue = Color(0xFF2231E6);
const _brandPeach = Color(0xFFFF8A65);

const _softPeach = Color(0xFFFFB59E);

/// Tek bir yerde değil, birkaç parçada geçen ve Material'in rollerinde
/// karşılığı olmayan renkler.
extension LftColors on ColorScheme {
  bool get _dark => brightness == Brightness.dark;

  /// Logonun sağ yarısı; açık zeminde biraz daha doygun.
  Color get peach => _dark ? _softPeach : _brandPeach;

  /// Pencereler ve alttan açılan listeler. Açık temada sayfayla aynıdır; daha
  /// koyusu kirli durur.
  Color get modal => _dark ? surfaceContainerHigh : surfaceContainer;

  // Büyük mavi kart: üstündeki ikincil düğmeler, içindeki alan, çubuğun izi.
  Color get onCardButton => _dark ? const Color(0xFF4E5AEB) : surfaceBright;
  Color get onCardButtonText => _dark ? Colors.white : onSurface;
  Color get cardInset => _dark ? const Color(0xFF1823A6) : surfaceBright;
  Color get cardInsetText => _dark ? Colors.white : onSurface;
  Color get cardInsetMuted =>
      _dark ? const Color(0xFFBEC2FF) : onSurfaceVariant;
  Color get cardTrack =>
      _dark ? const Color(0xFF606BED) : const Color(0xFFC0C3FA);

  // Link kartı. Koyu temada turuncu zemin kahverengiye döner.
  Color get linkCard => _dark ? surfaceBright : tertiaryContainer;
  Color get linkTitle => _dark ? _softPeach : onTertiaryContainer;
  Color get linkText => _dark ? onSurfaceVariant : onTertiaryContainer;
  Color get linkButton => _dark ? _softPeach : primary;
  Color get onLinkButton => _dark ? onTertiary : onPrimary;

  /// Alınan dosyaların dairesi.
  (Color, Color) get received =>
      _dark ? (tertiary, onTertiary) : (tertiaryContainer, onTertiaryContainer);

  /// Hata dairesi. Açık temada soluk kırmızı, alınanların turuncusuna karışır.
  (Color, Color) get failure =>
      _dark ? (errorContainer, onErrorContainer) : (error, onError);
}

/// Hareketlerin süreleri. Sistemde animasyonlar kapalıysa hepsi sıfırdır.
abstract final class Motion {
  static const short = Duration(milliseconds: 200);
  static const medium = Duration(milliseconds: 300);
  static const long = Duration(milliseconds: 400);

  static const Curve enter = Easing.emphasizedDecelerate;
  static const Curve leave = Easing.emphasizedAccelerate;

  static Duration of(BuildContext context, Duration duration) =>
      MediaQuery.disableAnimationsOf(context) ? Duration.zero : duration;
}

/// Android'in üst ve alt çubukları: zeminleri saydam, simgeleri temaya uygun.
SystemUiOverlayStyle systemBars(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  return (dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark)
      .copyWith(
        statusBarColor: Colors.transparent,
        systemNavigationBarColor: Colors.transparent,
        systemNavigationBarDividerColor: Colors.transparent,
        systemNavigationBarIconBrightness: dark
            ? Brightness.light
            : Brightness.dark,
        systemNavigationBarContrastEnforced: false,
      );
}

ThemeData lftTheme(Brightness brightness) {
  final peach = ColorScheme.fromSeed(
    seedColor: _brandPeach,
    brightness: brightness,
  );
  final dark = brightness == Brightness.dark;
  var scheme =
      ColorScheme.fromSeed(
        seedColor: brandBlue,
        brightness: brightness,
        dynamicSchemeVariant: DynamicSchemeVariant.vibrant,
      ).copyWith(
        tertiary: peach.primary,
        onTertiary: peach.onPrimary,
        tertiaryContainer: peach.primaryContainer,
        onTertiaryContainer: peach.onPrimaryContainer,
        // Üretilen mavi, ikondakinden farklı ve fazla çiğ.
        primary: dark ? null : brandBlue,
        primaryContainer: dark ? brandBlue : null,
        onPrimaryContainer: dark ? null : brandBlue,
        // Üretilen ikincil renk mora kaçar.
        secondaryContainer: dark
            ? const Color(0xFF424465)
            : const Color(0xFFDADCF3),
      );
  scheme = scheme.copyWith(onSecondaryContainer: scheme.onSurface);

  // Başlıklar kalın ve yuvarlak uçlu, metin sade.
  TextStyle? title(TextStyle? style, double weight, {double? height}) =>
      style?.copyWith(
        fontWeight: FontWeight.w700,
        height: height,
        letterSpacing: 0,
        fontVariations: [
          FontVariation('wght', weight),
          const FontVariation('ROND', 100),
        ],
      );
  TextStyle? body(TextStyle? style, double weight) => style?.copyWith(
    letterSpacing: 0,
    fontVariations: [FontVariation('wght', weight)],
  );

  final base = ThemeData(
    colorScheme: scheme,
    fontFamily: 'GoogleSansFlex',
  ).textTheme;
  final text = base.copyWith(
    displaySmall: title(base.displaySmall, 700, height: 1.1),
    headlineMedium: title(base.headlineMedium, 700, height: 1.15),
    headlineSmall: title(base.headlineSmall, 680, height: 1.2),
    titleLarge: title(base.titleLarge, 660),
    titleMedium: title(base.titleMedium, 620),
    titleSmall: title(base.titleSmall, 620),
    bodyLarge: body(base.bodyLarge, 430),
    bodyMedium: body(base.bodyMedium, 430),
    bodySmall: body(base.bodySmall, 450),
    labelLarge: title(base.labelLarge, 620),
    labelMedium: title(base.labelMedium, 600),
  );

  // Basılınca hap biçimi köşeli hale gelir.
  final button = ButtonStyle(
    minimumSize: const WidgetStatePropertyAll(Size(64, 52)),
    padding: const WidgetStatePropertyAll(
      EdgeInsets.symmetric(horizontal: 22, vertical: 14),
    ),
    textStyle: WidgetStatePropertyAll(text.labelLarge?.copyWith(fontSize: 15)),
    animationDuration: Motion.short,
    // Klavyeyle gezerken hangi düğmede olunduğu renkten anlaşılmıyor.
    side: WidgetStateProperty.resolveWith(
      (states) => states.contains(WidgetState.focused)
          ? BorderSide(
              color: scheme.onSurface,
              width: 2,
              strokeAlign: BorderSide.strokeAlignOutside,
            )
          : null,
    ),
    shape: WidgetStateProperty.resolveWith(
      (states) => RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(
          states.contains(WidgetState.pressed) ? 14 : 26,
        ),
      ),
    ),
  );

  return ThemeData(
    colorScheme: scheme,
    fontFamily: 'GoogleSansFlex',
    textTheme: text,
    scaffoldBackgroundColor: scheme.surfaceContainer,
    appBarTheme: AppBarThemeData(
      backgroundColor: scheme.surfaceContainer,
      scrolledUnderElevation: 0,
      systemOverlayStyle: systemBars(brightness),
      centerTitle: false,
      toolbarHeight: 64,
      titleTextStyle: text.headlineMedium?.copyWith(
        color: scheme.onSurface,
        fontSize: 28,
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(style: button),
    textButtonTheme: TextButtonThemeData(
      style: ButtonStyle(
        minimumSize: const WidgetStatePropertyAll(Size(48, 48)),
        textStyle: WidgetStatePropertyAll(
          text.labelLarge?.copyWith(fontSize: 15),
        ),
      ),
    ),
    iconButtonTheme: const IconButtonThemeData(
      style: ButtonStyle(minimumSize: WidgetStatePropertyAll(Size(48, 48))),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: scheme.modal,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(36)),
      titleTextStyle: text.headlineSmall?.copyWith(
        color: scheme.onSurface,
        fontSize: 24,
      ),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: scheme.modal,
      showDragHandle: true,
      constraints: const BoxConstraints(maxWidth: 520),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(36)),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: scheme.surfaceBright,
      contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(20),
        borderSide: BorderSide.none,
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(20),
        borderSide: BorderSide(color: scheme.primary, width: 2),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(20),
        borderSide: BorderSide(color: scheme.error, width: 2),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(20),
        borderSide: BorderSide(color: scheme.error, width: 2),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      contentTextStyle: text.bodyMedium?.copyWith(
        color: scheme.onInverseSurface,
        fontSize: 15,
      ),
    ),
  );
}
