import 'package:rdrive_app/widgets/rdrive_material.dart';

import '../data/models.dart';
import '../l10n/rdrive_strings.dart';
import '../theme/rdrive_colors.dart';
import '../theme/rdrive_icons.dart';
import 'rdrive_ui.dart';

class DateLocatorSheet extends StatelessWidget {
  const DateLocatorSheet({super.key, required this.buckets});

  final List<RDriveTimelineBucket> buckets;

  @override
  Widget build(BuildContext context) {
    final colors = RDriveColors.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 2, 18, 18),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(2, 2, 2, 10),
            child: Text(
              '按日期定位',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: colors.foreground,
              ),
            ),
          ),
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 420),
            child: ListView.separated(
              shrinkWrap: true,
              itemCount: buckets.length,
              separatorBuilder: (_, _) => Divider(
                height: 1,
                color: colors.border.withValues(alpha: 0.45),
              ),
              itemBuilder: (context, index) {
                final bucket = buckets[index];
                return RDrivePressable(
                  onTap: () => Navigator.of(context).pop(bucket.period),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 4,
                      vertical: 14,
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            _monthLabel(bucket.period),
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                              color: colors.foreground,
                            ),
                          ),
                        ),
                        Text(
                          '${bucket.count} 项',
                          style: TextStyle(
                            fontSize: 12,
                            color: colors.mutedForeground,
                          ),
                        ),
                        const SizedBox(width: 5),
                        Icon(
                          PhosphorIconsRegular.caretRight,
                          size: 14,
                          color: colors.mutedForeground,
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  String _monthLabel(String period) {
    final parts = period.split('-');
    if (parts.length != 2) return period;
    final year = int.tryParse(parts[0]);
    final month = int.tryParse(parts[1]);
    if (year == null || month == null) return period;
    return RDriveStrings.language == RDriveLanguage.en
        ? '$year-${month.toString().padLeft(2, '0')}'
        : '$year年$month月';
  }
}
