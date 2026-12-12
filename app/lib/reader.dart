import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:gpt_markdown/gpt_markdown.dart';
import 'package:url_launcher/url_launcher.dart';

import 'document.dart';
import 'dsh/edge_fade.dart';
import 'dsh/markdown_style.dart';
import 'dsh/math_syntax.dart';
import 'dsh/table_syntax.dart';
import 'mist.dart';
import 'storage.dart';

class Reader extends StatelessWidget {
  final DocumentBuffer buffer;
  final Note note;
  final Map<int, GlobalKey> anchors;
  final ValueChanged<String> open;
  const Reader({
    super.key,
    required this.buffer,
    required this.note,
    required this.anchors,
    required this.open,
  });

  void link(BuildContext context, String url) {
    final uri = Uri.tryParse(url);
    if (uri == null) return;
    if (['https', 'http', 'mailto'].contains(uri.scheme)) {
      launchUrl(uri, mode: LaunchMode.externalApplication);
    } else if (uri.path.isEmpty && uri.hasFragment) {
      for (final h in buffer.index.headings) {
        if (h.label == uri.fragment || h.label.toLowerCase().replaceAll(' ', '-') == uri.fragment) {
          final target = anchors[h.offset]?.currentContext;
          if (target != null) Scrollable.ensureVisible(target, alignment: .15);
          break;
        }
      }
    } else {
      final path = relativeFile(note.path, url);
      if (path != null && markdownExt.hasMatch(path)) open(path);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final style = AppType.chatBody(context, color: theme.colorScheme.onSurface);
    final offsets = {
      0,
      for (final h in buffer.index.headings) h.offset,
      for (final t in buffer.index.tables) t.start,
      buffer.text.length,
    }.toList()..sort();
    return GptMarkdownTheme(
      gptThemeData: markdownStyle(theme),
      child: ScrollConfiguration(
        behavior: const EdgeFadeScrollBehavior(),
        child: SelectionArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (int i = 0; i < offsets.length - 1; i++)
                RepaintBoundary(
                  key: anchors.putIfAbsent(offsets[i], GlobalKey.new),
                  child: Padding(
                    padding: EdgeInsets.only(top: i == 0 ? 0 : 18),
                    child: GptMarkdown(
                      prepareTables(
                        normalizeMath(buffer.text.substring(offsets[i], offsets[i + 1]).trimRight()),
                      ),
                      style: style,
                      followLinkColor: false,
                      onLinkTap: (url, title) => link(context, url),
                      imageBuilder: (c, url, w, h) =>
                          _Picture(key: ValueKey(url), note: note, url: url, width: w, height: h),
                      codeBuilder: (c, lang, text, closed) => _Code(lang, text),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Code extends StatelessWidget {
  final String lang, text;
  const _Code(this.lang, this.text);
  @override
  Widget build(BuildContext context) {
    final colors = DshColors.of(context);
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: colors.codeWellBg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: colors.codeWellBorder, width: .5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ColoredBox(
            color: colors.codeWellHeader,
            child: Padding(
              padding: const EdgeInsets.only(left: 14),
              child: Row(
                children: [
                  Expanded(
                    child: Text(lang.isEmpty ? '代码' : lang, style: Theme.of(context).textTheme.labelMedium),
                  ),
                  tool(DshGlyphs.copy, '复制代码', () {
                    Clipboard.setData(ClipboardData(text: text));
                    notice(context, '已复制');
                  }, size: 18),
                ],
              ),
            ),
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.all(14),
            child: Text(
              text.trimRight(),
              style: TextStyle(
                fontFamily: AppType.monoFamily,
                fontSize: 14,
                height: 1.55,
                color: colors.codeWellFg,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Picture extends StatefulWidget {
  final Note note;
  final String url;
  final double? width, height;
  const _Picture({super.key, required this.note, required this.url, this.width, this.height});
  @override
  State<_Picture> createState() => _PictureState();
}

class _PictureState extends State<_Picture> {
  late final Future<ImageProvider?> image = load();
  Future<ImageProvider?> load() async {
    final uri = Uri.tryParse(widget.url);
    if (uri == null) return null;
    if (uri.scheme == 'https') return NetworkImage(uri.toString());
    if (uri.scheme == 'data') return MemoryImage(uri.data!.contentAsBytes());
    final path = relativeFile(widget.note.path, widget.url);
    return path == null ? null : MemoryImage(await widget.note.files.read(path));
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<ImageProvider?>(
    future: image,
    builder: (c, s) {
      if (s.connectionState != ConnectionState.done) return const SizedBox(height: 40);
      final provider = s.data;
      const broken = Icon(DshGlyphs.imageBroken);
      if (provider == null) return broken;
      return GestureDetector(
        onTap: () => showDialog<void>(
          context: c,
          builder: (c) => GestureDetector(
            onTap: () => Navigator.pop(c),
            child: InteractiveViewer(
              maxScale: 6,
              child: Image(image: provider, errorBuilder: (_, _, _) => broken),
            ),
          ),
        ),
        child: Image(
          image: provider,
          width: widget.width,
          height: widget.height,
          fit: BoxFit.contain,
          errorBuilder: (_, _, _) => broken,
        ),
      );
    },
  );
}
