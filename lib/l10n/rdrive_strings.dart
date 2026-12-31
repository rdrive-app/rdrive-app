import 'package:material_ui/material_ui.dart';

import 'english_strings.dart';

enum RDriveLanguage { zhHans, en }

extension RDriveLanguageInfo on RDriveLanguage {
  Locale get locale => switch (this) {
    RDriveLanguage.zhHans => const Locale('zh', 'CN'),
    RDriveLanguage.en => const Locale('en'),
  };

  String get storageValue => switch (this) {
    RDriveLanguage.zhHans => 'zh',
    RDriveLanguage.en => 'en',
  };
}

RDriveLanguage languageFromStorage(String? value) {
  return value == 'en' ? RDriveLanguage.en : RDriveLanguage.zhHans;
}

class RDriveStrings {
  static RDriveLanguage language = RDriveLanguage.zhHans;

  static String translate(String source) {
    if (language == RDriveLanguage.zhHans) return source;
    final exact = englishStrings[source];
    if (exact != null) return exact;
    for (final rule in _patterns) {
      final match = rule.pattern.firstMatch(source);
      if (match != null) return rule.render(match);
    }
    return source;
  }
}

class _TranslationRule {
  const _TranslationRule(this.pattern, this.render);

  final RegExp pattern;
  final String Function(RegExpMatch match) render;
}

String _plural(int count, String singular, [String? plural]) {
  return '$count ${count == 1 ? singular : (plural ?? '${singular}s')}';
}

