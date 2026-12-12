import 'dart:async';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import 'document.dart';
import 'mist.dart';
import 'storage.dart';

class LibraryPanel extends StatelessWidget {
  final Files? files;
  final String? path;
  final int revision;
  final VoidCallback choose, local, nas, settings;
  final ValueChanged<Vault> removeVault;
  final ValueChanged<Item> manage;
  final ValueChanged<String> open;
  final void Function(String?, bool) create;
  const LibraryPanel({
    super.key,
    required this.files,
    required this.path,
    required this.revision,
    required this.choose,
    required this.removeVault,
    required this.settings,
    required this.manage,
    required this.open,
    required this.create,
    required this.local,
    required this.nas,
  });

  @override
  Widget build(BuildContext context) {
    final f = files;
    return SafeArea(
      child: Column(
        children: [
          Expanded(
            child: f == null
                ? Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 18),
                    child: Center(
                      child: SingleChildScrollView(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Align(
                              alignment: Alignment.centerLeft,
                              child: capsule(
                                const Padding(
                                  padding: EdgeInsets.all(16),
                                  child: Icon(DshGlyphs.bookOpen, size: 32),
                                ),
                                circle: true,
                              ),
                            ),
                            const SizedBox(height: 22),
                            Text('打开文档库', style: Theme.of(context).textTheme.headlineLarge),
                            const SizedBox(height: 8),
                            Text(
                              '选择存放 Markdown 文件的目录',
                              style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant),
                            ),
                            const SizedBox(height: 26),
                            group([
                              choice(DshGlyphs.folderOpen, '打开本地目录', local),
                              choice(DshGlyphs.devices, '添加 SMB 共享', nas),
                            ]),
                          ],
                        ),
                      ),
                    ),
                  )
                : FileTree(
                    key: ValueKey((f.vault.id, revision)),
                    files: f,
                    selected: path,
                    onTap: open,
                    onLongPress: manage,
                  ),
          ),
          if (f != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  tool(DshGlyphs.notePencil, '新建文件', () => create(null, false), size: 24),
                  tool(DshGlyphs.folderPlus, '新建文件夹', () => create(null, true), size: 24),
                ],
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 4, 16, 14),
            child: Row(
              children: [
                if (f != null)
                  Expanded(
                    child: InkWell(
                      onTap: choose,
                      onLongPress: () => removeVault(f.vault),
                      borderRadius: BorderRadius.circular(14),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(6, 12, 6, 12),
                        child: Row(
                          children: [
                            Flexible(
                              child: Text(
                                f.vault.name,
                                style: Theme.of(context).textTheme.headlineSmall,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            const SizedBox(width: 6),
                            const Icon(DshGlyphs.caretDown, size: 16),
                          ],
                        ),
                      ),
                    ),
                  )
                else
                  const Spacer(),
                capsule(tool(DshGlyphs.gearSix, '设置', settings), circle: true),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// A long press replaces the list in the same sheet, so there is only one
// drag handle. Cancelling returns to the picker without changing libraries.
Future<Object?> chooseLibrary(BuildContext context, DeviceState device, {Vault? remove}) {
  Vault? target = remove;
  return sheet<Object>(
    context,
    (c) => StatefulBuilder(
      builder: (context, redraw) {
        final selected = target;
        return AnimatedSize(
          alignment: Alignment.bottomCenter,
          curve: Curves.easeOut,
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 150),
          child: selected == null
              ? Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (device.vaults.isNotEmpty) ...[
                      group([
                        for (final vault in device.vaults)
                          choice(
                            vault.remote ? DshGlyphs.devices : DshGlyphs.folder,
                            vault.name,
                            () => Navigator.pop(c, vault),
                            onLongPress: () => redraw(() => target = vault),
                            selected: vault == device.active,
                            detail: vault.remote ? 'SMB · ${vault.info['host']}' : '本地目录',
                          ),
                      ]),
                      const SizedBox(height: 14),
                    ],
                    group([
                      choice(DshGlyphs.folderOpen, '打开本地目录', () => Navigator.pop(c, 'local')),
                      choice(DshGlyphs.devices, '添加 SMB 共享', () => Navigator.pop(c, 'nas')),
                    ]),
                  ],
                )
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text('从雾笺移除「${selected.name}」？', style: Theme.of(c).textTheme.titleLarge),
                    if (selected.remote)
                      Text('SMB · ${selected.info['host']}', style: Theme.of(c).textTheme.bodyMedium),
                    const SizedBox(height: 10),
                    Text(
                      selected.remote
                          ? '雾笺将移除这个库的连接记录和登录信息。NAS 上的文件和文件夹都会保留。'
                          : '将移除此库的记录并释放目录访问权限。手机上的文件和文件夹都会保留。',
                    ),
                    const SizedBox(height: 18),
                    group([
                      choice(
                        DshGlyphs.trash,
                        '删除库',
                        () => Navigator.pop(c, (remove: selected)),
                        danger: true,
                      ),
                    ]),
                    const SizedBox(height: 8),
                    TextButton(
                      onPressed: () {
                        if (remove != null) {
                          Navigator.pop(c);
                        } else {
                          redraw(() => target = null);
                        }
                      },
                      child: const Text('取消'),
                    ),
                  ],
                ),
        );
      },
    ),
  );
}

