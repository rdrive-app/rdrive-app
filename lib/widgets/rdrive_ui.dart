import 'dart:typed_data';

import 'package:rdrive_app/widgets/rdrive_material.dart';

import '../theme/rdrive_theme.dart';
import '../theme/rdrive_colors.dart';
import '../theme/rdrive_icons.dart';
import '../l10n/rdrive_strings.dart';

class RDrivePressable extends StatefulWidget {
  const RDrivePressable({
    super.key,
    required this.child,
    this.onTap,
    this.onLongPress,
    this.scaleOnPress = 0.985,
    this.opacityOnPress = 0.9,
  });

  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final double scaleOnPress;
  final double opacityOnPress;

  @override
  State<RDrivePressable> createState() => _RDrivePressableState();
}

class _RDrivePressableState extends State<RDrivePressable> {
  bool _pressed = false;

  void _setPressed(bool value) {
    if (_pressed == value) return;
    setState(() => _pressed = value);
  }

  @override
  Widget build(BuildContext context) {
    final interactive = widget.onTap != null || widget.onLongPress != null;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: interactive ? (_) => _setPressed(true) : null,
      onTapUp: interactive ? (_) => _setPressed(false) : null,
      onTapCancel: interactive ? () => _setPressed(false) : null,
      onTap: widget.onTap,
      onLongPress: widget.onLongPress,
      child: AnimatedScale(
        scale: _pressed ? widget.scaleOnPress : 1,
        duration: const Duration(milliseconds: 110),
        curve: Curves.easeOutCubic,
        child: widget.opacityOnPress >= 1
            ? widget.child
            : AnimatedOpacity(
                opacity: _pressed ? widget.opacityOnPress : 1,
                duration: const Duration(milliseconds: 110),
                curve: Curves.easeOutCubic,
                child: widget.child,
              ),
      ),
    );
  }
}

enum RDriveButtonVariant { primary, secondary, ghost, danger, dangerGhost }

class RDriveButton extends StatelessWidget {
  const RDriveButton({
    super.key,
    required this.label,
    this.icon,
    this.onPressed,
    this.loading = false,
    this.variant = RDriveButtonVariant.primary,
    this.compact = false,
    this.expanded = false,
  });

  final String label;
  final IconData? icon;
  final VoidCallback? onPressed;
  final bool loading;
  final RDriveButtonVariant variant;
  final bool compact;
  final bool expanded;

  @override
  Widget build(BuildContext context) {
    final colors = RDriveColors.of(context);
    final enabled = onPressed != null;
    final (background, foreground, border) = switch (variant) {
      RDriveButtonVariant.primary => (colors.primary, colors.onPrimary, null),
      RDriveButtonVariant.secondary => (
        colors.card,
        colors.foreground,
        colors.border,
      ),
      RDriveButtonVariant.ghost => (
        Colors.transparent,
        colors.foreground,
        null,
      ),
      RDriveButtonVariant.danger => (
        colors.destructive,
        colors.onPrimary,
        null,
      ),
      RDriveButtonVariant.dangerGhost => (
        Colors.transparent,
        colors.destructive,
        null,
      ),
    };
    final height = compact ? 36.0 : 44.0;
    final content = Row(
      mainAxisSize: expanded ? MainAxisSize.max : MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        if (loading)
          SizedBox(
            width: 16,
            height: 16,
            child: CircularProgressIndicator(strokeWidth: 2, color: foreground),
          )
        else if (icon != null)
          Icon(icon, size: compact ? 16 : 17, color: foreground),
        if (loading || icon != null) const SizedBox(width: 7),
        Text(
          label,
          style: TextStyle(
            fontSize: compact ? 13 : 14,
            fontWeight: FontWeight.w600,
            color: foreground,
            height: 1.2,
          ),
        ),
      ],
    );
    final box = Container(
      height: height,
      padding: EdgeInsets.symmetric(horizontal: compact ? 12 : 16),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(compact ? 9 : 10),
        border: border == null ? null : Border.all(color: border),
      ),
      alignment: expanded ? Alignment.center : null,
      child: content,
    );
    return Opacity(
      opacity: enabled ? 1 : 0.45,
      child: RDrivePressable(
        onTap: enabled && !loading ? onPressed : null,
        child: expanded ? SizedBox(width: double.infinity, child: box) : box,
      ),
    );
  }
}

