import 'dart:math' as math;

import 'package:flutter/services.dart';

typedef Heading = ({int offset, int level, String label});
typedef Slice = ({int start, int end});

class MarkdownIndex {
  final List<Heading> headings = [];
  final List<PipeTable> tables = [];
  static final fence = RegExp(r'^ {0,3}(`{3,}|~{3,})(.*)$');
  static final heading = RegExp(r'^ {0,3}(#{1,6})[ \t]+(.+?)\s*$');
  static final underline = RegExp(r'^ {0,3}(=+|-+)\s*$');

  MarkdownIndex(String text) {
    final lines = text.split('\n');
    int offset = 0;
    String? marker;
    var plain = false;
    for (int i = 0; i < lines.length; i++) {
      final line = lines[i];
      final at = offset;
      offset += line.length + 1;
      final f = fence.firstMatch(line);
      if (marker != null) {
        if (f != null && f[1]!.startsWith(marker) && f[2]!.trim().isEmpty) marker = null;
        continue;
      }
      if (f != null) {
        marker = f[1];
        plain = false;
        continue;
      }
      final h = heading.firstMatch(line);
      if (h != null) {
        headings.add((
          offset: at,
          level: h[1]!.length,
          label: h[2]!.replaceFirst(RegExp(r'\s+#+$'), '').trim(),
        ));
        plain = false;
        continue;
      }
      if (plain && underline.hasMatch(line)) {
        headings.add((
          offset: at - lines[i - 1].length - 1,
          level: line.contains('=') ? 1 : 2,
          label: lines[i - 1].trim(),
        ));
        plain = false;
        continue;
      }
      if (line.contains('|') && i + 1 < lines.length && lines[i + 1].contains('-')) {
        final grid = PipeTable.parse(lines, i, at);
        if (grid != null) {
          tables.add(grid);
          i += grid.rows.length - 1;
          offset = grid.end + 1;
          plain = false;
          continue;
        }
      }
      plain = line.trim().isNotEmpty && !line.startsWith('    ');
    }
  }
}

enum GridAction { above, below, left, right, removeRow, removeColumn }

/// Source offsets are UTF-16 offsets, as used by TextSelection. Editing one
/// cell never serializes the rest of the table.
class PipeTable {
  final int start, end;
  final List<List<Slice>> rows;
  int get columns => rows.first.length;
  PipeTable(this.start, this.end, this.rows);
  static final _separator = RegExp(r'^:?-+:?$');
  static List<Slice> _cells(String s, int base) {
    final stops = <int>[];
    for (var i = 0; i < s.length; i++) {
      if (s[i] == '\\') {
        i++;
        continue;
      }
      if (s[i] == '|') stops.add(i);
    }
    if (stops.isEmpty) return [];
    if (s.substring(0, stops.first).trim().isNotEmpty) stops.insert(0, -1);
    if (s.substring(stops.last + 1).trim().isNotEmpty) stops.add(s.length);
    final cells = <Slice>[];
    for (var j = 0; j < stops.length - 1; j++) {
      int a = stops[j] + 1, b = stops[j + 1];
      while (a < b && s[a].trim().isEmpty) {
        a++;
      }
      while (b > a && s[b - 1].trim().isEmpty) {
        b--;
      }
      cells.add((start: base + a, end: base + b));
    }
    return cells;
  }

  static PipeTable? parse(List<String> lines, int i, int start) {
    final first = _cells(lines[i], start);
    final rule = _cells(lines[i + 1], 0);
    if (first.isEmpty ||
        first.length != rule.length ||
        rule.any((c) => !_separator.hasMatch(lines[i + 1].substring(c.start, c.end)))) {
      return null;
    }
    final rows = [first];
    int end = start + lines[i].length;
    for (int j = i + 1; j < lines.length; j++) {
      if (MarkdownIndex.fence.hasMatch(lines[j]) || MarkdownIndex.heading.hasMatch(lines[j])) break;
      final cells = _cells(lines[j], end + 1);
      if (cells.isEmpty) break;
      rows.add(cells);
      end += 1 + lines[j].length;
    }
    return PipeTable(start, end, rows);
  }