final List<_TranslationRule> _patterns = [
  _TranslationRule(
    RegExp(r'^保留：(.+)\n\n其余 (\d+) 个入口将移入回收站。保留项仍然引用共享内容，因此不会立即释放空间；可从回收站恢复。$'),
    (match) =>
        'Keep: ${match[1]}\n\nMove ${match[2]} other entries to Trash. The kept entry still references the shared content, so no immediate storage is freed. Entries can be restored from Trash.',
  ),
  _TranslationRule(
    RegExp(r'^清理其余 (\d+) 项$'),
    (match) => 'Move ${match[1]} others to Trash',
  ),
  _TranslationRule(
    RegExp(r'^共享内容 (.+)$'),
    (match) => 'Shared content ${match[1]}',
  ),
  _TranslationRule(RegExp(r'^第 (\d+) 张$'), (match) => 'Frame ${match[1]}'),
  _TranslationRule(
    RegExp(r'^无法读取位置 · (.+)$'),
    (match) => 'Location unavailable · ${match[1]}',
  ),
  _TranslationRule(
    RegExp(r'^已处理 (\d+) / (\d+)$'),
    (match) => 'Processed ${match[1]} / ${match[2]}',
  ),
  _TranslationRule(
    RegExp(r'^从相册移除 (\d+) 项，云端原件保留。$'),
    (match) =>
        'Remove ${match[1]} items from this album? The originals will stay in the cloud.',
  ),
  _TranslationRule(
    RegExp(r'^从相册移除 (\d+) / (\d+)$'),
    (match) => 'Removed from album ${match[1]} / ${match[2]}',
  ),

  _TranslationRule(
    RegExp(r'^将创建 (\d+) 个公开链接，24 小时内可预览和下载，无需密码。$'),
    (match) =>
        'Create ${match[1]} public links? Anyone with a link can preview and download for 24 hours without a password.',
  ),
  _TranslationRule(
    RegExp(r'^已创建链接 (\d+) / (\d+)$'),
    (match) => 'Links created: ${match[1]} / ${match[2]}',
  ),
  _TranslationRule(
    RegExp(r'^加入相册 (\d+) / (\d+)$'),
    (match) => 'Added to album ${match[1]} / ${match[2]}',
  ),
  _TranslationRule(
    RegExp(r'^选中位置 (\d+) · 保留位置 (\d+)$'),
    (match) => 'Selected ${match[1]} · Kept ${match[2]}',
  ),
  _TranslationRule(
    RegExp(r'^已移入回收站 · (\d+)$'),
    (match) => 'Moved to Trash · ${match[1]}',
  ),
  _TranslationRule(
    RegExp(r'^(\d{4}-\d{2}) · (\d+) 项$'),
    (match) =>
        '${match[1]} · ${match[2]} ${match[2] == '1' ? 'item' : 'items'}',
  ),
  _TranslationRule(
    RegExp(r'^读取日期失败：(.+)$'),
    (match) => 'Could not load dates: ${match[1]}',
  ),
  _TranslationRule(RegExp(r'^已保存：(.+)$'), (match) => 'Saved: ${match[1]}'),
  _TranslationRule(
    RegExp(r'^已保存 (\d+) 个文件$'),
    (match) => 'Saved ${_plural(int.parse(match[1]!), 'file')}',
  ),
  _TranslationRule(
    RegExp(r'^已处理 (\d+) / (\d+) · 已跳过 (\d+)$'),
    (match) => 'Processed ${match[1]} / ${match[2]} · Skipped ${match[3]}',
  ),
  _TranslationRule(
    RegExp(r'^(\d+) 项 · (.+)$'),
    (match) => '${_plural(int.parse(match[1]!), 'item')} · ${match[2]}',
  ),
  _TranslationRule(
    RegExp(r'^本机可用 (.+)$'),
    (match) => '${match[1]} available on device',
  ),
  _TranslationRule(
    RegExp(r'^仅处理选中的 (\d+) 项本机原件。'),
    (match) =>
        'Only the ${match[1]} selected device originals will be checked. RDrive keeps your cloud backups. Other gallery services may sync removals. Another device may change the cloud copies during confirmation. Android will receive only eligible items.',
  ),
  _TranslationRule(
    RegExp(r'^已选 (\d+) / (\d+) · (.+)$'),
    (match) => '${match[1]} / ${match[2]} selected · ${match[3]}',
  ),
  _TranslationRule(
    RegExp(r'^已确认 (\d+) 项 · 跳过 (\d+) 项$'),
    (match) => '${match[1]} confirmed · ${match[2]} skipped',
  ),
  _TranslationRule(
    RegExp(r'^回收站原件 · (.+)$'),
    (match) => 'Originals in trash · ${match[1]}',
  ),
  _TranslationRule(
    RegExp(r'^候选 (\d+) 项 · 跳过 (\d+) 项$'),
    (match) => '${match[1]} eligible · ${match[2]} skipped',
  ),
  _TranslationRule(
    RegExp(r'^复核将读取云端原件，预计使用 (.+) 流量。$'),
    (match) => 'Verification reads about ${match[1]} of cloud originals.',
  ),
  _TranslationRule(
    RegExp(r'^相册不可用 · (.+)$'),
    (match) => 'Unavailable album · ${match[1]}',
  ),
  _TranslationRule(
    RegExp(r'^本机原件不可读：(\d+) 项$'),
    (match) => 'Unreadable local originals: ${match[1]}',
  ),
  _TranslationRule(RegExp(r'^本机 (\d+) 项$'), (match) => 'Local: ${match[1]}'),
  _TranslationRule(
    RegExp(r'^原件已核实 (\d+) · 未核实 (\d+)$'),
    (match) => 'Verified originals: ${match[1]} · Unverified: ${match[2]}',
  ),
  _TranslationRule(
    RegExp(r'^目录引用缺失：(\d+) 项$'),
    (match) => 'Missing locations: ${match[1]}',
  ),
  _TranslationRule(
    RegExp(r'^云端未找到原件：(\d+) 项$'),
    (match) => 'Originals not found: ${match[1]}',
  ),
  _TranslationRule(
    RegExp(r'^确认从本机重新备份 (.+)？如需保留原目录，请先检查云端回收站。$'),
    (match) =>
        'Back up ${match[1]} again? Check cloud trash first to preserve the previous location.',
  ),
  _TranslationRule(
    RegExp(r'^(.+) 已跳过$'),
    (match) => '${match.group(1)} skipped',
  ),
  _TranslationRule(
    RegExp(r'^正在上传 (.+)$'),
    (match) => 'Uploading ${match.group(1)}',
  ),
  _TranslationRule(
    RegExp(r'^已上传 (\d+) 张图片$'),
    (match) => 'Uploaded ${_plural(int.parse(match.group(1)!), 'image')}',
  ),
  _TranslationRule(
    RegExp(r'^([\s\S]+)\n(V\d+ · [^\n]+)\n\n此版本将成为云端当前版本，离线副本不会自动替换。$'),
    (match) =>
        '${match.group(1)}\n${match.group(2)}\n\nThis will become the current cloud version. Offline copies will not be replaced automatically.',
  ),
  _TranslationRule(
    RegExp(r'^撤销(设备|会话)「(.*)」$', dotAll: true),
    (match) =>
        'Revoke ${match.group(1) == '设备' ? 'device' : 'session'} “${match.group(2)}”',
  ),
  _TranslationRule(
    RegExp(r'^「(.+)」将被永久删除，且无法恢复。$', dotAll: true),
    (match) =>
        '“${match.group(1)}” will be permanently deleted. This cannot be undone.',
  ),
  _TranslationRule(
    RegExp(r'^已永久删除 (\d+) 个项目$'),
    (match) =>
        'Permanently deleted ${_plural(int.parse(match.group(1)!), 'item')}',
  ),
  _TranslationRule(
    RegExp(r'^已将 (\d+) 个项目移入回收站$'),
    (match) => 'Moved ${_plural(int.parse(match.group(1)!), 'item')} to Trash',
  ),
  _TranslationRule(
    RegExp(r'^已将 (\d+) 项加入集合$'),
    (match) =>
        'Added ${_plural(int.parse(match.group(1)!), 'item')} to the collection',
  ),
  _TranslationRule(
    RegExp(r'^已从集合移除，原文件保持不变$'),
    (match) => 'Removed from the collection; original files are unchanged',
  ),
  _TranslationRule(
    RegExp(r'^正在处理 (\d+) / (\d+)$'),
    (match) => 'Processing ${match.group(1)} / ${match.group(2)}',
  ),
  _TranslationRule(
    RegExp(r'^正在备份 (\d+) / (\d+)$'),
    (match) => 'Backing up ${match.group(1)} / ${match.group(2)}',
  ),
  _TranslationRule(
    RegExp(r'^(\d+) 项待处理$'),
    (match) => '${_plural(int.parse(match.group(1)!), 'item')} pending',
  ),
  _TranslationRule(
    RegExp(r'^(\d+) 项失败或待处理$'),
    (match) =>
        '${_plural(int.parse(match.group(1)!), 'item')} failed or pending',
  ),
  _TranslationRule(
    RegExp(r'^(\d+) 个相册$'),
    (match) => _plural(int.parse(match.group(1)!), 'album'),
  ),
  _TranslationRule(RegExp(r'^已用 (.+)$'), (match) => '${match.group(1)} used'),
  _TranslationRule(
    RegExp(r'^有效期至 (.+)$'),
    (match) => 'Expires ${match.group(1)}',
  ),
  _TranslationRule(
    RegExp(r'^(\d+) 分钟前$'),
    (match) => '${_plural(int.parse(match.group(1)!), 'minute')} ago',
  ),
  _TranslationRule(
    RegExp(r'^(\d+) 小时前$'),
    (match) => '${_plural(int.parse(match.group(1)!), 'hour')} ago',
  ),
  _TranslationRule(
    RegExp(r'^(\d+) 天前$'),
    (match) => '${_plural(int.parse(match.group(1)!), 'day')} ago',
  ),
  _TranslationRule(
    RegExp(r'^(\d+) 天$'),
    (match) => _plural(int.parse(match.group(1)!), 'day'),
  ),
  _TranslationRule(
    RegExp(r'^(\d+) 个$'),
    (match) => _plural(int.parse(match.group(1)!), 'album'),
  ),
  _TranslationRule(
    RegExp(r'^(.+) 已复制$'),
    (match) => '${RDriveStrings.translate(match.group(1)!)} copied',
  ),
  _TranslationRule(
    RegExp(r'^正在存入私密空间 (.+)$'),
    (match) => 'Saving to vault: ${match.group(1)}',
  ),
  _TranslationRule(
    RegExp(r'^(.+) · (\d+) 秒$'),
    (match) =>
        '${RDriveStrings.translate(match.group(1)!)} · ${match.group(2)} seconds',
  ),
  _TranslationRule(
    RegExp(r'^(\d+) 项$'),
    (match) => _plural(int.parse(match.group(1)!), 'item'),
  ),
  _TranslationRule(
    RegExp(r'^(\d+) 个项目$'),
    (match) => _plural(int.parse(match.group(1)!), 'item'),
  ),
  _TranslationRule(
    RegExp(r'^(\d+) 个文件$'),
    (match) => _plural(int.parse(match.group(1)!), 'file'),
  ),
  _TranslationRule(
    RegExp(r'^(\d+) 个工作$'),
    (match) => _plural(int.parse(match.group(1)!), 'item'),
  ),
  _TranslationRule(
    RegExp(r'^(\d+) 个地点$'),
    (match) => _plural(int.parse(match.group(1)!), 'place'),
  ),
  _TranslationRule(
    RegExp(r'^(\d+) 组重复引用$'),
    (match) =>
        '${_plural(int.parse(match.group(1)!), 'group')} of duplicate references',
  ),
  _TranslationRule(
    RegExp(r'^(\d+) 组 · 多余 (\d+) 个入口$'),
    (match) =>
        '${_plural(int.parse(match.group(1)!), 'group')} · ${match.group(2)} extra entries',
  ),
  _TranslationRule(
    RegExp(r'^(\d+) 个相同内容$'),
    (match) =>
        '${match.group(1)} identical ${int.parse(match.group(1)!) == 1 ? 'file' : 'files'}',
  ),
  _TranslationRule(
    RegExp(r'^(\d+) 个已选相册不可用$'),
    (match) =>
        '${_plural(int.parse(match.group(1)!), 'selected album')} unavailable',
  ),
  _TranslationRule(
    RegExp(r'^另有 (\d+) 项$'),
    (match) => _plural(int.parse(match.group(1)!), 'more item'),
  ),
  _TranslationRule(
    RegExp(r'^(\d+) 项已备份，将跳过$'),
    (match) =>
        '${_plural(int.parse(match.group(1)!), 'item')} already backed up and will be skipped',
  ),
  _TranslationRule(
    RegExp(r'^(\d+) 个相册引用尚未完成$'),
    (match) =>
        '${_plural(int.parse(match.group(1)!), 'album reference')} not yet complete',
  ),
  _TranslationRule(
    RegExp(r'^已备份 (\d+) 项$'),
    (match) => '${_plural(int.parse(match.group(1)!), 'item')} backed up',
  ),
  _TranslationRule(
    RegExp(r'^备份结束：成功 (\d+) 项，失败 (\d+) 项$'),
    (match) =>
        'Backup finished: ${match.group(1)} succeeded, ${match.group(2)} failed',
  ),
  _TranslationRule(
    RegExp(r'^备份失败：(\d+) 项未完成$'),
    (match) =>
        'Backup failed: ${_plural(int.parse(match.group(1)!), 'item')} incomplete',
  ),
  _TranslationRule(
    RegExp(r'^有 (\d+) 项备份等待重试或需处理$'),
    (match) =>
        '${_plural(int.parse(match.group(1)!), 'item')} waiting to retry or requiring attention',
  ),
  _TranslationRule(
    RegExp(r'^正在备份 (\d+) / (\d+)$'),
    (match) => 'Backing up ${match.group(1)} / ${match.group(2)}',
  ),
  _TranslationRule(
    RegExp(r'^正在处理 (\d+) / (\d+)$'),
    (match) => 'Processing ${match.group(1)} / ${match.group(2)}',
  ),
  _TranslationRule(
    RegExp(r'^正在上传 (\d+)%$'),
    (match) => 'Uploading ${match.group(1)}%',
  ),
  _TranslationRule(
    RegExp(r'^正在下载 (\d+)%$'),
    (match) => 'Downloading ${match.group(1)}%',
  ),
  _TranslationRule(
    RegExp(r'^上传中 (\d+)%$'),
    (match) => 'Uploading ${match.group(1)}%',
  ),
  _TranslationRule(
    RegExp(r'^下载中 (\d+)%$'),
    (match) => 'Downloading ${match.group(1)}%',
  ),
  _TranslationRule(
    RegExp(r'^下载 (\d+)%$'),
    (match) => 'Download ${match.group(1)}%',
  ),
  _TranslationRule(RegExp(r'^上传 (.+)$'), (match) => 'Upload ${match.group(1)}'),
  _TranslationRule(
    RegExp(r'^已加入上传队列 · (\d+) 个文件$'),
    (match) =>
        'Added ${_plural(int.parse(match.group(1)!), 'file')} to the upload queue',
  ),
  _TranslationRule(
    RegExp(r'^已加入下载队列 · (\d+) 个文件$'),
    (match) =>
        'Added ${_plural(int.parse(match.group(1)!), 'file')} to the download queue',
  ),
  _TranslationRule(
    RegExp(r'^已存入私密空间 · (\d+) 个文件$'),
    (match) =>
        '${_plural(int.parse(match.group(1)!), 'file')} saved to the vault',
  ),
  _TranslationRule(
    RegExp(r'^已缓存 (\d+) 个文件 · (.+)$'),
    (match) =>
        '${_plural(int.parse(match.group(1)!), 'file')} cached · ${match.group(2)}',
  ),
  _TranslationRule(
    RegExp(r'^(\d+) 个文件 · (.+)$'),
    (match) =>
        '${_plural(int.parse(match.group(1)!), 'file')} · ${match.group(2)}',
  ),
  _TranslationRule(
    RegExp(r'^本机 (\d+) 项 · 已备份 (\d+) 项$'),
    (match) =>
        'Local: ${_plural(int.parse(match.group(1)!), 'item')} · ${match.group(2)} backed up',
  ),
  _TranslationRule(
    RegExp(r'^云端媒体 (\d+) 项$'),
    (match) => 'Cloud media: ${_plural(int.parse(match.group(1)!), 'item')}',
  ),
  _TranslationRule(
    RegExp(r'^(\d+) 项 · 统计中…$'),
    (match) => '${_plural(int.parse(match.group(1)!), 'item')} · counting…',
  ),
  _TranslationRule(
    RegExp(r'^(\d+) 项 · 已备份 (\d+) · 待备份 (\d+)$'),
    (match) =>
        '${_plural(int.parse(match.group(1)!), 'item')} · ${match.group(2)} backed up · ${match.group(3)} pending',
  ),
  _TranslationRule(
    RegExp(r'^已选 (\d+) 项$'),
    (match) => '${match.group(1)} selected',
  ),
  _TranslationRule(
    RegExp(r'^最早下载 (\d+) 次$'),
    (match) => 'Up to ${match.group(1)} downloads',
  ),
  _TranslationRule(
    RegExp(r'^最多下载 (\d+) 次$'),
    (match) => 'Up to ${match.group(1)} downloads',
  ),
  _TranslationRule(
    RegExp(r'^有效至 (.+)$'),
    (match) => 'Expires ${match.group(1)}',
  ),
  _TranslationRule(
    RegExp(r'^(\d+)月(\d+)日$'),
    (match) => '${match.group(1)}/${match.group(2)}',
  ),
  _TranslationRule(
    RegExp(r'^(\d+)年(\d+)月(\d+)日$'),
    (match) => '${match.group(1)}-${match.group(2)}-${match.group(3)}',
  ),
  _TranslationRule(
    RegExp(r'^等效 (.+) mm$'),
    (match) => '35mm equivalent ${match.group(1)} mm',
  ),
  _TranslationRule(
    RegExp(r'^(.+) / 份$'),
    (match) => '${match.group(1)} / copy',
  ),
  _TranslationRule(
    RegExp(r'^将清空 (\d+) 个离线文件，云端文件不受影响。$'),
    (match) =>
        'Clear ${_plural(int.parse(match.group(1)!), 'offline file')}? Cloud files are unaffected.',
  ),
  _TranslationRule(
    RegExp(r'^将永久删除回收站中的 (\d+) 个项目，且无法恢复。$'),
    (match) =>
        'Permanently delete ${_plural(int.parse(match.group(1)!), 'item')} from Trash? This cannot be undone.',
  ),
  _TranslationRule(
    RegExp(r'^(.+)：(.+)$'),
    (match) => '${RDriveStrings.translate(match.group(1)!)}: ${match.group(2)}',
  ),
];
