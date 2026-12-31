import 'package:material_ui/material_ui.dart';

import '../theme/rdrive_colors.dart';
import 'rdrive_file_icon.dart';
import 'rdrive_ui.dart';

class RDriveQuickAction {
  const RDriveQuickAction({
    required this.label,
    required this.icon,
    required this.color,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final Color color;
  final VoidCallback onTap;
}

class RDriveQuickAccessGrid extends StatelessWidget {
  const RDriveQuickAccessGrid({super.key, required this.actions});

  final List<RDriveQuickAction> actions;

  @override
  Widget build(BuildContext context) {
    final colors = RDriveColors.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      padding: EdgeInsets.zero,
      itemCount: actions.length,
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 3,
        mainAxisSpacing: 2,
        crossAxisSpacing: 8,
        mainAxisExtent: 72,
      ),
      itemBuilder: (context, index) {
        final action = actions[index];
        return RDrivePressable(
          onTap: action.onTap,
          scaleOnPress: 0.97,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: action.color.withValues(alpha: isDark ? 0.17 : 0.09),
                  borderRadius: BorderRadius.circular(10),
                ),
                alignment: Alignment.center,
                child: Icon(action.icon, size: 18, color: action.color),
              ),
              const SizedBox(height: 6),
              Text(
                action.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  color: colors.foreground,
                  height: 1.15,
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// A grouped file row shared by file spaces, recent items, favorites and trash.
class RDriveFileRow extends StatelessWidget {
  const RDriveFileRow({
    super.key,
    required this.name,
    required this.isFolder,
    required this.subtitle,
    required this.first,
    required this.last,
    this.thumbnail,
    this.badge,
    this.status,
    this.trailing,
    this.onTap,
    this.onLongPress,
  });

  final String name;
  final bool isFolder;
  final String subtitle;
  final bool first;
  final bool last;
  final Widget? thumbnail;
  final Widget? badge;
  final Widget? status;
  final Widget? trailing;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final colors = RDriveColors.of(context);
    final leading =
        thumbnail ?? RDriveFileIcon(name: name, isFolder: isFolder, size: 42);
    return RDrivePressable(
      onTap: onTap,
      onLongPress: onLongPress,
      scaleOnPress: 0.99,
      child: Container(
        decoration: BoxDecoration(
          color: colors.card,
          borderRadius: BorderRadius.vertical(
            top: first ? const Radius.circular(18) : Radius.zero,
            bottom: last ? const Radius.circular(18) : Radius.zero,
          ),
        ),
        padding: const EdgeInsets.fromLTRB(12, 0, 6, 0),
        child: Row(
          children: [
            leading,
            const SizedBox(width: 12),
            Expanded(
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 13),
                decoration: BoxDecoration(
                  border: last
                      ? null
                      : Border(
                          bottom: BorderSide(color: colors.border, width: 0.5),
                        ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w500,
                              color: colors.foreground,
                              height: 1.3,
                            ),
                          ),
                        ),
                        if (badge != null) ...[
                          const SizedBox(width: 6),
                          badge!,
                        ],
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11.5,
                        color: colors.mutedForeground,
                        height: 1.3,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (status != null)
              Padding(padding: const EdgeInsets.only(left: 4), child: status),
            if (trailing != null)
              Padding(padding: const EdgeInsets.only(left: 2), child: trailing),
          ],
        ),
      ),
    );
  }
}
