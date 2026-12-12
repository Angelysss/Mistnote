import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import 'document.dart';
import 'dsh/edge_fade.dart';
import 'live_text.dart';
import 'mist.dart';

class Editor extends StatefulWidget {
  final DocumentBuffer buffer;
  final bool source;
  const Editor({super.key, required this.buffer, required this.source});
  @override
  State<Editor> createState() => EditorState();
}

class EditorState extends State<Editor> {
  final fields = <GlobalKey<_BlockState>>[];
  final grids = <GlobalKey<_GridState>>[];
  DocumentBuffer get buffer => widget.buffer;
  List<PipeTable> get tables => widget.source ? [] : buffer.index.tables;
  _BlockState? get _active =>
      fields.map((k) => k.currentState).whereType<_BlockState>().where((s) => s.focus.hasFocus).firstOrNull;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) focusAt(buffer.caret);
    });
  }

  void focusAt(int at) {
    buffer.caret = at.clamp(0, buffer.text.length);
    for (final (i, table) in tables.indexed) {
      if (at >= table.start && at < table.end) {
        grids[i].currentState?.selectAt(at);
        return;
      }
    }
    for (final key in fields) {
      final state = key.currentState;
      if (state != null && at >= state.widget.start && at <= state.widget.end) {
        state.place(at - state.widget.start);
        return;
      }
    }
  }

  void history(bool redo) {
    if (redo) {
      buffer.redo();
    } else {
      buffer.undo();
    }
    setState(() {});
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) focusAt(buffer.caret);
    });
  }

  void format(String prefix, [String suffix = '']) {
    final block = _active;
    if (block != null) {
      final original = tables.length;
      block.format(prefix, suffix);
      if (tables.length > original) {
        final at = tables.lastWhere((t) => t.start <= buffer.caret, orElse: () => tables.first).start;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) focusAt(at);
        });
      }
    } else {
      for (final key in grids) {
        final g = key.currentState;
        if (g != null && g.focus.hasFocus) {
          g.format(prefix, suffix);
          return;
        }
      }
      focusAt(buffer.caret);
      _active?.format(prefix, suffix);
    }
  }

  @override
  Widget build(BuildContext context) {
    final list = tables;
    while (fields.length <= list.length) {
      fields.add(GlobalKey<_BlockState>());
    }
    while (grids.length < list.length) {
      grids.add(GlobalKey<_GridState>());
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (int i = 0; i <= list.length; i++) ...[
          _Block(
            key: fields[i],
            buffer: buffer,
            start: i == 0 ? 0 : list[i - 1].end,
            end: i == list.length ? buffer.text.length : list[i].start,
            source: widget.source,
            changed: () => setState(() {}),
          ),
          if (i < list.length)
            _Grid(key: grids[i], buffer: buffer, table: list[i], changed: () => setState(() {})),
        ],
      ],
    );
  }
}

class _Block extends StatefulWidget {
  final DocumentBuffer buffer;
  final int start, end;
  final bool source;
  final VoidCallback changed;
  const _Block({
    required super.key,
    required this.buffer,
    required this.start,
    required this.end,
    required this.source,
    required this.changed,
  });
  @override
  State<_Block> createState() => _BlockState();
}

class _BlockState extends State<_Block> {
  final focus = FocusNode();
  String get value => widget.buffer.text.substring(widget.start, widget.end);
  late final TextEditingController ctrl = widget.source
      ? TextEditingController(text: value)
      : LiveText(value);
  bool updating = false;
  late String previous;
  @override
  void initState() {
    super.initState();
    previous = value;
    ctrl.addListener(listen);
    focus.addListener(() {
      if (ctrl is LiveText) {
        setState(() => (ctrl as LiveText).active = focus.hasFocus);
      }
    });
  }

