import 'package:flutter/material.dart';

import 'document.dart';
import 'mist.dart';

/// Keep the original UTF-16 text in the IME. Only the paint of a delimiter
/// changes, so selecting and copying still refer to the underlying source.
class LiveText extends TextEditingController {
  LiveText(String text) : super(text: text);
  bool active = false;
  static final token = RegExp(r'(!?\[[^\]\n]*\]\([^)]+\))|(\*\*|__|~~|`|\*|_)(.+?)\2');
  static final list = RegExp(r'^(\s*)([-*+]|\d+[.)]) +(\[[ xX]\] +)?');
  static const hidden = TextStyle(fontSize: .01, letterSpacing: 0, height: 1, color: Colors.transparent);

  @override
  TextSpan buildTextSpan({required BuildContext context, TextStyle? style, required bool withComposing}) {
    final composing = withComposing && value.isComposingRangeValid && !value.composing.isCollapsed
        ? value.composing
        : TextRange.empty;
    final theme = Theme.of(context);
    final mark = TextStyle(
      color: theme.colorScheme.primary.withValues(alpha: .76),
      fontWeight: FontWeight.w400,
    );
    final code = TextStyle(
      color: DshColors.of(context).codeWellFg,
      backgroundColor: DshColors.of(context).codeWellBg,
      fontFamily: AppType.monoFamily,
      fontSize: 14,
    );
    final children = <InlineSpan>[];
    int absolute = 0;
    void add(String s, [TextStyle? t]) {
      if (s.isEmpty) return;
      final a = (composing.start - absolute).clamp(0, s.length);
      final b = (composing.end - absolute).clamp(0, s.length);
      absolute += s.length;
      if (a == b) {
        children.add(TextSpan(text: s, style: t));
        return;
      }
      if (a > 0) children.add(TextSpan(text: s.substring(0, a), style: t));
      children.add(
        TextSpan(
          text: s.substring(a, b),
          style: (t ?? const TextStyle()).copyWith(decoration: TextDecoration.underline),
        ),
      );
      if (b < s.length) children.add(TextSpan(text: s.substring(b), style: t));
    }

    bool at(int start, int end) =>
        active && selection.isValid && selection.end >= start && selection.start <= end;
    int offset = 0;
    String? fence;
    for (final line in text.split('\n')) {
      final start = offset;
      offset += line.length + 1;
      if (start > 0) add('\n');
      final f = MarkdownIndex.fence.firstMatch(line);
      if (f != null || fence != null) {
        final closing = fence != null && f != null && f[1]!.startsWith(fence) && f[2]!.trim().isEmpty;
        if (f != null && (fence == null || closing)) {
          add(line, at(start, offset - 1) ? mark : hidden);
          fence = closing ? null : f[1];
        } else {
          add(line, code);
        }
        continue;
      }
      int from = 0;
      TextStyle? base;
      final heading = MarkdownIndex.heading.firstMatch(line);
      if (heading != null) {
        final level = heading[1]!.length;
        base = TextStyle(
          fontSize: const [20.0, 18.0, 16.5, 16.0, 15.0, 15.0][level - 1],
          fontWeight: FontWeight.w600,
          height: 1.55,
        );
        from = line.indexOf(heading[2]!, line.indexOf('#') + level);
        add(line.substring(0, from), at(start, offset - 1) ? mark : hidden);
      } else if (line.startsWith('> ')) {
        from = 2;
        add('> ', at(start, offset - 1) ? mark : TextStyle(color: theme.colorScheme.primary));
        base = TextStyle(color: theme.colorScheme.onSurfaceVariant);
      } else if (list.firstMatch(line) case final item?) {
        from = item.end;
        add(
          line.substring(0, from),
          at(start, offset - 1) ? mark : TextStyle(color: theme.colorScheme.onSurfaceVariant),
        );
      }
      for (final m in token.allMatches(line, from)) {
        add(line.substring(from, m.start), base);
        final tags = at(start + m.start, start + m.end) ? mark : hidden;
        if (m[1] != null) {
          final middle = m[1]!.indexOf('](');
          final a = m[1]!.startsWith('!') ? 2 : 1;
          add(m[1]!.substring(0, a), tags);
          add(
            m[1]!.substring(a, middle),
            (base ?? const TextStyle()).copyWith(
              color: theme.colorScheme.primary,
              decoration: TextDecoration.underline,
            ),
          );
          add(m[1]!.substring(middle), tags);
        } else {
          final format = switch (m[2]) {
            '**' || '__' => const TextStyle(fontWeight: FontWeight.bold),
            '~~' => const TextStyle(decoration: TextDecoration.lineThrough),
            '`' => code,
            _ => const TextStyle(fontStyle: FontStyle.italic),
          };
          add(m[2]!, tags);
          add(m[3]!, base?.merge(format) ?? format);
          add(m[2]!, tags);
        }
        from = m.end;
      }
      add(line.substring(from), base);
    }
    return TextSpan(style: style, children: children);
  }
}