class RDriveIconButton extends StatelessWidget {
  const RDriveIconButton({
    super.key,
    required this.icon,
    this.onPressed,
    this.tooltip,
    this.size = 38,
    this.iconSize,
    this.color,
    this.background,
    this.filled = false,
    this.border = false,
    this.badge,
  });

  final IconData icon;
  final VoidCallback? onPressed;
  final String? tooltip;
  final double size;
  final double? iconSize;
  final Color? color;
  final Color? background;
  final bool filled;
  final bool border;
  final String? badge;

  @override
  Widget build(BuildContext context) {
    final colors = RDriveColors.of(context);
    final fg = color ?? colors.foreground;
    final bg = background ?? (filled ? colors.secondary : Colors.transparent);
    Widget child = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(size * 0.28),
        border: border ? Border.all(color: colors.border) : null,
      ),
      alignment: Alignment.center,
      child: Icon(icon, size: iconSize ?? size * 0.53, color: fg),
    );
    if (badge != null) {
      child = Stack(
        clipBehavior: Clip.none,
        children: [
          child,
          Positioned(
            right: -3,
            top: -3,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
              constraints: const BoxConstraints(minWidth: 16, minHeight: 16),
              decoration: BoxDecoration(
                color: colors.destructive,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: colors.card, width: 1.5),
              ),
              alignment: Alignment.center,
              child: Text(
                badge!,
                style: const TextStyle(
                  fontSize: 9,
                  fontWeight: FontWeight.w700,
                  color: Colors.white,
                  height: 1.1,
                ),
              ),
            ),
          ),
        ],
      );
    }
    final button = Opacity(
      opacity: onPressed == null ? 0.35 : 1,
      child: RDrivePressable(
        onTap: onPressed,
        scaleOnPress: 0.94,
        child: child,
      ),
    );
    if (tooltip == null) return button;
    return Tooltip(message: RDriveStrings.translate(tooltip!), child: button);
  }
}

class RDriveTextField extends StatefulWidget {
  const RDriveTextField({
    super.key,
    this.controller,
    this.focusNode,
    this.hintText,
    this.label,
    this.prefixIcon,
    this.suffix,
    this.obscureText = false,
    this.keyboardType,
    this.textInputAction,
    this.onSubmitted,
    this.onChanged,
    this.autofocus = false,
    this.maxLines = 1,
    this.minLines,
    this.enabled = true,
    this.monospace = false,
    this.fontSize,
  });

  final TextEditingController? controller;
  final FocusNode? focusNode;
  final String? hintText;
  final String? label;
  final IconData? prefixIcon;
  final Widget? suffix;
  final bool obscureText;
  final TextInputType? keyboardType;
  final TextInputAction? textInputAction;
  final ValueChanged<String>? onSubmitted;
  final ValueChanged<String>? onChanged;
  final bool autofocus;
  final int maxLines;
  final int? minLines;
  final bool enabled;
  final bool monospace;
  final double? fontSize;

  @override
  State<RDriveTextField> createState() => _RDriveTextFieldState();
}

class _RDriveTextFieldState extends State<RDriveTextField> {
  late final FocusNode _focusNode;
  late final bool _ownsFocusNode;

  @override
  void initState() {
    super.initState();
    _ownsFocusNode = widget.focusNode == null;
    _focusNode = widget.focusNode ?? FocusNode();
    _focusNode.addListener(_onFocusChanged);
  }

  @override
  void dispose() {
    _focusNode.removeListener(_onFocusChanged);
    if (_ownsFocusNode) _focusNode.dispose();
    super.dispose();
  }

