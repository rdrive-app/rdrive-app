import 'package:flutter/widgets.dart' as widgets;

import '../l10n/rdrive_strings.dart';

export 'package:material_ui/material_ui.dart' hide Text;

class Text extends widgets.StatelessWidget {
  const Text(
    String this.data, {
    super.key,
    this.style,
    this.strutStyle,
    this.textAlign,
    this.textDirection,
    this.locale,
    this.softWrap,
    this.overflow,
    this.textScaler,
    this.maxLines,
    this.semanticsLabel,
    this.semanticsIdentifier,
    this.textWidthBasis,
    this.textHeightBehavior,
    this.selectionColor,
    this.localize = true,
  }) : textSpan = null;

  const Text.rich(
    widgets.InlineSpan this.textSpan, {
    super.key,
    this.style,
    this.strutStyle,
    this.textAlign,
    this.textDirection,
    this.locale,
    this.softWrap,
    this.overflow,
    this.textScaler,
    this.maxLines,
    this.semanticsLabel,
    this.semanticsIdentifier,
    this.textWidthBasis,
    this.textHeightBehavior,
    this.selectionColor,
    this.localize = true,
  }) : data = null;

  final String? data;
  final widgets.InlineSpan? textSpan;
  final widgets.TextStyle? style;
  final widgets.StrutStyle? strutStyle;
  final widgets.TextAlign? textAlign;
  final widgets.TextDirection? textDirection;
  final widgets.Locale? locale;
  final bool? softWrap;
  final widgets.TextOverflow? overflow;
  final widgets.TextScaler? textScaler;
  final int? maxLines;
  final String? semanticsLabel;
  final String? semanticsIdentifier;
  final widgets.TextWidthBasis? textWidthBasis;
  final widgets.TextHeightBehavior? textHeightBehavior;
  final widgets.Color? selectionColor;
  final bool localize;

  @override
  widgets.Widget build(widgets.BuildContext context) {
    if (data != null) {
      return widgets.Text(
        localize ? RDriveStrings.translate(data!) : data!,
        style: style,
        strutStyle: strutStyle,
        textAlign: textAlign,
        textDirection: textDirection,
        locale: locale,
        softWrap: softWrap,
        overflow: overflow,
        textScaler: textScaler,
        maxLines: maxLines,
        semanticsLabel: semanticsLabel,
        semanticsIdentifier: semanticsIdentifier,
        textWidthBasis: textWidthBasis,
        textHeightBehavior: textHeightBehavior,
        selectionColor: selectionColor,
      );
    }
    return widgets.Text.rich(
      textSpan!,
      style: style,
      strutStyle: strutStyle,
      textAlign: textAlign,
      textDirection: textDirection,
      locale: locale,
      softWrap: softWrap,
      overflow: overflow,
      textScaler: textScaler,
      maxLines: maxLines,
      semanticsLabel: semanticsLabel,
      semanticsIdentifier: semanticsIdentifier,
      textWidthBasis: textWidthBasis,
      textHeightBehavior: textHeightBehavior,
      selectionColor: selectionColor,
    );
  }
}