  void listen() {
    if (updating || !mounted) return;
    final at = widget.start + ctrl.selection.extentOffset.clamp(0, ctrl.text.length);
    if (ctrl.text != previous) {
      final end = widget.start + previous.length;
      previous = ctrl.text;
      widget.buffer.replace(widget.start, end, ctrl.text, cursor: at, owner: ctrl);
      widget.changed();
    } else if (focus.hasFocus) {
      widget.buffer.caret = at;
    }
  }

  @override
  void didUpdateWidget(_Block oldWidget) {
    super.didUpdateWidget(oldWidget);
    previous = value;
    if (ctrl.text != value) {
      updating = true;
      ctrl.value = TextEditingValue(
        text: value,
        selection: TextSelection.collapsed(
          offset: (widget.buffer.caret - widget.start).clamp(0, value.length),
        ),
      );
      updating = false;
    }
  }

  void place(int offset) {
    focus.requestFocus();
    ctrl.selection = TextSelection.collapsed(offset: offset.clamp(0, ctrl.text.length));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !focus.hasFocus) return;
      final editable = focus.context?.findAncestorStateOfType<EditableTextState>();
      if (editable != null) {
        editable.bringIntoView(ctrl.selection.extent);
      } else {
        final target = _render(context.findRenderObject());
        if (target != null) {
          target.showOnScreen(rect: target.getLocalRectForCaret(ctrl.selection.extent).inflate(30));
        }
      }
    });
  }

  RenderEditable? _render(RenderObject? object) {
    if (object is RenderEditable) return object;
    RenderEditable? found;
    object?.visitChildren((child) {
      found ??= _render(child);
    });
    return found;
  }

  void format(String prefix, String suffix) {
    final v = ctrl.value;
    if (prefix == 'outdent' ||
        prefix.startsWith('#') ||
        const ['- ', '1. ', '- [ ] ', '> ', '  '].contains(prefix)) {
      final offset = math.max(0, v.selection.start);
      final begin = offset == 0 ? 0 : v.text.lastIndexOf('\n', offset - 1) + 1;
      final line = v.text.substring(begin);
      final match = prefix == 'outdent'
          ? RegExp(r'^ {1,2}').firstMatch(line)
          : prefix.startsWith('#')
          ? RegExp(r'^#{1,6} ').firstMatch(line)
          : null;
      final end = begin + (match?.end ?? 0);
      final p = prefix == 'outdent' ? '' : prefix;
      ctrl.value = TextEditingValue(
        text: v.text.replaceRange(begin, end, p),
        selection: TextSelection.collapsed(
          offset: math.max(begin + p.length, offset + p.length - (end - begin)),
        ),
      );
    } else {
      ctrl.value = formatSelection(v, prefix, suffix);
    }
  }

  @override
  void dispose() {
    ctrl.dispose();
    focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TextField(
    focusNode: focus,
    controller: ctrl,
    decoration: null,
    maxLines: null,
    style: widget.source
        ? const TextStyle(fontFamily: AppType.monoFamily, fontSize: 14, height: 1.6)
        : AppType.chatBody(context),
    keyboardType: TextInputType.multiline,
    scrollPhysics: const NeverScrollableScrollPhysics(),
    autocorrect: false,
    enableSuggestions: !widget.source,
    smartDashesType: SmartDashesType.disabled,
    smartQuotesType: SmartQuotesType.disabled,
    scrollPadding: const EdgeInsets.only(top: 100, bottom: 90),
  );
}

class _Grid extends StatefulWidget {
  final PipeTable table;
  final DocumentBuffer buffer;
  final VoidCallback changed;
  const _Grid({required super.key, required this.table, required this.buffer, required this.changed});
  @override
  State<_Grid> createState() => _GridState();
}

class _GridState extends State<_Grid> {
  final ctrl = TextEditingController();
  final focus = FocusNode();
  final current = GlobalKey();
  final widths = <int, double>{};
  int row = -1, column = -1;
  PipeTable get t => widget.table;
  DocumentBuffer get doc => widget.buffer;
  @override
  void initState() {
    super.initState();
    focus.addListener(() {
      if (!focus.hasFocus && mounted) {
        setState(() {
          row = -1;
          column = -1;
        });
      }
    });
  }