  void _onFocusChanged() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final colors = RDriveColors.of(context);
    final focused = _focusNode.hasFocus;
    final textStyle = TextStyle(
      fontSize: widget.fontSize ?? 14,
      fontWeight: FontWeight.w400,
      color: colors.foreground,
      height: 1.4,
      fontFamily: widget.monospace ? 'Menlo' : null,
      fontFamilyFallback: widget.monospace ? const ['monospace'] : null,
    );
    final field = Container(
      decoration: BoxDecoration(
        color: widget.enabled ? colors.background : colors.muted,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: focused ? colors.primary : colors.input,
          width: focused ? 1.5 : 1,
        ),
      ),
      child: TextField(
        controller: widget.controller,
        focusNode: _focusNode,
        enabled: widget.enabled,
        obscureText: widget.obscureText,
        keyboardType: widget.keyboardType,
        textInputAction: widget.textInputAction,
        onSubmitted: widget.onSubmitted,
        onChanged: widget.onChanged,
        autofocus: widget.autofocus,
        maxLines: widget.obscureText ? 1 : widget.maxLines,
        minLines: widget.minLines,
        cursorColor: colors.primary,
        cursorWidth: 1.6,
        style: textStyle,
        decoration: InputDecoration(
          isDense: true,
          border: InputBorder.none,
          enabledBorder: InputBorder.none,
          focusedBorder: InputBorder.none,
          disabledBorder: InputBorder.none,
          hintText: widget.hintText == null
              ? null
              : RDriveStrings.translate(widget.hintText!),
          hintStyle: TextStyle(
            fontSize: widget.fontSize ?? 14,
            fontWeight: FontWeight.w400,
            color: colors.mutedForeground.withValues(alpha: 0.8),
          ),
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 12,
            vertical: 12,
          ),
          prefixIcon: widget.prefixIcon == null
              ? null
              : Padding(
                  padding: const EdgeInsets.only(left: 11, right: 7),
                  child: Icon(
                    widget.prefixIcon,
                    size: 17,
                    color: focused ? colors.primary : colors.mutedForeground,
                  ),
                ),
          prefixIconConstraints: const BoxConstraints(
            minWidth: 0,
            minHeight: 0,
          ),
          suffixIcon: widget.suffix == null
              ? null
              : Padding(
                  padding: const EdgeInsets.only(right: 4),
                  child: widget.suffix,
                ),
          suffixIconConstraints: const BoxConstraints(
            minWidth: 0,
            minHeight: 0,
          ),
        ),
      ),
    );
    if (widget.label == null) return field;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 2, bottom: 6),
          child: Text(
            widget.label!,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w500,
              color: colors.mutedForeground,
            ),
          ),
        ),
        field,
      ],
    );
  }
}

class RDriveCard extends StatelessWidget {
  const RDriveCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(14),
    this.margin,
    this.onTap,
    this.onLongPress,
    this.borderRadius = 19,
    this.color,
    this.borderColor,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final EdgeInsetsGeometry? margin;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final double borderRadius;
  final Color? color;
  final Color? borderColor;

  @override
  Widget build(BuildContext context) {
    final colors = RDriveColors.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final content = Container(
      padding: padding,
      decoration: BoxDecoration(
        color: color ?? colors.card,
        borderRadius: BorderRadius.circular(borderRadius),
        border: Border.all(
          color:
              borderColor ??
              colors.border.withValues(alpha: isDark ? 0.7 : 0.28),
        ),
        boxShadow: isDark
            ? null
            : [
                BoxShadow(
                  color: const Color(0xFF1D2430).withValues(alpha: 0.065),
                  blurRadius: 12,
                  offset: const Offset(0, 3),
                ),
              ],
      ),
      child: child,
    );
    final wrapped = onTap == null && onLongPress == null
        ? content
        : RDrivePressable(
            onTap: onTap,
            onLongPress: onLongPress,
            child: content,
          );
    if (margin == null) return wrapped;
    return Padding(padding: margin!, child: wrapped);
  }
}

