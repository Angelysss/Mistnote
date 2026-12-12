// SPDX-FileCopyrightText: 2026 CikeSeven
// SPDX-License-Identifier: MIT
// Adapted from DSH Go markdown_body.dart, 2026-12-12. Document styles only.
import 'package:flutter/material.dart';
import 'package:gpt_markdown/gpt_markdown.dart';

import 'typography.dart';
import 'shapes.dart';
import 'semantic_colors.dart';

final _cache = Expando<GptMarkdownThemeData>();
GptMarkdownThemeData markdownStyle(ThemeData theme) => _cache[theme] ??= _make(theme);
GptMarkdownThemeData _make(ThemeData theme) {
  final colors = theme.colorScheme;
  final dsh = theme.extension<DshColors>()!;
  final linkColor = colors.primary;
  TextStyle heading(double size, {double height = 1.45}) => TextStyle(
    fontSize: size,
    fontWeight: FontWeight.w600,
    height: height,
    color: colors.onSurface,
    leadingDistribution: TextLeadingDistribution.even,
  );
  return GptMarkdownThemeData(
    brightness: theme.brightness,
    h1: heading(20, height: 1.4),
    h2: heading(18, height: 1.4),
    h3: heading(16.5),
    h4: heading(16),
    h5: heading(15),
    h6: heading(15),
    hrLineThickness: 0.5,
    hrLineColor: colors.outlineVariant,
    hrLinePadding: const EdgeInsets.symmetric(vertical: 12),
    linkColor: linkColor,
    linkHoverColor: linkColor,
    autoAddDividerLineAfterH1: false,
    inlineCode: InlineCodeStyle(
      fontFamily: AppType.monoFamily,
      fontFamilyFallback: AppType.monoFallback,
      fontSizeFactor: 0.875,
      color: dsh.codeWellFg,
      backgroundColor: dsh.codeWellBg,
      borderColor: dsh.codeWellBorder,
      borderWidth: 0.5,
      borderRadius: const Radius.circular(AppShape.xs),
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
    ),
    styleSheet: GptMarkdownStyleSheet(
      blockQuote: BlockQuoteStyle(
        barWidth: 3,
        barColor: colors.outlineVariant,
        barRadius: const Radius.circular(2),
        textStyle: TextStyle(color: colors.onSurfaceVariant),
      ),
      list: ListStyle(
        bulletColor: colors.onSurfaceVariant,
        bulletSize: 5,
        markerTextStyle: TextStyle(color: colors.onSurfaceVariant),
      ),
      highlight: HighlightStyle(backgroundColor: dsh.warningContainer, color: dsh.onWarningContainer),
      link: LinkStyle(
        color: linkColor,
        hoverColor: linkColor,
        decoration: TextDecoration.underline,
        decorationThickness: 0.6,
      ),
      hr: HrStyle(thickness: 0.5, color: colors.outlineVariant),
      // 表格:细线网格、方角、表头加粗;列宽随内容,但单列
      // 不超过 [260](长文字在列内换行),整表放不下时横向滚动。
      // 方角:表头与隔行的底色是矩形填充,没有跟着圆角裁剪(gpt_markdown
      // 1.4.0),圆角会让四角露出方形色块;上游修好后可换回 AppShape.md。
      table: TableStyle(
        // 比代码井的描边重一点:深色下行线也要看得见。
        borderColor: colors.onSurface.withValues(alpha: theme.brightness == Brightness.dark ? 0.18 : 0.14),
        borderWidth: 0.5,
        borderRadius: Radius.zero,
        headerBackground: dsh.codeWellHeader,
        rowStripeColor: colors.onSurface.withValues(alpha: theme.brightness == Brightness.dark ? .06 : .05),
        cellPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        columnWidth: const _CappedIntrinsicColumnWidth(260),
        overflow: TableOverflow.scroll,
      ),
    ),
  );
}

/// Content-sized like an intrinsic column, bounded by the chat's width limit.
class _CappedIntrinsicColumnWidth extends TableColumnWidth {
  const _CappedIntrinsicColumnWidth(this.limit);

  final double limit;

  double _widest(Iterable<RenderBox> cells, double Function(RenderBox) measure) {
    var widest = 0.0;
    for (final cell in cells) {
      final width = measure(cell);
      if (width >= limit) return limit;
      if (width > widest) widest = width;
    }
    return widest;
  }

  @override
  double minIntrinsicWidth(Iterable<RenderBox> cells, double containerWidth) =>
      _widest(cells, (cell) => cell.getMinIntrinsicWidth(double.infinity));

  @override
  double maxIntrinsicWidth(Iterable<RenderBox> cells, double containerWidth) =>
      _widest(cells, (cell) => cell.getMaxIntrinsicWidth(double.infinity));
}
