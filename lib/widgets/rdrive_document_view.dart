import 'package:flutter_highlight/flutter_highlight.dart';
import 'package:flutter_highlight/themes/atom-one-dark.dart';
import 'package:flutter_highlight/themes/github.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:rdrive_app/widgets/rdrive_material.dart';

import '../theme/rdrive_colors.dart';
import '../theme/rdrive_icons.dart';
import 'rdrive_file_icon.dart';

bool isMarkdownFile(String name) {
  final ext = fileExtension(name);
  return ext == 'md' || ext == 'markdown';
}

const _highlightAliases = <String, String>{
  'ts': 'typescript',
  'tsx': 'typescript',
  'js': 'javascript',
  'jsx': 'javascript',
  'mjs': 'javascript',
  'cjs': 'javascript',
  'rs': 'rust',
  'py': 'python',
  'kt': 'kotlin',
  'kts': 'kotlin',
  'sh': 'bash',
  'zsh': 'bash',
  'yml': 'yaml',
  'html': 'xml',
  'htm': 'xml',
  'svg': 'xml',
  'vue': 'xml',
  'svelte': 'xml',
  'cc': 'cpp',
  'cxx': 'cpp',
  'hpp': 'cpp',
  'hh': 'cpp',
  'cs': 'csharp',
  'rb': 'ruby',
  'toml': 'ini',
  'md': 'markdown',
  'markdown': 'markdown',
  'txt': 'plaintext',
  'text': 'plaintext',
  'log': 'plaintext',
};

String normalizeHighlightLanguage(String? value) {
  final normalized = (value ?? '').trim().toLowerCase();
  if (normalized.isEmpty) return 'plaintext';
  return _highlightAliases[normalized] ?? normalized;
}

String highlightLanguageForName(String name) {
  final lower = name.toLowerCase();
  if (lower == 'dockerfile') return 'dockerfile';
  if (lower == 'makefile') return 'makefile';
  return normalizeHighlightLanguage(fileExtension(name));
}

String _languageLabel(String language) {
  return switch (language) {
    'typescript' => 'TypeScript',
    'javascript' => 'JavaScript',
    'rust' => 'Rust',
    'python' => 'Python',
    'kotlin' => 'Kotlin',
    'bash' => 'Shell',
    'csharp' => 'C#',
    'cpp' => 'C++',
    'plaintext' => '纯文本',
    _ =>
      language.isEmpty
          ? '代码'
          : '${language[0].toUpperCase()}${language.substring(1)}',
  };
}

class RDriveCodeBlock extends StatelessWidget {
  const RDriveCodeBlock({
    super.key,
    required this.source,
    this.language,
    this.title,
    this.showHeader = true,
  });

  final String source;
  final String? language;
  final String? title;
  final bool showHeader;