class RDriveBadge extends StatelessWidget {
  const RDriveBadge({
    super.key,
    required this.label,
    this.color,
    this.background,
    this.icon,
  });

  final String label;
  final Color? color;
  final Color? background;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final colors = RDriveColors.of(context);
    final fg = color ?? colors.mutedForeground;
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: icon == null ? 8 : 7,
        vertical: 4,
      ),
      decoration: BoxDecoration(
        color: background ?? fg.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 12, color: fg),
            const SizedBox(width: 4),
          ],
          Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: fg,
              height: 1.2,
            ),
          ),
        ],
      ),
    );
  }
}

class RDriveFilterChip extends StatelessWidget {
  const RDriveFilterChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = RDriveColors.of(context);
    return RDrivePressable(
      onTap: onTap,
      scaleOnPress: 0.96,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        height: 30,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected ? colors.primary : colors.card,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: selected
                ? colors.primary
                : colors.border.withValues(alpha: 0.4),
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
            color: selected ? colors.onPrimary : colors.mutedForeground,
            height: 1.2,
          ),
        ),
      ),
    );
  }
}

class RDriveUserAvatar extends StatelessWidget {
  const RDriveUserAvatar({
    super.key,
    required this.username,
    this.bytes,
    this.size = 44,
    this.onTap,
    this.loading = false,
  });

  final String username;
  final Uint8List? bytes;
  final double size;
  final VoidCallback? onTap;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    final colors = RDriveColors.of(context);
    final initial = username.trim().isEmpty
        ? 'R'
        : username.trim().characters.first.toUpperCase();
    final fallback = Text(
      initial,
      style: TextStyle(
        fontSize: size * 0.4,
        fontWeight: FontWeight.w700,
        color: colors.onAccent,
      ),
    );
    final image = bytes;
    final avatar = ClipOval(
      child: SizedBox(
        width: size,
        height: size,
        child: ColoredBox(
          color: colors.accent,
          child: Center(
            child: image == null
                ? fallback
                : Image.memory(
                    image,
                    width: size,
                    height: size,
                    fit: BoxFit.cover,
                    gaplessPlayback: true,
                    errorBuilder: (_, _, _) => fallback,
                  ),
          ),
        ),
      ),
    );
    final content = loading
        ? Stack(
            alignment: Alignment.center,
            children: [
              avatar,
              Container(
                width: size,
                height: size,
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.4),
                  shape: BoxShape.circle,
                ),
                alignment: Alignment.center,
                child: SizedBox(
                  width: size * 0.34,
                  height: size * 0.34,
                  child: const CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Colors.white,
                  ),
                ),
              ),
            ],
          )
        : avatar;
    if (onTap == null) return content;
    return RDrivePressable(
      onTap: loading ? null : onTap,
      scaleOnPress: 0.94,
      child: content,
    );
  }
}

class RDriveProgressBar extends StatelessWidget {
  const RDriveProgressBar({
    super.key,
    required this.value,
    this.color,
    this.height = 6,
    this.background,
  });

  final double value;
  final Color? color;
  final double height;
  final Color? background;