class FileTree extends StatefulWidget {
  final Files files;
  final String? selected;
  final ValueChanged<String> onTap;
  final ValueChanged<Item>? onLongPress;
  final bool directories;
  const FileTree({
    super.key,
    required this.files,
    required this.onTap,
    this.onLongPress,
    this.selected,
    this.directories = false,
  });
  @override
  State<FileTree> createState() => _FileTreeState();
}

class _FileTreeState extends State<FileTree> with WidgetsBindingObserver {
  final errors = <String, Object>{};
  late final expanded = widget.directories ? <String>{} : widget.files.vault.expanded;
  DirectoryCache get cache => widget.files.vault.directories;
  Timer? _poll;
  Timer? _slow;
  bool _waitingForRoot = false;
  bool _paused = false;
  Future<void>? _refreshing;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (cache[''] == null && widget.files.vault.remote) {
      _slow = Timer(const Duration(seconds: 1), () {
        if (mounted && cache[''] == null && errors.isEmpty) setState(() => _waitingForRoot = true);
      });
    }
    unawaited(_refresh(first: true));
    if (!widget.directories) {
      _poll = Timer.periodic(const Duration(seconds: 20), (_) {
        if (!_paused && ModalRoute.isCurrentOf(context) == true) unawaited(_refresh());
      });
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _paused = state != AppLifecycleState.resumed;
    if (!_paused) unawaited(_refresh());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _poll?.cancel();
    _slow?.cancel();
    super.dispose();
  }

  Future<void> _refresh({bool first = false}) =>
      _refreshing ??= _load('', first: first).whenComplete(() => _refreshing = null);

  Future<void> _load(String dir, {bool first = false}) async {
    if (!mounted || _paused) return;
    final index = cache;
    final previous = index[dir];
    try {
      await index.refresh(widget.files, dir, first: first);
    } catch (error) {
      if (mounted) setState(() => errors[dir] = error);
      return;
    }
    if (!mounted || _paused || (dir.isNotEmpty && !expanded.contains(dir))) return;
    final items = index[dir];
    if (items == null) return;
    if (errors.remove(dir) != null || !identical(previous, items)) setState(() {});
    // Never crawl a whole share. Revalidate only the branches on screen,
    // without queueing requests for every sibling when the user switches.
    for (final item in items) {
      if (!mounted || _paused || (dir.isNotEmpty && !expanded.contains(dir))) return;
      if (item.folder && expanded.contains(item.path)) await _load(item.path);
    }
  }