  void selectAt(int at) {
    for (int r = 0; r < t.rows.length; r++) {
      if (r == 1) continue;
      for (int c = 0; c < t.rows[r].length; c++) {
        if (t.rows[r][c].end >= at) {
          select(r, c);
          return;
        }
      }
    }
    select(0, 0);
  }

  void select(int r, int c) {
    final s = t.cell(doc.text, r, c);
    setState(() {
      row = r;
      column = c;
      ctrl.value = TextEditingValue(
        text: s,
        selection: TextSelection.collapsed(offset: s.length),
      );
      doc.caret = c < t.rows[r].length ? t.rows[r][c].start : t.rows[r].last.end;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      focus.requestFocus();
      final anchor = current.currentContext;
      if (anchor != null) {
        Scrollable.ensureVisible(anchor, alignment: .42, duration: const Duration(milliseconds: 160));
      }
    });
  }

  void update(String s) {
    final at = column < t.rows[row].length ? t.rows[row][column].start : t.rows[row].last.end;
    doc.replace(
      t.start,
      t.end,
      t.edit(doc.text, row, column, s),
      cursor: at + s.length,
      owner: (this, row, column),
    );
    widget.changed();
  }

  void format(String prefix, String suffix) {
    if (prefix == 'outdent' || prefix.contains('\n')) {
      notice(context, '请先将光标移到表格外的段落');
      return;
    }
    ctrl.value = formatSelection(ctrl.value, prefix, suffix);
    update(ctrl.text);
  }

  Future<void> menu(int r, int c) async {
    focus.unfocus();
    final action = await sheet<GridAction>(context, (ctx) {
      Widget option(GridAction a, String title, {bool remove = false}) => choice(
        remove ? DshGlyphs.trash : DshGlyphs.plus,
        title,
        () => Navigator.pop(ctx, a),
        danger: remove,
      );
      return group([
        if (r != 0) option(GridAction.above, '在上方插入行'),
        option(GridAction.below, '在下方插入行'),
        option(GridAction.left, '在左侧插入列'),
        option(GridAction.right, '在右侧插入列'),
        if (r > 1) option(GridAction.removeRow, '删除此行', remove: true),
        if (t.columns > 1) option(GridAction.removeColumn, '删除此列', remove: true),
      ]);
    });
    if (!mounted || action == null) return;
    doc.replace(t.start, t.end, t.change(doc.text, r, c, action), cursor: t.start);
    widths.clear();
    row = -1;
    column = -1;
    widget.changed();
  }

  @override
  void dispose() {
    ctrl.dispose();
    focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final style = AppType.chatBody(context);
    final cols = t.rows.map((r) => r.length).reduce(math.max);
    double width(int c) => widths.putIfAbsent(c, () {
      double w = 62;
      for (int r = 0; r < t.rows.length; r++) {
        if (r == 1) continue;
        final p = TextPainter(
          text: TextSpan(text: t.cell(doc.text, r, c), style: style),
          textDirection: TextDirection.ltr,
          textScaler: MediaQuery.textScalerOf(context),
        )..layout();
        w = math.max(w, p.width + 26);
        p.dispose();
        if (w >= 260) return 260;
      }
      return w;
    });
    return HorizontalEdgeFade(
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Table(
          border: TableBorder.all(color: colors.onSurface.withValues(alpha: .17), width: .5),
          columnWidths: {for (int c = 0; c < cols; c++) c: FixedColumnWidth(width(c))},
          defaultVerticalAlignment: TableCellVerticalAlignment.middle,
          children: [
            for (int r = 0; r < t.rows.length; r++)
              if (r != 1)
                TableRow(
                  decoration: BoxDecoration(color: r == 0 ? DshColors.of(context).codeWellHeader : null),
                  children: [
                    for (int c = 0; c < cols; c++)
                      cell(r, c, style.copyWith(fontWeight: r == 0 ? FontWeight.w600 : null)),
                  ],
                ),
          ],
        ),
      ),
    );
  }

  Alignment alignment(int c) {
    final rule = t.cell(doc.text, 1, c);
    if (!rule.endsWith(':')) return Alignment.centerLeft;
    return rule.startsWith(':') ? Alignment.center : Alignment.centerRight;
  }

  Widget cell(int r, int c, TextStyle style) {
    final selected = row == r && column == c;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: selected ? null : () => select(r, c),
      onLongPress: () => menu(r, c),
      child: Container(
        constraints: const BoxConstraints(minHeight: 44),
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
        alignment: alignment(c),
        foregroundDecoration: selected
            ? BoxDecoration(border: Border.all(color: Theme.of(context).colorScheme.primary, width: 1.5))
            : null,
        child: selected
            ? TextField(
                key: current,
                textAlign: alignment(c) == Alignment.centerRight
                    ? TextAlign.right
                    : alignment(c) == Alignment.center
                    ? TextAlign.center
                    : TextAlign.left,
                controller: ctrl,
                focusNode: focus,
                onChanged: update,
                style: style,
                decoration: null,
                maxLines: null,
                keyboardType: TextInputType.text,
                textInputAction: TextInputAction.done,
                scrollPadding: const EdgeInsets.all(80),
              )
            : Text(t.cell(doc.text, r, c), style: style),
      ),
    );
  }
}

