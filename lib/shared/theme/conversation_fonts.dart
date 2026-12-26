import 'package:flutter/foundation.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;

import 'chat_appearance.dart';

/// The bundled families, as ConversationFontLoader registers them.
const robotoFlexFamily = 'Roboto Flex';
const monaspaceNeonFamily = 'Monaspace Neon NF';

/// The font of the text of messages (#714). The names are stored.
enum ConversationTextFont {
  /// Bundled and variable: its optical size follows the size of the text.
  robotoFlex,

  /// What the platform gives the theme's own family.
  system;

  /// The bundled family it needs, or null.
  String? get bundled => this == robotoFlex ? robotoFlexFamily : null;

  static ConversationTextFont of(BuildContext context) =>
      ChatAppearance.maybeOf(context)?.textFont ?? system;
}

/// The font of code in the conversation (#714). The names are stored.
enum ConversationCodeFont {
  /// Bundled, with the Nerd Fonts icons.
  monaspaceNeon,

  /// The platform's own monospace.
  system;

  /// The bundled family it needs, or null.
  String? get bundled => this == monaspaceNeon ? monaspaceNeonFamily : null;

  static ConversationCodeFont of(BuildContext context) =>
      ChatAppearance.maybeOf(context)?.codeFont ?? system;

  /// [style] in this font: the one place that names the conversation's code
  /// family.
  TextStyle apply(TextStyle style) => switch (this) {
    monaspaceNeon => style.copyWith(
      fontFamily: monaspaceNeonFamily,
      fontFamilyFallback: const ['monospace'],
      // Its `liga` joins `!=`, `//` and others into one glyph; code shows
      // the characters it has.
      fontFeatures: const [FontFeature.disable('liga')],
    ),
    system => style.copyWith(fontFamily: 'monospace'),
  };
}

/// [style] in the code font the user chose for the conversation.
TextStyle conversationCodeStyle(BuildContext context, TextStyle? style) =>
    ConversationCodeFont.of(context).apply(style ?? const TextStyle());

/// [style] in the text font the user chose for the conversation, as drawn at
/// [context], whose text scale gives its optical size.
TextStyle conversationTextStyle(BuildContext context, TextStyle style) =>
    switch (ConversationTextFont.of(context)) {
      ConversationTextFont.robotoFlex => _optical(
        style.copyWith(fontFamily: robotoFlexFamily),
        MediaQuery.textScalerOf(context),
      ),
      ConversationTextFont.system => style,
    };

/// [style] with its optical size, if it has one, matched to its font size:
/// for a size changed after [conversationTextStyle].
TextStyle withOpticalSize(BuildContext context, TextStyle style) =>
    style.fontVariations?.any((v) => v.axis == 'opsz') ?? false
    ? _optical(style, MediaQuery.textScalerOf(context))
    : style;

/// Flutter applies the weight axis from the font weight, but never the
/// optical size (checked on 3.50.1).
TextStyle _optical(TextStyle style, TextScaler scaler) => style.copyWith(
  fontVariations: [
    // The range of Roboto Flex's axis.
    FontVariation.opticalSize(
      scaler.scale(style.fontSize ?? 14).clamp(8.0, 144.0),
    ),
  ],
);

/// The theme's text styles with those of a message in the chosen text font;
/// labels of controls keep the interface's.
TextTheme conversationTextTheme(BuildContext context) {
  final text = Theme.of(context).textTheme;
  TextStyle? font(TextStyle? style) =>
      style == null ? null : conversationTextStyle(context, style);
  return text.copyWith(
    headlineSmall: font(text.headlineSmall),
    titleLarge: font(text.titleLarge),
    titleMedium: font(text.titleMedium),
    bodyLarge: font(text.bodyLarge),
    bodyMedium: font(text.bodyMedium),
    bodySmall: font(text.bodySmall),
  );
}

/// Gives a message below [conversationTextTheme].
class ConversationFonts extends StatelessWidget {
  const ConversationFonts({super.key, required this.child});

  final Widget child;

  /// Whether [context] is inside a message, for what it opens elsewhere.
  static bool above(BuildContext context) =>
      context.findAncestorWidgetOfExactType<ConversationFonts>() != null;

  @override
  Widget build(BuildContext context) => Theme(
    data: Theme.of(context).copyWith(textTheme: conversationTextTheme(context)),
    child: child,
  );
}

/// Tells Flutter's license registry the terms of the bundled fonts, which
/// travel with the app as assets.
void registerFontLicenses() => LicenseRegistry.addLicense(() async* {
  for (final (font, folder) in const [
    (robotoFlexFamily, 'roboto_flex'),
    (monaspaceNeonFamily, 'monaspace_neon'),
  ]) {
    yield LicenseEntryWithLineBreaks([
      font,
    ], await rootBundle.loadString('assets/fonts/$folder/OFL.txt'));
  }
});
