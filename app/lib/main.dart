import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:path_provider/path_provider.dart';

import 'document.dart';
import 'editor.dart';
import 'mist.dart';
import 'panels.dart';
import 'reader.dart';
import 'storage.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  LicenseRegistry.addLicense(() async* {
    for (final (name, path) in [
      ('雾笺 / DSH Go', 'LICENSE'),
      ('PiPilot / Phosphor Icons / SMBJ 与依赖', 'NOTICES'),
      ('JetBrains Mono', 'fonts/OFL.txt'),
    ]) {
      yield LicenseEntryWithLineBreaks([name], await rootBundle.loadString('assets/$path'));
    }
  });
  final device = DeviceState(await getApplicationSupportDirectory());
  try {
    await device.load();
  } on FormatException {
    await device.config.rename('${device.config.path}.invalid');
  }
  runApp(Mistnote(device));
}

class Mistnote extends StatelessWidget {
  final DeviceState device;
  const Mistnote(this.device, {super.key});
  @override
  Widget build(BuildContext context) => ValueListenableBuilder<ThemeMode>(
    valueListenable: device.themeMode,
    child: Workspace(device),
    builder: (context, mode, home) => MaterialApp(
      debugShowCheckedModeBanner: false,
      title: '雾笺',
      theme: mistTheme(false),
      darkTheme: mistTheme(true),
      themeMode: mode,
      supportedLocales: const [Locale('zh', 'CN')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: home,
    ),
  );
}

enum Mode { read, live, source }

enum Operation { source, rename, move, delete, newFile, newFolder }

class Workspace extends StatefulWidget {
  final DeviceState device;
  const Workspace(this.device, {super.key});
  @override
  State<Workspace> createState() => _WorkspaceState();
}

class _WorkspaceState extends State<Workspace> with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  static const _panelFraction = .75;
  DeviceState get device => widget.device;
  Files? files;
  Note? note;
  DocumentBuffer? buffer;
  Mode mode = Mode.read;
  bool get reading => mode == Mode.read;
  int revision = 0;
  int side = 0;
  bool hidden = false, busy = false, slowAction = false;
  double? dragStart;
  double travelled = 0;
  final scroll = ScrollController();
  final anchors = <int, GlobalKey>{};
  GlobalKey<EditorState> editor = GlobalKey();
  late final animation = AnimationController(
    vsync: this,
    lowerBound: -1,
    upperBound: 1,
    value: 0,
    duration: const Duration(milliseconds: 250),
  );
  Timer? persistTimer, actionTimer;
  double topInset = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final active = device.active;
      if (active == null) {
        panel(1);
      } else {
        guard(() async {
          try {
            await switchVault(await device.connect(active), startup: true);
          } catch (_) {
            panel(1);
            rethrow;
          }
        });
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.inactive) {
      note?.flush();
      remember();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    persistTimer?.cancel();
    actionTimer?.cancel();
    animation.dispose();
    scroll.dispose();
    note?.dispose();
    super.dispose();
  }

  Future<void> guard(Future<void> Function() task) async {
    if (busy || !mounted) return;
    FocusScope.of(context).unfocus();
    setState(() => busy = true);
    actionTimer = Timer(const Duration(seconds: 1), () {
      if (mounted) setState(() => slowAction = true);
    });
    try {
      await task();
    } catch (e) {
      if (mounted) notice(context, describe(e));
    } finally {
      actionTimer?.cancel();
      if (mounted) {
        setState(() {
          busy = false;
          slowAction = false;
        });
      }
    }
  }

  void remember() {
    if (reading && scroll.hasClients && note != null) {
      files!.vault.positions[note!.path] = scroll.offset.clamp(0, double.infinity);
    }
    device.persist();
  }

  Future<bool> commit() async {
    remember();
    final n = note;
    if (n == null) return true;
    final ok = await n.flush();
    if (!ok || n.dirty) {
      panel(0);
      if (mounted) notice(context, '文件尚未写回，请先重试或另存副本');
      return false;
    }
    return true;
  }