  @override
  Widget build(BuildContext context) => RefreshIndicator(
    backgroundColor: const Color(0xff1b202b),
    color: const Color(0xffa8c1ff),
    // The directory walk may have several slow branches. Only keep the
    // gesture indicator up for one timeout while the rest refresh silently.
    onRefresh: () => _refresh().timeout(const Duration(seconds: 15), onTimeout: () {}),
    child: ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(10, 20, 10, 12),
      children: [
        if (widget.directories)
          group([choice(DshGlyphs.folder, widget.files.vault.name, () => widget.onTap(''))]),
        folder('', 0),
      ],
    ),
  );

  Widget folder(String dir, int depth) {
    final entries = cache[dir];
    final items = entries?.where((e) => e.folder || !widget.directories);
    final error = errors[dir];
    return Column(
      key: ValueKey(dir),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (error != null)
          TextButton.icon(
            icon: const Icon(DshGlyphs.arrowClockwise),
            label: Text('${describe(error)} · 重试'),
            onPressed: () => _load(dir),
          )
        else if (items == null && dir.isEmpty && _waitingForRoot)
          Padding(
            padding: const EdgeInsets.all(14),
            child: Text('正在连接共享…', style: TextStyle(color: DshColors.of(context).textTertiary)),
          )
        else if (items != null && items.isEmpty)
          Padding(
            padding: const EdgeInsets.all(22),
            child: Text(
              widget.directories ? '没有子文件夹' : '空文件夹',
              style: TextStyle(color: DshColors.of(context).textTertiary),
            ),
          ),
        if (items != null)
          for (final e in items) ...[
            row(e),
            if (e.folder && expanded.contains(e.path))
              Container(
                margin: EdgeInsets.only(left: depth < 7 ? 15 : 2),
                decoration: BoxDecoration(
                  border: Border(left: BorderSide(color: Theme.of(context).dividerColor, width: .5)),
                ),
                child: folder(e.path, depth + 1),
              ),
          ],
      ],
    );
  }

  Widget row(Item e) {
    final isOpen = expanded.contains(e.path);
    final colors = Theme.of(context).colorScheme;
    void toggle() => setState(() {
      if (isOpen) {
        expanded.remove(e.path);
      } else {
        expanded.add(e.path);
        unawaited(_load(e.path));
      }
    });
    final arrow = AnimatedRotation(
      turns: isOpen ? .25 : 0,
      duration: const Duration(milliseconds: 160),
      child: Icon(DshGlyphs.caretRight, size: 15, color: colors.onSurfaceVariant),
    );
    return Material(
      color: widget.selected == e.path ? colors.onSurface.withValues(alpha: .12) : Colors.transparent,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: e.folder && !widget.directories ? toggle : () => widget.onTap(e.path),
        onLongPress: widget.onLongPress == null ? null : () => widget.onLongPress!(e),
        child: Row(
          children: [
            SizedBox(
              height: 44,
              width: widget.directories ? 48 : 32,
              child: e.folder
                  ? (widget.directories ? IconButton(onPressed: toggle, icon: arrow) : Center(child: arrow))
                  : null,
            ),
            Expanded(
              child: Text(
                e.folder ? base(e.path) : titleOf(e.path),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 16, fontWeight: e.folder ? FontWeight.w600 : FontWeight.normal),
              ),
            ),
            const SizedBox(width: 8),
          ],
        ),
      ),
    );
  }
}

class OutlinePanel extends StatefulWidget {
  final List<Heading> headings;
  final int position;
  final ValueChanged<int> jump;
  const OutlinePanel(this.headings, this.position, this.jump, {super.key});
  @override
  State<OutlinePanel> createState() => _OutlinePanelState();
}