class EditBar extends StatelessWidget {
  final EditorState editor;
  const EditBar(this.editor, {super.key});
  @override
  Widget build(BuildContext context) {
    Widget fmt(IconData icon, String label, String left, [String right = '']) =>
        tool(icon, label, () => editor.format(left, right), size: 21);
    return TextFieldTapRegion(
      child: Row(
        children: [
          Expanded(
            child: capsule(
              HorizontalEdgeFade(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      tool(
                        DshGlyphs.arrowCounterClockwise,
                        '撤销',
                        editor.buffer.canUndo ? () => editor.history(false) : null,
                      ),
                      tool(
                        DshGlyphs.arrowClockwise,
                        '重做',
                        editor.buffer.canRedo ? () => editor.history(true) : null,
                      ),
                      tool(Icons.title, '标题', () async {
                        final n = await sheet<int>(
                          context,
                          (c) => group([
                            for (int i = 1; i <= 6; i++)
                              choice(DshGlyphs.textT, '标题 $i', () => Navigator.pop(c, i)),
                          ]),
                        );
                        if (n != null && editor.mounted) editor.format('${'#' * n} ');
                      }),
                      fmt(Icons.format_bold, '加粗', '**', '**'),
                      fmt(Icons.format_italic, '斜体', '*', '*'),
                      fmt(Icons.strikethrough_s, '删除线', '~~', '~~'),
                      fmt(DshGlyphs.listChecks, '任务列表', '- [ ] '),
                      fmt(DshGlyphs.listBullets, '无序列表', '- '),
                      fmt(Icons.format_list_numbered, '有序列表', '1. '),
                      fmt(DshGlyphs.quotes, '引用', '> '),
                      fmt(DshGlyphs.code, '行内代码', '`', '`'),
                      fmt(DshGlyphs.terminalWindow, '代码块', '\n```\n', '\n```\n'),
                      fmt(DshGlyphs.link, '链接', '[', ']()'),
                      fmt(DshGlyphs.image, '图片路径', '![', ']()'),
                      fmt(DshGlyphs.table, '插入表格', '\n\n| 列一 | 列二 |\n| --- | --- |\n|  |  |\n\n'),
                      fmt(DshGlyphs.minus, '分割线', '\n\n---\n\n'),
                      fmt(Icons.format_indent_increase, '增加缩进', '  '),
                      fmt(Icons.format_indent_decrease, '减少缩进', 'outdent'),
                    ],
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          capsule(
            tool(Icons.keyboard_hide_outlined, '收起键盘', () => FocusManager.instance.primaryFocus?.unfocus()),
            circle: true,
          ),
        ],
      ),
    );
  }
}