  @override
  Widget build(BuildContext context) {
    final colors = RDriveColors.of(context);
    final clamped = value.isNaN ? 0.0 : value.clamp(0.0, 1.0);
    return ClipRRect(
      borderRadius: BorderRadius.circular(height),
      child: Container(
        height: height,
        color: background ?? colors.muted,
        child: Align(
          alignment: Alignment.centerLeft,
          child: FractionallySizedBox(
            widthFactor: clamped,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOut,
              height: height,
              decoration: BoxDecoration(
                color: color ?? colors.primary,
                borderRadius: BorderRadius.circular(height),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class RDriveSpinner extends StatelessWidget {
  const RDriveSpinner({
    super.key,
    this.size = 20,
    this.color,
    this.strokeWidth = 2.2,
  });

  final double size;
  final Color? color;
  final double strokeWidth;

  @override
  Widget build(BuildContext context) {
    final colors = RDriveColors.of(context);
    return SizedBox(
      width: size,
      height: size,
      child: CircularProgressIndicator(
        strokeWidth: strokeWidth,
        color: color ?? colors.primary,
        backgroundColor: (color ?? colors.primary).withValues(alpha: 0.14),
      ),
    );
  }
}

class RDriveTopBar extends StatelessWidget {
  const RDriveTopBar({
    super.key,
    required this.title,
    this.subtitle,
    this.leading,
    this.actions = const [],
    this.padding = const EdgeInsets.fromLTRB(16, 10, 12, 6),
  });

  final String title;
  final String? subtitle;
  final Widget? leading;
  final List<Widget> actions;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final colors = RDriveColors.of(context);
    return Padding(
      padding: padding,
      child: Row(
        crossAxisAlignment: subtitle == null
            ? CrossAxisAlignment.center
            : CrossAxisAlignment.start,
        children: [
          if (leading != null) ...[leading!, const SizedBox(width: 8)],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 25,
                    fontWeight: FontWeight.w700,
                    color: colors.foreground,
                    letterSpacing: -0.3,
                    height: 1.25,
                  ),
                ),
                if (subtitle != null)
                  Text(
                    subtitle!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      color: colors.mutedForeground,
                      height: 1.35,
                    ),
                  ),
              ],
            ),
          ),
          if (actions.isNotEmpty)
            SizedBox(
              height: 38,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final action in actions) ...[
                    const SizedBox(width: 4),
                    action,
                  ],
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class RDriveSectionTitle extends StatelessWidget {
  const RDriveSectionTitle(this.text, {super.key, this.trailing});

  final String text;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final colors = RDriveColors.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 4, 4, 8),
      child: Row(
        children: [
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: colors.mutedForeground,
                letterSpacing: 0.2,
              ),
            ),
          ),
          ?trailing,
        ],
      ),
    );
  }
}

class RDriveEmptyState extends StatelessWidget {
  const RDriveEmptyState({
    super.key,
    required this.icon,
    required this.title,
    this.message,
    this.action,
  });

  final IconData icon;
  final String title;
  final String? message;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final colors = RDriveColors.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 36, vertical: 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 68,
              height: 68,
              decoration: BoxDecoration(
                color: colors.muted,
                borderRadius: BorderRadius.circular(22),
                border: Border.all(color: colors.border.withValues(alpha: 0.7)),
              ),
              alignment: Alignment.center,
              child: Icon(icon, size: 30, color: colors.mutedForeground),
            ),
            const SizedBox(height: 16),
            Text(
              title,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w600,
                color: colors.foreground,
              ),
            ),
            if (message != null) ...[
              const SizedBox(height: 6),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 280),
                child: Text(
                  message!,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 13,
                    color: colors.mutedForeground,
                    height: 1.5,
                  ),
                ),
              ),
            ],
            if (action != null) ...[const SizedBox(height: 18), action!],
          ],
        ),
      ),
    );
  }
}

class RDriveSegment extends StatelessWidget {
  const RDriveSegment({
    super.key,
    required this.options,
    required this.index,
    required this.onChanged,
  });