class _OutlinePanelState extends State<OutlinePanel> {
  final folded = <int>{};
  final current = GlobalKey();
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (current.currentContext case final ctx?) Scrollable.ensureVisible(ctx, alignment: .38);
    });
  }

  @override
  Widget build(BuildContext context) {
    final h = widget.headings;
    final selected = h.lastIndexWhere((v) => v.offset <= widget.position);
    final colors = Theme.of(context).colorScheme;
    int hidden = 7;
    final rows = <Widget>[];
    for (int i = 0; i < h.length; i++) {
      final item = h[i];
      if (item.level > hidden) continue;
      final nested = i + 1 < h.length && h[i + 1].level > item.level;
      final closed = folded.contains(item.offset);
      hidden = closed ? item.level : 7;
      rows.add(
        Material(
          key: selected == i ? current : null,
          color: selected == i ? colors.onSurface.withValues(alpha: .11) : Colors.transparent,
          borderRadius: BorderRadius.circular(14),
          child: InkWell(
            onTap: () => widget.jump(item.offset),
            borderRadius: BorderRadius.circular(14),
            child: Padding(
              padding: EdgeInsets.only(left: 12.0 * (item.level - 1), right: 8),
              child: Row(
                children: [
                  SizedBox(
                    width: 36,
                    height: 44,
                    child: nested
                        ? IconButton(
                            icon: Icon(closed ? DshGlyphs.caretRight : DshGlyphs.caretDown, size: 15),
                            onPressed: () => setState(() {
                              if (closed) {
                                folded.remove(item.offset);
                              } else {
                                folded.add(item.offset);
                              }
                            }),
                          )
                        : null,
                  ),
                  Expanded(
                    child: Text(
                      item.label,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: item.level == 1 ? 17 : 15,
                        fontWeight: item.level <= 2 ? FontWeight.w600 : FontWeight.normal,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.all(14),
              child: Text('大纲', style: Theme.of(context).textTheme.headlineSmall),
            ),
            if (h.isEmpty)
              Padding(
                padding: const EdgeInsets.all(14),
                child: Text('本文还没有标题', style: TextStyle(color: colors.onSurfaceVariant)),
              ),
            ...rows,
          ],
        ),
      ),
    );
  }
}

class NasForm extends StatefulWidget {
  final Future<void> Function(Files) accept;
  const NasForm(this.accept, {super.key});
  @override
  State<NasForm> createState() => _NasFormState();
}

class _NasFormState extends State<NasForm> {
  final values = <String, String>{};
  bool waiting = false;
  bool advanced = false;
  List<String> options = [];
  String? error;

  Future<void> connect([String? selected]) async {
    if (waiting) return;
    final address = SmbAddress.parse(values['host'] ?? '', port: values['port'] ?? '445');
    if (address == null) {
      setState(() => error = '请填写服务器地址，例如 192.168.1.10 或 smb://nas/笔记');
      return;
    }
    final user = values['user']?.trim() ?? '';
    final password = values['password'] ?? '';
    if (user.isEmpty && password.isNotEmpty) {
      setState(() {
        advanced = true;
        error = '使用密码时请填写用户名';
      });
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      waiting = true;
      error = null;
    });
    final connection = {
      'host': address.host,
      'port': '${address.port}',
      'user': user,
      'domain': user.isEmpty ? '' : values['domain']?.trim() ?? '',
    };
    var discovering = false;
    try {
      var path = address.path;
      if (selected != null) path = [selected];
      if (path.isEmpty) {
        discovering = true;
        final names = await Files.shares(connection, password).timeout(const Duration(seconds: 15));
        if (!mounted) return;
        if (names.isEmpty) {
          setState(() => error = '没有可见的共享，请使用账号登录或填写完整地址 smb://服务器/共享名');
          return;
        }
        if (names.length > 1) {
          setState(() => options = names);
          return;
        }
        path = names;
        discovering = false;
      }
      final name = values['name']?.trim() ?? '';
      final files = Files(
        Vault({
          ...connection,
          'name': name.isEmpty ? path.last : name,
          'share': path.first,
          'root': path.skip(1).join('/'),
        }),
        password,
      );
      files.vault.directories.seed(await files.list('').timeout(const Duration(seconds: 15)));
      if (!mounted) return;
      await widget.accept(files);
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) {
        setState(() => error = discovering ? '${describe(e)}。可展开账号选项，或直接填写 smb://服务器/共享名' : describe(e));
      }
    } finally {
      if (mounted) setState(() => waiting = false);
    }
  }

  Widget field(String id, String label, {String? hint}) => Padding(
    key: ValueKey(id),
    padding: const EdgeInsets.only(bottom: 10),
    child: TextFormField(
      enabled: !waiting,
      obscureText: id == 'password',
      autocorrect: false,
      enableSuggestions: false,
      initialValue: values[id] ?? (id == 'port' ? '445' : ''),
      decoration: InputDecoration(labelText: label, hintText: hint),
      onChanged: (s) => values[id] = s,
      onFieldSubmitted: (_) => connect(),
      keyboardType: id == 'port' ? TextInputType.number : TextInputType.text,
    ),
  );

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (options.isEmpty) ...[
        Text('添加 SMB 共享', style: Theme.of(context).textTheme.headlineSmall),
        const SizedBox(height: 8),
        Text('默认以访客身份连接，自动查找共享。', style: Theme.of(context).textTheme.bodyMedium),
        const SizedBox(height: 18),
        field('host', '服务器地址', hint: '192.168.1.10 或 smb://nas/笔记'),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            icon: Icon(advanced ? DshGlyphs.caretUp : DshGlyphs.caretDown, size: 16),
            label: Text(
              !advanced && (values['user']?.trim() ?? '').isNotEmpty ? '使用账号 ${values['user']}' : '账号与更多选项',
            ),
            onPressed: waiting ? null : () => setState(() => advanced = !advanced),
          ),
        ),
        if (advanced) ...[
          field('user', '用户名（访客留空）'),
          field('password', '密码'),
          field('domain', '域（可选）'),
          field('port', '端口'),
          field('name', '库名（可选）'),
        ],
      ] else ...[
        Row(
          children: [
            tool(
              DshGlyphs.arrowLeft,
              '返回连接设置',
              waiting
                  ? null
                  : () => setState(() {
                      options = [];
                      error = null;
                    }),
            ),
            Text('选择共享', style: Theme.of(context).textTheme.headlineSmall),
          ],
        ),
        const SizedBox(height: 12),
        IgnorePointer(
          ignoring: waiting,
          child: group([for (final name in options) choice(DshGlyphs.folder, name, () => connect(name))]),
        ),
      ],
      if (error != null)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Text(error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
        ),
      const SizedBox(height: 6),
      if (options.isEmpty)
        FilledButton(onPressed: waiting ? null : () => connect(), child: Text(waiting ? '正在连接…' : '连接并打开'))
      else if (waiting)
        const Center(child: Text('正在连接…')),
    ],
  );
}