  void install(Note? next, {bool edit = false, double? position}) {
    persistTimer?.cancel();
    note?.removeListener(updated);
    note?.dispose();
    note = next;
    buffer = next == null ? null : DocumentBuffer(next.text, next.edit);
    note?.addListener(updated);
    mode = edit ? Mode.live : Mode.read;
    anchors.clear();
    editor = GlobalKey();
    if (next != null) files!.vault.last = next.path;
    device.resumeDocument = next != null;
    device.persist();
    setHidden(false);
    panel(next == null ? 1 : 0);
    if (next != null) {
      final y = position ?? files!.vault.positions[next.path] ?? 0;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && note == next && scroll.hasClients) {
          scroll.jumpTo(y.clamp(0, scroll.position.maxScrollExtent));
        }
      });
    }
  }

  void updated() {
    if (mounted) setState(() {});
  }

  Future<void> switchVault(Files f, {bool startup = false}) async {
    if (!startup && files?.vault == f.vault) return;
    if (!await commit()) return;
    final previous = files?.vault;
    if (previous != null && previous.id != f.vault.id) await device.disconnect(previous);
    final existing = device.vaults.where((v) => v.id == f.vault.id).firstOrNull;
    if (existing != null && existing != f.vault) {
      f.vault.last = existing.last;
      f.vault.positions.addAll(existing.positions);
      f.vault.expanded.addAll(existing.expanded);
    }
    if (device.active != f.vault) await device.select(f);
    if (!mounted) return;
    files = f;
    revision++;
    final last = f.vault.last;
    // A library picker is navigation within the file manager. Restore a
    // document only on a cold start that followed an explicit file open.
    if (!startup || !device.resumeDocument || last.isEmpty) {
      install(null);
      return;
    }
    try {
      await readFile(last);
    } catch (_) {
      if (mounted) install(null);
      rethrow;
    }
  }

  Future<void> readFile(String path, {bool edit = false, double? position}) async {
    final next = await Note.open(files!, path, device.draft(files!.vault, path));
    if (!mounted) {
      next.dispose();
      return;
    }
    install(next, edit: edit, position: position);
  }

  void open(String path) {
    if (note?.path == path) {
      panel(0);
      return;
    }
    guard(() async {
      if (await commit()) await readFile(path);
    });
  }

  void pick() => guard(() async {
    final v = await Files.pick();
    if (v != null) await switchVault(Files(v));
  });
  void nas() => sheet(
    context,
    (_) => NasForm((f) async {
      if (note?.dirty == true && !await commit()) {
        throw PlatformException(code: 'dirty', message: '请先处理未写回的文档');
      }
      await switchVault(f);
    }),
  );

  Future<void> removeVault(Vault vault) async {
    if (!device.vaults.contains(vault)) return;
    await guard(() async {
      final removingCurrent = vault == device.active;
      if (removingCurrent && !await commit()) return;
      final fallback = device.vaults.where((v) => v != vault).lastOrNull;
      final next = removingCurrent && fallback != null ? await device.connect(fallback) : null;
      await device.forget(vault);
      if (!mounted) return;
      if (removingCurrent) {
        files = next;
        revision++;
        install(null);
      }
      notice(context, '已移除「${vault.name}」，原文件已保留');
    });
  }

  Future<void> choose([Vault? remove]) async {
    final result = await chooseLibrary(context, device, remove: remove);
    if (!mounted) return;
    if (result case (remove: final Vault vault)) {
      await removeVault(vault);
      return;
    }
    if (result == 'local') pick();
    if (result == 'nas') nas();
    if (result is Vault) guard(() async => switchVault(await device.connect(result)));
  }

  Future<void> create(String? folder, bool directory) async {
    final name = await askName(context, directory ? '新建文件夹' : '新建文件', markdown: !directory);
    if (name == null || !mounted) return;
    final dir = folder ?? parent(note?.path ?? '');
    final path = join(dir, directory ? name : '$name.md');
    guard(() async {
      if (!directory && !await commit()) return;
      await files!.create(path, folder: directory);
      files!.vault.directories.created(Item(path, directory));
      expandTo(path);
      if (!directory) await readFile(path, edit: true);
    });
  }

  void expandTo(String path) {
    String dir = parent(path);
    while (dir.isNotEmpty) {
      files!.vault.expanded.add(dir);
      dir = parent(dir);
    }
    revision++;
    device.persist();
  }

  Future<void> recovery() async {
    final current = note!;
    final answer = await sheet<String>(
      context,
      (c) => group([
        if (!current.conflict) choice(DshGlyphs.arrowClockwise, '重试写回', () => Navigator.pop(c, 'retry')),
        choice(DshGlyphs.filePlus, '另存副本', () => Navigator.pop(c, 'copy')),
        choice(DshGlyphs.folderOpen, '将草稿另存到本地目录', () => Navigator.pop(c, 'export')),
      ]),
    );
    if (!mounted || note != current || answer == null) return;
    if (answer == 'retry') {
      guard(() async {
        await current.flush();
      });
      return;
    }
    final name = await askName(context, '另存副本', initial: '${titleOf(current.path)} - 副本');
    if (name == null || !mounted) return;
    guard(() async {
      if (answer == 'export') {
        final target = await Files.pick();
        if (target == null) return;
        final copy = Files(target);
        await current.saveCopy('$name.md', to: copy);
        copy.vault.directories.created(Item('$name.md', false));
        if (!mounted) return;
        if (files!.vault.id != target.id) {
          await device.select(copy);
          files = copy;
        }
        revision++;
        await readFile('$name.md');
      } else {
        final path = join(parent(current.path), '$name.md');
        await current.saveCopy(path);
        files!.vault.directories.created(Item(path, false));
        revision++;
        await readFile(path);
      }
    });
  }

  Future<void> menu() async {
    final current = note!;
    final op = await actionSheet<Operation>(
      context,
      (c) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (!reading) ...[
            group([
              choice(
                DshGlyphs.code,
                '源码模式',
                () => Navigator.pop(c, Operation.source),
                selected: mode == Mode.source,
              ),
            ]),
            const SizedBox(height: 14),
          ],
          group([
            choice(DshGlyphs.pencilSimpleLine, '重命名', () => Navigator.pop(c, Operation.rename)),
            choice(DshGlyphs.folderArrowRight, '移动', () => Navigator.pop(c, Operation.move)),
          ]),
          const SizedBox(height: 14),
          group([choice(DshGlyphs.trash, '删除', () => Navigator.pop(c, Operation.delete), danger: true)]),
        ],
      ),
    );
    if (!mounted || op == null || note != current) return;
    await operate(Item(current.path, false), op);
  }

  Future<void> manage(Item item) async {
    final source = files;
    final op = await sheet<Operation>(
      context,
      (c) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 14),
            child: Text(
              base(item.path),
              style: Theme.of(c).textTheme.titleMedium,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (item.folder) ...[
            group([
              choice(DshGlyphs.notePencil, '新建文件', () => Navigator.pop(c, Operation.newFile)),
              choice(DshGlyphs.folderPlus, '新建文件夹', () => Navigator.pop(c, Operation.newFolder)),
            ]),
            const SizedBox(height: 14),
          ],
          group([choice(DshGlyphs.pencilSimpleLine, '重命名', () => Navigator.pop(c, Operation.rename))]),
          const SizedBox(height: 14),
          group([choice(DshGlyphs.trash, '删除', () => Navigator.pop(c, Operation.delete), danger: true)]),
        ],
      ),
    );
    if (mounted && source == files && op != null) await operate(item, op);
  }

  Future<void> operate(Item item, Operation op) async {
    final source = files!;
    final vault = source.vault;
    final path = item.path;
    if (path.isEmpty || busy) return;
    final current = note;
    final affectsOpen = current != null && item.contains(current.path);
    // A file selected in the tree needn't be the one in the editor. Capture
    // its version before the prompt, so a concurrent write aborts the action.
    Uint8List? otherVersion;
    if (!affectsOpen && !item.folder) {
      await guard(() async {
        otherVersion = digest(await source.read(path));
      });
      if (!mounted || otherVersion == null) return;
    }
    String? dest;
    switch (op) {
      case Operation.newFolder:
      case Operation.newFile:
        await create(path, op == Operation.newFolder);
        return;
      case Operation.source:
        changeMode(mode == Mode.live ? Mode.source : Mode.live);
        return;
      case Operation.rename:
        final name = await askName(
          context,
          '重命名',
          initial: item.folder ? base(path) : titleOf(path),
          markdown: !item.folder,
        );
        if (name == null) return;
        dest = join(parent(path), item.folder ? name : '$name${markdownExt.firstMatch(path)![0]}');
      case Operation.move:
        final directory = await sheet<String>(
          context,
          (c) => SizedBox(
            height: MediaQuery.sizeOf(c).height * .58,
            child: Column(
              children: [
                Text('移动到', style: Theme.of(c).textTheme.titleLarge),
                Expanded(
                  child: FileTree(files: source, directories: true, onTap: (dir) => Navigator.pop(c, dir)),
                ),
              ],
            ),
          ),
        );
        if (directory == null) return;
        dest = join(directory, base(path));
      case Operation.delete:
        final location = vault.remote ? 'NAS 上的' : '本地的';
        final confirmed = await sheet<bool>(
          context,
          (c) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('删除「${base(path)}」？', style: Theme.of(c).textTheme.titleLarge),
              const SizedBox(height: 8),
              Text(item.folder ? '将删除$location文件夹及全部内容，包括子文件夹和列表中未显示的文件。应用内无法撤销。' : '将删除$location原文件，无法撤销。'),
              const SizedBox(height: 18),
              group([choice(DshGlyphs.trash, '确认删除', () => Navigator.pop(c, true), danger: true)]),
            ],
          ),
        );
        if (confirmed != true) return;
    }
    if (!mounted || dest == path || files != source || note != current) return;
    final target = dest;
    await guard(() async {
      if (affectsOpen && !await commit()) return;
      if (!mounted) return;
      if (device.hasDraft(vault, item) ||
          (target != null && device.hasDraft(vault, Item(target, item.folder)))) {
        notice(context, '此路径有未写回的草稿，请先处理草稿');
        return;
      }
      if (item.folder) {
        if (target == null) {
          try {
            await source.deleteFolder(path);
          } catch (_) {
            // Network failures can leave part of a directory on the server.
            revision++;
            rethrow;
          }
        } else {
          await source.renameFolder(path, target);
        }
      } else {
        final expected = otherVersion ?? current!.version;
        if (target == null) {
          await source.delete(path, expected);
        } else {
          await source.move(path, target, expected);
        }
      }
      vault.remap(item, target);
      if (affectsOpen) {
        final newPath = item.remap(current.path, target);
        if (newPath == null) {
          if (mounted) install(null);
        } else {
          current.relocate(newPath, device.draft(vault, newPath));
        }
      }
      if (target != null) {
        expandTo(target);
      } else {
        revision++;
        device.persist();
      }
    });
  }

  int readingOffset() {
    if (!reading) return buffer?.caret ?? 0;
    int best = 0;
    for (final entry in anchors.entries) {
      final box = entry.value.currentContext?.findRenderObject() as RenderBox?;
      if (box != null && box.hasSize && box.localToGlobal(Offset.zero).dy < topInset + 105) best = entry.key;
    }
    return best;
  }

  void jump(int offset) {
    panel(0);
    if (!reading) {
      // The editor only accepts focus after its panel exclusion is lifted.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && side == 0 && !reading) editor.currentState?.focusAt(offset);
      });
      return;
    }
    final ctx = anchors[offset]?.currentContext;
    if (ctx == null) return;
    final box = ctx.findRenderObject() as RenderBox;
    final y = (scroll.offset + box.localToGlobal(Offset.zero).dy - topInset - 70).clamp(
      0.0,
      scroll.position.maxScrollExtent,
    );
    scroll.animateTo(y, duration: const Duration(milliseconds: 260), curve: Curves.easeOutCubic);
  }

  void changeMode(Mode next) {
    final pos = readingOffset();
    final old = scroll.offset;
    if (reading) {
      remember();
      buffer!.caret = pos;
    }
    if (next == Mode.read) {
      FocusScope.of(context).unfocus();
      note!.flush();
    }
    setHidden(false);
    setState(() {
      mode = next;
      editor = GlobalKey();
      anchors.clear();
    });
    if (reading) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !scroll.hasClients) return;
        final at = anchors.keys.where((p) => p <= pos).lastOrNull;
        if (at != null && at != 0) {
          jump(at);
        } else {
          scroll.jumpTo(old.clamp(0, scroll.position.maxScrollExtent));
        }
      });
    }
  }

  void setHidden(bool hide) {
    if (hidden == hide) return;
    setState(() => hidden = hide);
    SystemChrome.setEnabledSystemUIMode(hide ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge);
  }

  void panel(int direction) {
    if (!mounted) return;
    if (direction != 0) {
      FocusManager.instance.primaryFocus?.unfocus();
      setHidden(false);
    }
    setState(() => side = direction);
    animation.animateTo(
      direction.toDouble(),
      duration: const Duration(milliseconds: 240),
      curve: Curves.easeOutCubic,
    );
    if (direction == 0) device.persist();
  }

  void drag(DragUpdateDetails d) {
    if (dragStart == null) return;
    final width = MediaQuery.sizeOf(context).width * _panelFraction;
    final v = animation.value + d.delta.dx / width;
    animation.value = v.clamp(note == null ? 0.0 : -1.0, 1.0);
  }

  void settle(double speed) {
    if (dragStart == null) return;
    dragStart = null;
    final v = animation.value;
    final dest = speed.abs() > 380
        ? (speed.sign == v.sign ? speed.sign.toInt() : 0)
        : v.abs() > .32
        ? v.sign.toInt()
        : 0;
    panel(dest);
  }

  bool onScroll(ScrollNotification n) {
    if (n.depth != 0 || n.metrics.axis != Axis.vertical || !reading || side != 0) return false;
    if (n is ScrollUpdateNotification) {
      persistTimer?.cancel();
      persistTimer = Timer(const Duration(milliseconds: 600), remember);
      if (n.dragDetails != null) {
        final delta = n.scrollDelta ?? 0;
        travelled = delta * travelled < 0 ? delta : travelled + delta;
        if (travelled.abs() > 15) {
          setHidden(travelled > 0 && n.metrics.pixels > 12);
          travelled = 0;
        }
      }
    }
    return false;
  }

  Widget page() {
    final n = note;
    if (n == null) {
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => panel(1),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(DshGlyphs.bookOpen, size: 60, color: Theme.of(context).colorScheme.primary),
              const SizedBox(height: 18),
              Text('雾笺', style: Theme.of(context).textTheme.headlineLarge),
              const SizedBox(height: 10),
              TextButton(onPressed: () => panel(1), child: Text(files == null ? '打开文档库' : '选择文件')),
            ],
          ),
        ),
      );
    }
    final keyboard = side == 0 && !reading && MediaQuery.viewInsetsOf(context).bottom > 0;
    return Stack(
      children: [
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.translucent,
            onTap: reading ? () => setHidden(!hidden) : null,
            child: NotificationListener<ScrollNotification>(
              onNotification: onScroll,
              child: SingleChildScrollView(
                controller: scroll,
                physics: const AlwaysScrollableScrollPhysics(),
                padding: EdgeInsets.fromLTRB(20, topInset + 86, 20, keyboard ? 112 : 80),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(titleOf(n.path), style: Theme.of(context).textTheme.headlineLarge),
                    const SizedBox(height: 20),
                    if (reading)
                      Reader(key: ObjectKey(n), buffer: buffer!, note: n, anchors: anchors, open: open)
                    else
                      Editor(key: editor, buffer: buffer!, source: mode == Mode.source),
                  ],
                ),
              ),
            ),
          ),
        ),
        Positioned(
          top: topInset + 8,
          left: 12,
          right: 12,
          child: IgnorePointer(
            ignoring: hidden,
            child: AnimatedSlide(
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeOut,
              offset: hidden ? const Offset(0, -.35) : Offset.zero,
              child: AnimatedOpacity(
                opacity: hidden ? 0 : 1,
                duration: const Duration(milliseconds: 180),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    capsule(
                      tool(DshGlyphs.sidebarSimpleRight, '文件管理', () => panel(1), mirror: true),
                      circle: true,
                    ),
                    capsule(
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          tool(
                            reading ? DshGlyphs.pencilSimple : DshGlyphs.bookOpen,
                            reading ? '编辑' : '阅读',
                            () => changeMode(reading ? Mode.live : Mode.read),
                          ),
                          tool(DshGlyphs.dotsThree, '更多', menu),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        if (n.problem != null)
          Positioned(
            left: 18,
            right: 18,
            bottom: keyboard ? 68 : 22,
            child: SafeArea(
              top: false,
              child: GlassSurface(
                tier: GlassTier.chrome,
                onTap: recovery,
                padding: const EdgeInsets.all(14),
                child: Row(
                  children: [
                    const Icon(DshGlyphs.warning, size: 19),
                    const SizedBox(width: 8),
                    Expanded(child: Text(n.problem!, maxLines: 2, overflow: TextOverflow.ellipsis)),
                    const Text('处理 ›'),
                  ],
                ),
              ),
            ),
          ),
        if (keyboard)
          Positioned(
            bottom: 8,
            left: 9,
            right: 9,
            child: Builder(
              builder: (_) =>
                  editor.currentState == null ? const SizedBox.shrink() : EditBar(editor.currentState!),
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    topInset = MediaQuery.viewPaddingOf(context).top > 0 ? MediaQuery.viewPaddingOf(context).top : topInset;
    final width = MediaQuery.sizeOf(context).width * _panelFraction;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return PopScope(
      canPop: side == 0 && reading,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (side != 0) {
          panel(0);
        } else if (!reading) {
          changeMode(Mode.read);
        }
      },
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: (dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark).copyWith(
          statusBarColor: Colors.transparent,
          systemNavigationBarColor: Colors.transparent,
        ),
        child: Mist(
          child: Scaffold(
            backgroundColor: Colors.transparent,
            body: Stack(
              children: [
                Positioned.fill(
                  child: IgnorePointer(
                    ignoring: busy,
                    child: GestureDetector(
                      onHorizontalDragStart: (d) {
                        final x = d.globalPosition.dx;
                        dragStart = x < 16 || x > MediaQuery.sizeOf(context).width - 16
                            ? null
                            : animation.value;
                      },
                      onHorizontalDragUpdate: drag,
                      onHorizontalDragEnd: (d) => settle(d.velocity.pixelsPerSecond.dx),
                      onHorizontalDragCancel: () => settle(0),
                      child: AnimatedBuilder(
                        animation: animation,
                        child: page(),
                        builder: (c, body) {
                          final v = animation.value;
                          return Stack(
                            clipBehavior: Clip.hardEdge,
                            children: [
                              Positioned.fill(
                                child: Transform.translate(
                                  offset: Offset(width * v, 0),
                                  child: Stack(
                                    fit: StackFit.expand,
                                    children: [
                                      // Modal routes restore their previous focus on pop.
                                      // A covered editor must never be that target.
                                      ExcludeFocus(excluding: side != 0, child: body!),
                                      if (v != 0)
                                        GestureDetector(
                                          onTap: () => panel(0),
                                          child: ColoredBox(
                                            color: Colors.black.withValues(alpha: .55 * v.abs()),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                              if (v > 0)
                                Positioned(
                                  top: 0,
                                  bottom: 0,
                                  left: width * (v - 1),
                                  width: width,
                                  child: Mist(
                                    child: LibraryPanel(
                                      files: files,
                                      path: note?.path,
                                      revision: revision,
                                      choose: choose,
                                      removeVault: choose,
                                      settings: () => settings(context, device),
                                      manage: manage,
                                      local: pick,
                                      nas: nas,
                                      create: create,
                                      open: open,
                                    ),
                                  ),
                                ),
                              if (v < 0 && note != null)
                                Positioned(
                                  top: 0,
                                  bottom: 0,
                                  right: width * (-v - 1),
                                  width: width,
                                  child: Mist(
                                    child: OutlinePanel(buffer!.index.headings, readingOffset(), jump),
                                  ),
                                ),
                            ],
                          );
                        },
                      ),
                    ),
                  ),
                ),
                if (slowAction)
                  const Positioned(
                    bottom: 24,
                    left: 0,
                    right: 0,
                    child: SafeArea(
                      top: false,
                      child: Center(
                        child: GlassSurface(
                          padding: EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                          tier: GlassTier.chrome,
                          blur: false,
                          child: Text('正在处理…'),
                        ),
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
}