  final List<String> options;
  final int index;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = RDriveColors.of(context);
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: colors.foreground.withValues(alpha: 0.065),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          for (var i = 0; i < options.length; i++)
            Expanded(
              child: RDrivePressable(
                onTap: () => onChanged(i),
                scaleOnPress: 0.97,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  curve: Curves.easeOut,
                  height: 34,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: i == index
                        ? colors.card
                        : colors.card.withValues(alpha: 0),
                    borderRadius: BorderRadius.circular(11),
                    boxShadow: [
                      BoxShadow(
                        color: const Color(0xff112750)
                            .withValues(alpha: i == index ? 0.11 : 0),
                        blurRadius: 7,
                        offset: const Offset(0, 2),
                      ),
                    ],
                    border: Border.all(
                      color: i == index
                          ? colors.border.withValues(alpha: 0.8)
                          : colors.border.withValues(alpha: 0),
                    ),
                  ),
                  child: AnimatedDefaultTextStyle(
                    duration: const Duration(milliseconds: 180),
                    curve: Curves.easeOut,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: i == index
                          ? colors.primary
                          : colors.mutedForeground,
                    ),
                    child: Text(options[i]),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class RDriveSwitch extends StatelessWidget {
  const RDriveSwitch({super.key, required this.value, required this.onChanged});

  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = RDriveColors.of(context);
    return RDrivePressable(
      onTap: () => onChanged(!value),
      scaleOnPress: 0.95,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOut,
        width: 44,
        height: 26,
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          color: value ? colors.primary : colors.input,
          borderRadius: BorderRadius.circular(13),
        ),
        child: AnimatedAlign(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOut,
          alignment: value ? Alignment.centerRight : Alignment.centerLeft,
          child: Container(
            width: 20,
            height: 20,
            decoration: const BoxDecoration(
              color: Colors.white,
              shape: BoxShape.circle,
            ),
          ),
        ),
      ),
    );
  }
}

class RDriveNavItem {
  const RDriveNavItem({
    required this.label,
    required this.icon,
    required this.activeIcon,
    this.badge = 0,
  });

  final String label;
  final IconData icon;
  final IconData activeIcon;
  final int badge;
}

class RDriveBottomNav extends StatelessWidget {
  const RDriveBottomNav({
    super.key,
    required this.items,
    required this.currentIndex,
    required this.onTap,
  });

  final List<RDriveNavItem> items;
  final int currentIndex;
  final ValueChanged<int> onTap;