  @override
  Widget build(BuildContext context) {
    final colors = RDriveColors.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final effectiveLanguage = normalizeHighlightLanguage(language);
    final background = isDark
        ? const Color(0xFF11141A)
        : const Color(0xFFF7F8FA);
    final theme = Map<String, TextStyle>.from(
      isDark ? atomOneDarkTheme : githubTheme,
    );
    theme['root'] = (theme['root'] ?? const TextStyle()).copyWith(
      backgroundColor: background,
      color: isDark ? const Color(0xFFE6EDF3) : const Color(0xFF24292F),
    );
    final headerLabel = title ?? _languageLabel(effectiveLanguage);
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: colors.border.withValues(alpha: 0.9)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (showHeader)
            Container(
              height: 34,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(
                border: Border(
                  bottom: BorderSide(
                    color: colors.border.withValues(alpha: 0.72),
                  ),
                ),
              ),
              child: Row(
                children: [
                  Icon(
                    PhosphorIconsRegular.fileCode,
                    size: 14,
                    color: colors.mutedForeground,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      headerLabel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w500,
                        color: colors.mutedForeground,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          SelectionArea(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: HighlightView(
                source,
                language: effectiveLanguage,
                theme: theme,
                padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
                textStyle: const TextStyle(
                  fontFamily: 'Menlo',
                  fontFamilyFallback: ['monospace', 'Courier'],
                  fontSize: 12.5,
                  height: 1.58,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class RDriveMarkdownView extends StatelessWidget {
  const RDriveMarkdownView({super.key, required this.data});

  final String data;

  @override
  Widget build(BuildContext context) {
    final colors = RDriveColors.of(context);
    final body = TextStyle(
      fontSize: 14,
      height: 1.72,
      color: colors.foreground,
    );
    return MarkdownBody(
      data: data,
      selectable: true,
      styleSheet: MarkdownStyleSheet(
        p: body,
        pPadding: const EdgeInsets.only(bottom: 10),
        a: TextStyle(
          color: colors.primary,
          fontWeight: FontWeight.w500,
          decoration: TextDecoration.underline,
          decorationColor: colors.primary.withValues(alpha: 0.55),
        ),
        em: body.copyWith(fontStyle: FontStyle.italic),
        strong: body.copyWith(fontWeight: FontWeight.w700),
        del: body.copyWith(decoration: TextDecoration.lineThrough),
        h1: body.copyWith(
          fontSize: 25,
          fontWeight: FontWeight.w700,
          height: 1.3,
          letterSpacing: -0.3,
        ),
        h1Padding: const EdgeInsets.only(top: 4, bottom: 12),
        h2: body.copyWith(
          fontSize: 21,
          fontWeight: FontWeight.w700,
          height: 1.35,
        ),
        h2Padding: const EdgeInsets.only(top: 8, bottom: 10),
        h3: body.copyWith(
          fontSize: 17,
          fontWeight: FontWeight.w700,
          height: 1.4,
        ),
        h3Padding: const EdgeInsets.only(top: 6, bottom: 8),
        h4: body.copyWith(fontSize: 15, fontWeight: FontWeight.w700),
        h4Padding: const EdgeInsets.only(top: 4, bottom: 6),
        h5: body.copyWith(fontSize: 14, fontWeight: FontWeight.w700),
        h5Padding: const EdgeInsets.only(top: 2, bottom: 4),
        h6: body.copyWith(
          fontSize: 13,
          fontWeight: FontWeight.w700,
          color: colors.mutedForeground,
        ),
        h6Padding: const EdgeInsets.only(top: 2, bottom: 4),
        code: TextStyle(
          fontFamily: 'Menlo',
          fontFamilyFallback: const ['monospace', 'Courier'],
          fontSize: 12.5,
          height: 1.45,
          color: colors.foreground,
          backgroundColor: colors.muted,
        ),
        blockquote: body.copyWith(
          fontSize: 13.5,
          color: colors.mutedForeground,
        ),
        blockquotePadding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
        blockquoteDecoration: BoxDecoration(
          color: colors.muted.withValues(alpha: 0.56),
          borderRadius: BorderRadius.circular(6),
          border: Border(
            left: BorderSide(
              color: colors.primary.withValues(alpha: 0.65),
              width: 3,
            ),
          ),
        ),
        codeblockPadding: EdgeInsets.zero,
        codeblockDecoration: const BoxDecoration(),
        blockSpacing: 10,
        listIndent: 24,
        listBullet: body.copyWith(fontSize: 13, color: colors.mutedForeground),
        listBulletPadding: const EdgeInsets.only(right: 8),
        checkbox: TextStyle(color: colors.primary, fontSize: 15),
        tableHead: body.copyWith(fontSize: 12.5, fontWeight: FontWeight.w600),
        tableBody: body.copyWith(fontSize: 12.5, height: 1.5),
        tableHeadAlign: TextAlign.left,
        tableColumnWidth: const IntrinsicColumnWidth(),
        tableBorder: TableBorder.all(color: colors.border, width: 0.8),
        tableHeadCellsDecoration: BoxDecoration(
          color: colors.muted.withValues(alpha: 0.72),
        ),
        tableCellsPadding: const EdgeInsets.symmetric(
          horizontal: 10,
          vertical: 8,
        ),
        tableHeadCellsPadding: const EdgeInsets.symmetric(
          horizontal: 10,
          vertical: 8,
        ),
        horizontalRuleDecoration: BoxDecoration(
          border: Border(top: BorderSide(color: colors.border, width: 1)),
        ),
      ),
      builders: {'pre': _MarkdownCodeBlockBuilder()},
    );
  }
}

class _MarkdownCodeBlockBuilder extends MarkdownElementBuilder {
  @override
  bool isBlockElement() => true;

  @override
  Widget? visitElementAfterWithContext(
    BuildContext context,
    md.Element element,
    TextStyle? preferredStyle,
    TextStyle? parentStyle,
  ) {
    String? language;
    String? source;
    for (final child in element.children ?? const <md.Node>[]) {
      if (child is! md.Element || child.tag != 'code') continue;
      source = child.textContent;
      final classes = child.attributes['class'] ?? '';
      final match = RegExp(r'(?:^|\s)language-([^\s]+)').firstMatch(classes);
      language = match?.group(1);
      break;
    }
    source ??= element.textContent;
    if (source.endsWith('\n')) {
      source = source.substring(0, source.length - 1);
    }
    final normalized = normalizeHighlightLanguage(language);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: RDriveCodeBlock(
        source: source,
        language: normalized,
        title: _languageLabel(normalized),
      ),
    );
  }
}