  String cell(String source, int r, int c) {
    if (c >= rows[r].length) return '';
    final s = rows[r][c];
    return source.substring(s.start, s.end).replaceAll(r'\|', '|');
  }

  String edit(String source, int r, int c, String value) {
    final safe = value.replaceAll(RegExp(r'[\r\n]+'), '<br>').replaceAll('|', r'\|');
    if (c >= rows[r].length) {
      final data = _matrix(source);
      data[r][c] = safe;
      return _serialize(data);
    }
    final pos = rows[r][c];
    return source.substring(start, end).replaceRange(pos.start - start, pos.end - start, safe);
  }

  List<List<String>> _matrix(String source) {
    final n = rows.map((row) => row.length).reduce(math.max);
    return [
      for (final row in rows)
        [
          for (final span in row) source.substring(span.start, span.end),
          for (int i = row.length; i < n; i++) '',
        ],
    ];
  }

  String _serialize(List<List<String>> data) => data.map((row) => '| ${row.join(" | ")} |').join('\n');

  String change(String source, int r, int c, GridAction action) {
    final data = _matrix(source);
    switch (action) {
      case GridAction.above:
      case GridAction.below:
        data.insert(
          math.max(2, r + (action == GridAction.below ? 1 : 0)),
          List.filled(data[0].length, '', growable: true),
        );
      case GridAction.left:
      case GridAction.right:
        for (var j = 0; j < data.length; j++) {
          data[j].insert(c + (action == GridAction.right ? 1 : 0), j == 1 ? '---' : '');
        }
      case GridAction.removeColumn:
        if (columns > 1) {
          for (final row in data) {
            row.removeAt(c);
          }
        }
      case GridAction.removeRow:
        if (r > 1) data.removeAt(r);
    }
    return _serialize(data);
  }
}

typedef Revision = ({String text, int caret});

class DocumentBuffer {
  String text;
  int caret = 0;
  final void Function(String) onChange;
  final List<Revision> _past = [], _future = [];
  DateTime? _last;
  Object? _owner;
  DocumentBuffer(this.text, this.onChange);
  late MarkdownIndex index = MarkdownIndex(text);
  Revision get _now => (text: text, caret: caret);
  bool get canUndo => _past.isNotEmpty;
  bool get canRedo => _future.isNotEmpty;

  void replace(int start, int end, String value, {int? cursor, Object? owner}) {
    final updated = text.replaceRange(start, end, value);
    if (text == updated) return;
    final now = DateTime.now();
    if (owner == null || owner != _owner || _last == null || now.difference(_last!).inMilliseconds > 600) {
      _past.add(_now);
      if (_past.length > 80) _past.removeAt(0);
    }
    _last = now;
    _owner = owner;
    _future.clear();
    _apply((text: updated, caret: cursor ?? start + value.length));
  }

  void undo() => _restore(_past, _future);
  void redo() => _restore(_future, _past);
  void _restore(List<Revision> from, List<Revision> to) {
    if (from.isEmpty) return;
    to.add(_now);
    _owner = null;
    _apply(from.removeLast());
  }

  void _apply(Revision revision) {
    text = revision.text;
    caret = revision.caret.clamp(0, text.length);
    index = MarkdownIndex(text);
    onChange(text);
  }
}

TextEditingValue formatSelection(TextEditingValue old, String prefix, [String suffix = '']) {
  final s = old.selection;
  final a = s.isValid ? s.start : old.text.length;
  final b = s.isValid ? s.end : a;
  return TextEditingValue(
    text: old.text.replaceRange(a, b, '$prefix${old.text.substring(a, b)}$suffix'),
    selection: TextSelection(baseOffset: a + prefix.length, extentOffset: b + prefix.length),
  );
}