  @override
  Widget build(BuildContext context) {
    final colors = RDriveColors.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      height: 68,
      padding: const EdgeInsets.all(6),
      decoration: BoxDecoration(
        color: colors.card,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: colors.border.withValues(alpha: 0.85)),
        boxShadow: isDark
            ? null
            : [
                BoxShadow(
                  color: const Color(0xFF102556).withValues(alpha: 0.16),
                  blurRadius: 20,
                  offset: const Offset(0, 6),
                ),
              ],
      ),
      child: Row(
        children: [
          for (var i = 0; i < items.length; i++)
            Expanded(
              child: RDrivePressable(
                onTap: () => onTap(i),
                scaleOnPress: 0.96,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  curve: Curves.easeOut,
                  height: double.infinity,
                  decoration: BoxDecoration(
                    color: i == currentIndex
                        ? colors.primary
                        : colors.primary.withValues(alpha: 0),
                    borderRadius: BorderRadius.circular(15),
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Stack(
                        clipBehavior: Clip.none,
                        children: [
                          AnimatedSwitcher(
                            duration: const Duration(milliseconds: 180),
                            switchInCurve: Curves.easeOut,
                            switchOutCurve: Curves.easeIn,
                            transitionBuilder: (child, animation) {
                              return FadeTransition(
                                opacity: animation,
                                child: ScaleTransition(
                                  scale: Tween<double>(
                                    begin: 0.92,
                                    end: 1,
                                  ).animate(animation),
                                  child: child,
                                ),
                              );
                            },
                            child: Icon(
                              i == currentIndex
                                  ? items[i].activeIcon
                                  : items[i].icon,
                              key: ValueKey<bool>(i == currentIndex),
                              size: 22,
                              color: i == currentIndex
                                  ? colors.onPrimary
                                  : colors.mutedForeground,
                            ),
                          ),
                          if (items[i].badge > 0)
                            Positioned(
                              right: -11,
                              top: -5,
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 4,
                                ),
                                constraints: const BoxConstraints(
                                  minWidth: 16,
                                  minHeight: 16,
                                ),
                                decoration: BoxDecoration(
                                  color: colors.destructive,
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(
                                    color: colors.card,
                                    width: 1.5,
                                  ),
                                ),
                                alignment: Alignment.center,
                                child: Text(
                                  items[i].badge > 99
                                      ? '99+'
                                      : '${items[i].badge}',
                                  style: const TextStyle(
                                    fontSize: 9,
                                    fontWeight: FontWeight.w700,
                                    color: Colors.white,
                                    height: 1.15,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 3),
                      AnimatedDefaultTextStyle(
                        duration: const Duration(milliseconds: 200),
                        curve: Curves.easeOut,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: i == currentIndex
                              ? FontWeight.w600
                              : FontWeight.w500,
                          color: i == currentIndex
                              ? colors.onPrimary
                              : colors.mutedForeground,
                          height: 1.2,
                        ),
                        child: Text(
                          items[i].label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class RDriveBrandMark extends StatelessWidget {
  const RDriveBrandMark({super.key, this.size = 44});

  final double size;

  @override
  Widget build(BuildContext context) {
    final borderRadius = BorderRadius.circular(size * 0.3);
    final glowScale = size / 54;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: borderRadius,
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF0666EB).withValues(alpha: 0.28),
            blurRadius: 16 * glowScale,
            offset: Offset(0, 6 * glowScale),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: borderRadius,
        child: Image.asset(
          'assets/images/rdrive_logo.png',
          width: size,
          height: size,
          fit: BoxFit.contain,
          filterQuality: FilterQuality.high,
        ),
      ),
    );
  }
}

Future<T?> showRDriveDialog<T>(
  BuildContext context,
  WidgetBuilder builder, {
  bool dismissible = true,
}) {
  return showDialog<T>(
    context: context,
    barrierDismissible: dismissible,
    barrierColor: Colors.black.withValues(alpha: 0.42),
    builder: (dialogContext) {
      final colors = RDriveColors.of(dialogContext);
      return Dialog(
        backgroundColor: Colors.transparent,
        elevation: 0,
        insetPadding: const EdgeInsets.symmetric(horizontal: 24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: colors.popover,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: colors.border.withValues(alpha: 0.85)),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.18),
                  blurRadius: 32,
                  offset: const Offset(0, 12),
                ),
              ],
            ),
            child: builder(dialogContext),
          ),
        ),
      );
    },
  );
}

Future<T?> showRDriveSheet<T>(
  BuildContext context,
  WidgetBuilder builder, {
  double heightFactor = 0.86,
  bool dismissible = true,
}) {
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    isDismissible: dismissible,
    enableDrag: dismissible,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: 0.42),
    builder: (sheetContext) {
      final colors = RDriveColors.of(sheetContext);
      final maxHeight = MediaQuery.sizeOf(sheetContext).height * heightFactor;
      return Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(sheetContext).bottom,
        ),
        child: Align(
          alignment: Alignment.bottomCenter,
          heightFactor: 1,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: 600, maxHeight: maxHeight),
            child: Container(
              decoration: BoxDecoration(
                color: colors.popover,
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(22),
                ),
                border: Border.all(
                  color: colors.border.withValues(alpha: 0.85),
                ),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 10, bottom: 4),
                    child: Container(
                      width: 36,
                      height: 4,
                      decoration: BoxDecoration(
                        color: colors.input,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  Flexible(child: builder(sheetContext)),
                ],
              ),
            ),
          ),
        ),
      );
    },
  );
}

void showRDriveToast(
  BuildContext context,
  String message, {
  bool error = false,
}) {
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (messenger == null) return;
  final colors = RDriveColors.of(context);
  messenger.hideCurrentSnackBar();
  messenger.showSnackBar(
    SnackBar(
      behavior: SnackBarBehavior.floating,
      backgroundColor: colors.foreground,
      elevation: 0,
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 14),
      padding: EdgeInsets.zero,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      duration: const Duration(milliseconds: 2200),
      content: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        child: Row(
          children: [
            Icon(
              error
                  ? PhosphorIconsRegular.warningCircle
                  : PhosphorIconsRegular.checkCircle,
              size: 18,
              color: error ? colors.destructive : colors.success,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                message,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                  color: colors.background,
                  decoration: TextDecoration.none,
                  fontFamily: RDriveTheme.fontFamily,
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
