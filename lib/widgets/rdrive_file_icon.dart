import 'package:material_ui/material_ui.dart';

import '../theme/rdrive_colors.dart';
import '../theme/rdrive_icons.dart';
import '../utils/media_formats.dart';

enum RDriveFileCategory {
  folder,
  image,
  video,
  audio,
  code,
  document,
  archive,
  other,
}

const _imageExts = {
  'jpg',
  'jpeg',
  'png',
  'gif',
  'webp',
  'bmp',
  'svg',
  'heic',
  'heif',
  'avif',
  'tiff',
  'tif',
  'ico',
};
const _videoExts = {
  'mp4',
  'mov',
  'm4v',
  'mkv',
  'webm',
  'avi',
  '3gp',
  'mpg',
  'mpeg',
  'm2ts',
  'mts',
  'flv',
};
const _audioExts = {
  'mp3',
  'wav',
  'flac',
  'aac',
  'm4a',
  'ogg',
  'opus',
  'wma',
  'aiff',
  'mid',
  'midi',
};
const _codeExts = {
  'dart',
  'ts',
  'tsx',
  'js',
  'jsx',
  'mjs',
  'cjs',
  'rs',
  'py',
  'go',
  'java',
  'kt',
  'kts',
  'swift',
  'c',
  'h',
  'cc',
  'cpp',
  'hpp',
  'cs',
  'rb',
  'php',
  'sh',
  'bash',
  'zsh',
  'sql',
  'html',
  'htm',
  'css',
  'scss',
  'sass',
  'less',
  'vue',
  'svelte',
  'json',
  'yaml',
  'yml',
  'toml',
  'xml',
  'lock',
  'gradle',
  'dockerfile',
  'makefile',
};
const _documentExts = {
  'txt',
  'md',
  'markdown',
  'csv',
  'tsv',
  'log',
  'rtf',
  'pdf',
  'doc',
  'docx',
  'xls',
  'xlsx',
  'ppt',
  'pptx',
  'epub',
};
const _archiveExts = {
  'zip',
  'rar',
  '7z',
  'tar',
  'gz',
  'tgz',
  'bz2',
  'xz',
  'iso',
  'dmg',
};

String fileExtension(String name) {
  final index = name.lastIndexOf('.');
  if (index <= 0 || index == name.length - 1) return '';
  return name.substring(index + 1).toLowerCase();
}

RDriveFileCategory fileCategoryFor(String name, {bool isFolder = false}) {
  if (isFolder) return RDriveFileCategory.folder;
  final ext = fileExtension(name);
  final lower = name.toLowerCase();
  if (lower == 'dockerfile' || lower == 'makefile') {
    return RDriveFileCategory.code;
  }
  if (_imageExts.contains(ext) || rawImageExtensions.contains(ext)) {
    return RDriveFileCategory.image;
  }
  if (_videoExts.contains(ext)) return RDriveFileCategory.video;
  if (_audioExts.contains(ext)) return RDriveFileCategory.audio;
  if (_codeExts.contains(ext)) return RDriveFileCategory.code;
  if (_documentExts.contains(ext)) return RDriveFileCategory.document;
  if (_archiveExts.contains(ext)) return RDriveFileCategory.archive;
  return RDriveFileCategory.other;
}

bool isTextLikeFile(String name) {
  final category = fileCategoryFor(name);
  if (category == RDriveFileCategory.code) return true;
  final ext = fileExtension(name);
  return const {
    'txt',
    'md',
    'markdown',
    'csv',
    'tsv',
    'log',
    'rtf',
    'json',
    'yaml',
    'yml',
    'toml',
    'xml',
  }.contains(ext);
}

String? mimeForName(String name) {
  final ext = fileExtension(name);
  return switch (ext) {
    'jpg' || 'jpeg' => 'image/jpeg',
    'png' => 'image/png',
    'gif' => 'image/gif',
    'webp' => 'image/webp',
    'heic' => 'image/heic',
    'heif' => 'image/heif',
    'avif' => 'image/avif',
    'svg' => 'image/svg+xml',
    'mp4' => 'video/mp4',
    'mov' => 'video/quicktime',
    'm4v' => 'video/x-m4v',
    'webm' => 'video/webm',
    'mkv' => 'video/x-matroska',
    'mp3' => 'audio/mpeg',
    'wav' => 'audio/wav',
    'flac' => 'audio/flac',
    'm4a' => 'audio/mp4',
    'aac' => 'audio/aac',
    'ogg' => 'audio/ogg',
    'pdf' => 'application/pdf',
    'zip' => 'application/zip',
    'json' => 'application/json',
    'md' || 'markdown' => 'text/markdown',
    'txt' || 'log' => 'text/plain',
    'csv' => 'text/csv',
    'html' || 'htm' => 'text/html',
    'css' => 'text/css',
    'js' || 'mjs' || 'cjs' => 'text/javascript',
    'ts' || 'tsx' => 'text/typescript',
    'dart' => 'text/x-dart',
    'rs' => 'text/x-rust',
    'py' => 'text/x-python',
    _ when rawImageExtensions.contains(ext) => 'image/x-raw',
    _ => null,
  };
}

Color fileCategoryColor(RDriveFileCategory category, RDriveColors colors) {
  return switch (category) {
    RDriveFileCategory.folder => colors.fileFolder,
    RDriveFileCategory.image => colors.fileImage,
    RDriveFileCategory.video => colors.fileVideo,
    RDriveFileCategory.audio => colors.fileAudio,
    RDriveFileCategory.code => colors.fileCode,
    RDriveFileCategory.document => colors.fileDoc,
    RDriveFileCategory.archive => colors.fileArchive,
    RDriveFileCategory.other => colors.fileDefault,
  };
}

IconData fileCategoryIcon(String name, RDriveFileCategory category) {
  return switch (category) {
    RDriveFileCategory.folder => PhosphorIconsRegular.folder,
    RDriveFileCategory.image => PhosphorIconsRegular.fileImage,
    RDriveFileCategory.video => PhosphorIconsRegular.fileVideo,
    RDriveFileCategory.audio => PhosphorIconsRegular.fileAudio,
    RDriveFileCategory.code => PhosphorIconsRegular.fileCode,
    RDriveFileCategory.document =>
      fileExtension(name) == 'pdf'
          ? PhosphorIconsRegular.filePdf
          : PhosphorIconsRegular.fileText,
    RDriveFileCategory.archive => PhosphorIconsRegular.fileZip,
    RDriveFileCategory.other => PhosphorIconsRegular.file,
  };
}

class RDriveFileIcon extends StatelessWidget {
  const RDriveFileIcon({
    super.key,
    required this.name,
    this.isFolder = false,
    this.size = 40,
    this.iconSize,
  });

  final String name;
  final bool isFolder;
  final double size;
  final double? iconSize;

  @override
  Widget build(BuildContext context) {
    final colors = RDriveColors.of(context);
    final category = fileCategoryFor(name, isFolder: isFolder);
    final color = fileCategoryColor(category, colors);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: color.withValues(alpha: isDark ? 0.18 : 0.12),
        borderRadius: BorderRadius.circular(size * 0.28),
      ),
      alignment: Alignment.center,
      child: Icon(
        fileCategoryIcon(name, category),
        size: iconSize ?? size * 0.52,
        color: color,
      ),
    );
  }
}
