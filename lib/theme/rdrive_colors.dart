import 'package:material_ui/material_ui.dart';

@immutable
class RDriveColors extends ThemeExtension<RDriveColors> {
  const RDriveColors({
    required this.background,
    required this.foreground,
    required this.card,
    required this.popover,
    required this.primary,
    required this.onPrimary,
    required this.secondary,
    required this.muted,
    required this.mutedForeground,
    required this.accent,
    required this.onAccent,
    required this.destructive,
    required this.border,
    required this.input,
    required this.shell,
    required this.success,
    required this.warning,
    required this.fileFolder,
    required this.fileImage,
    required this.fileVideo,
    required this.fileAudio,
    required this.fileCode,
    required this.fileDoc,
    required this.fileArchive,
    required this.fileDefault,
  });

  final Color background;
  final Color foreground;
  final Color card;
  final Color popover;
  final Color primary;
  final Color onPrimary;
  final Color secondary;
  final Color muted;
  final Color mutedForeground;
  final Color accent;
  final Color onAccent;
  final Color destructive;
  final Color border;
  final Color input;
  final Color shell;
  final Color success;
  final Color warning;
  final Color fileFolder;
  final Color fileImage;
  final Color fileVideo;
  final Color fileAudio;
  final Color fileCode;
  final Color fileDoc;
  final Color fileArchive;
  final Color fileDefault;

  static const light = RDriveColors(
    background: Color(0xFFFFFFFF),
    foreground: Color(0xFF15213C),
    card: Color(0xFFFFFFFF),
    popover: Color(0xFFFFFFFF),
    primary: Color(0xFF315DEB),
    onPrimary: Color(0xFFFFFFFF),
    secondary: Color(0xFFF1F3F5),
    muted: Color(0xFFF3F5F7),
    mutedForeground: Color(0xFF687386),
    accent: Color(0xFFEAF2FF),
    onAccent: Color(0xFF075AD1),
    destructive: Color(0xFFDC3F4A),
    border: Color(0xFFE7E9EE),
    input: Color(0xFFDFE3E9),
    shell: Color(0xFFEFF2F9),
    success: Color(0xFF168554),
    warning: Color(0xFFBD7607),
    fileFolder: Color(0xFFF1A51C),
    fileImage: Color(0xFFE95D8B),
    fileVideo: Color(0xFF875CF4),
    fileAudio: Color(0xFF0D9E9A),
    fileCode: Color(0xFF506FF2),
    fileDoc: Color(0xFF2E7BDC),
    fileArchive: Color(0xFFED892D),
    fileDefault: Color(0xFF7A8597),
  );

  static const dark = RDriveColors(
    background: Color(0xFF1B1E24),
    foreground: Color(0xFFEDF0F5),
    card: Color(0xFF1D2027),
    popover: Color(0xFF242832),
    primary: Color(0xFF4D8DF7),
    onPrimary: Color(0xFFFFFFFF),
    secondary: Color(0xFF292D36),
    muted: Color(0xFF272B34),
    mutedForeground: Color(0xFF969FB0),
    accent: Color(0xFF1D2D48),
    onAccent: Color(0xFF8DB4FF),
    destructive: Color(0xFFF06A73),
    border: Color(0xFF303540),
    input: Color(0xFF3B4150),
    shell: Color(0xFF14161A),
    success: Color(0xFF4BBF84),
    warning: Color(0xFFE3A43D),
    fileFolder: Color(0xFFF3B43F),
    fileImage: Color(0xFFF17FA6),
    fileVideo: Color(0xFFA88BFF),
    fileAudio: Color(0xFF35BDB8),
    fileCode: Color(0xFF7E9CFF),
    fileDoc: Color(0xFF67A3F2),
    fileArchive: Color(0xFFF1A24F),
    fileDefault: Color(0xFF9BA6B9),
  );

  static RDriveColors of(BuildContext context) {
    final theme = Theme.of(context);
    return theme.extension<RDriveColors>() ??
        (theme.brightness == Brightness.dark ? dark : light);
  }

  @override
  RDriveColors copyWith({
    Color? background,
    Color? foreground,
    Color? card,
    Color? popover,
    Color? primary,
    Color? onPrimary,
    Color? secondary,
    Color? muted,
    Color? mutedForeground,
    Color? accent,
    Color? onAccent,
    Color? destructive,
    Color? border,
    Color? input,
    Color? shell,
    Color? success,
    Color? warning,
    Color? fileFolder,
    Color? fileImage,
    Color? fileVideo,
    Color? fileAudio,
    Color? fileCode,
    Color? fileDoc,
    Color? fileArchive,
    Color? fileDefault,
  }) {
    return RDriveColors(
      background: background ?? this.background,
      foreground: foreground ?? this.foreground,
      card: card ?? this.card,
      popover: popover ?? this.popover,
      primary: primary ?? this.primary,
      onPrimary: onPrimary ?? this.onPrimary,
      secondary: secondary ?? this.secondary,
      muted: muted ?? this.muted,
      mutedForeground: mutedForeground ?? this.mutedForeground,
      accent: accent ?? this.accent,
      onAccent: onAccent ?? this.onAccent,
      destructive: destructive ?? this.destructive,
      border: border ?? this.border,
      input: input ?? this.input,
      shell: shell ?? this.shell,
      success: success ?? this.success,
      warning: warning ?? this.warning,
      fileFolder: fileFolder ?? this.fileFolder,
      fileImage: fileImage ?? this.fileImage,
      fileVideo: fileVideo ?? this.fileVideo,
      fileAudio: fileAudio ?? this.fileAudio,
      fileCode: fileCode ?? this.fileCode,
      fileDoc: fileDoc ?? this.fileDoc,
      fileArchive: fileArchive ?? this.fileArchive,
      fileDefault: fileDefault ?? this.fileDefault,
    );
  }

  @override
  RDriveColors lerp(ThemeExtension<RDriveColors>? other, double t) {
    if (other is! RDriveColors) return this;
    Color mix(Color a, Color b) => Color.lerp(a, b, t) ?? a;
    return RDriveColors(
      background: mix(background, other.background),
      foreground: mix(foreground, other.foreground),
      card: mix(card, other.card),
      popover: mix(popover, other.popover),
      primary: mix(primary, other.primary),
      onPrimary: mix(onPrimary, other.onPrimary),
      secondary: mix(secondary, other.secondary),
      muted: mix(muted, other.muted),
      mutedForeground: mix(mutedForeground, other.mutedForeground),
      accent: mix(accent, other.accent),
      onAccent: mix(onAccent, other.onAccent),
      destructive: mix(destructive, other.destructive),
      border: mix(border, other.border),
      input: mix(input, other.input),
      shell: mix(shell, other.shell),
      success: mix(success, other.success),
      warning: mix(warning, other.warning),
      fileFolder: mix(fileFolder, other.fileFolder),
      fileImage: mix(fileImage, other.fileImage),
      fileVideo: mix(fileVideo, other.fileVideo),
      fileAudio: mix(fileAudio, other.fileAudio),
      fileCode: mix(fileCode, other.fileCode),
      fileDoc: mix(fileDoc, other.fileDoc),
      fileArchive: mix(fileArchive, other.fileArchive),
      fileDefault: mix(fileDefault, other.fileDefault),
    );
  }
}