void settings(BuildContext context, DeviceState device) => sheet(
  context,
  (c) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    children: [
      Text('设置', style: Theme.of(c).textTheme.headlineSmall),
      const SizedBox(height: 18),
      group([
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
          child: Column(
            children: [
              Row(
                children: [
                  const Icon(DshGlyphs.circleHalf, size: 22),
                  const SizedBox(width: 12),
                  Text('主题模式', style: Theme.of(c).textTheme.titleMedium),
                ],
              ),
              const SizedBox(height: 14),
              ValueListenableBuilder<ThemeMode>(
                valueListenable: device.themeMode,
                builder: (c, mode, _) {
                  final colors = Theme.of(c).colorScheme;
                  return Material(
                    color: colors.onSurface.withValues(alpha: .06),
                    borderRadius: BorderRadius.circular(16),
                    child: Padding(
                      padding: const EdgeInsets.all(3),
                      child: Row(
                        children: [
                          for (final (value, label) in const [
                            (ThemeMode.system, '跟随系统'),
                            (ThemeMode.light, '浅色'),
                            (ThemeMode.dark, '深色'),
                          ])
                            Expanded(
                              child: Semantics(
                                selected: mode == value,
                                button: true,
                                child: Material(
                                  borderRadius: BorderRadius.circular(13),
                                  color: mode == value
                                      ? colors.onSurface.withValues(alpha: .13)
                                      : Colors.transparent,
                                  child: InkWell(
                                    borderRadius: BorderRadius.circular(13),
                                    onTap: () => device.setTheme(value),
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 2),
                                      child: Text(
                                        label,
                                        textAlign: TextAlign.center,
                                        style: TextStyle(
                                          color: mode == value ? colors.primary : colors.onSurface,
                                          fontWeight: mode == value ? FontWeight.w700 : FontWeight.w500,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ],
          ),
        ),
        choice(DshGlyphs.info, '关于', () => about(c)),
      ]),
    ],
  ),
);

void about(BuildContext context) => sheet(
  context,
  (c) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      const SizedBox(height: 12),
      Icon(DshGlyphs.bookOpen, size: 46, color: Theme.of(c).colorScheme.primary),
      const SizedBox(height: 12),
      Text('雾笺', style: Theme.of(c).textTheme.headlineMedium),
      const Text('Mistnote  ·  0.1.3'),
      const SizedBox(height: 24),
      group([
        choice(
          DshGlyphs.arrowSquareOut,
          '上游项目主页',
          () => launchUrl(Uri.parse('https://github.com/ccch1mneyyy/dsh-go')),
        ),
        choice(
          DshGlyphs.article,
          '开源许可',
          () => showLicensePage(context: c, applicationName: '雾笺', applicationVersion: '0.1.3'),
        ),
        choice(
          DshGlyphs.heart,
          '致谢',
          () => sheet(
            c,
            (c) => const Text(
              '感谢 ccch1mneyyy 的 DSH Go、CikeSeven 的 PiPilot，以及 gpt_markdown、Phosphor Icons 和 JetBrains Mono 的作者。雾笺是独立的 AGPL-3.0 衍生项目。',
            ),
          ),
        ),
      ]),
    ],
  ),
);
