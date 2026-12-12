import 'package:mistnote/mist.dart';

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart' hide LiveText;
import 'package:flutter_test/flutter_test.dart';
import 'package:mistnote/main.dart';
import 'package:mistnote/storage.dart';
import 'package:mistnote/editor.dart';
import 'package:mistnote/reader.dart';
import 'package:mistnote/panels.dart';
import 'package:mistnote/live_text.dart';

const sample = '''## 出发前的准备

到达山脚后，沿着 **青石小路** 向前步行。

| 时间 | 集合地点 | 负责人 | 人数 |
| --- | --- | --- | ---: |
| 07:30 | 城北车站东出口 | 林晓 | 12 |
| 09:20 | 林间步道入口 | 江月 | 18 |
| 10:15 | 湖边观景平台 | 云帆 | 16 |

## 随身物品

- 轻便雨衣和防滑鞋
- 水壶、路餐、保温杯

### 备注

> 在林场入口补水，记得带回随身垃圾。

## 沿途记录

日落前返回山脚，沿途拍摄的照片按日期整理。''';

class TestFiles extends Files {
  TestFiles(super.vault);
  String saved = sample;
  final actions = <String>[];
  final saves = <String>[];
  final folders = {'工作', '旅行', '技术资料', '阅读记录'};
  final documents = {'旅行/周末徒步计划.md', '旅行/路线与地图.md'};
  bool rejectSave = false;
  final reads = <String>[];
  final listings = <String>[];
  final pending = <String, Completer<List<Item>>>{};
  @override
  Future<void> create(String path, {bool folder = false, Uint8List? bytes}) async {
    actions.add('create $path');
    (folder ? folders : documents).add(path);
    if (!folder) saved = '';
  }

  @override
  Future<void> move(String path, String dest, Uint8List expected) async {
    actions.add('move $path $dest');
    documents
      ..remove(path)
      ..add(dest);
  }

  @override
  Future<void> delete(String path, Uint8List expected) async {
    actions.add('delete $path');
    documents.remove(path);
  }

  @override
  Future<void> renameFolder(String path, String target) async {
    if (folders.contains(target)) throw PlatformException(code: 'exists', message: '同名文件已存在');
    actions.add('renameFolder $path $target');
    for (final set in [folders, documents]) {
      final updated = set.map((e) => Item(path, true).remap(e, target)!).toList();
      set
        ..clear()
        ..addAll(updated);
    }
  }

  @override
  Future<void> deleteFolder(String path) async {
    actions.add('deleteFolder $path');
    folders.removeWhere(Item(path, true).contains);
    documents.removeWhere(Item(path, true).contains);
  }

  @override
  Future<List<Item>> list(String path) async {
    listings.add(path);
    final waiting = pending[path];
    if (waiting != null) return waiting.future;
    return [
      for (final dir in folders)
        if (parent(dir) == path) Item(dir, true),
      for (final file in documents)
        if (parent(file) == path) Item(file, false),
    ];
  }

  @override
  Future<Uint8List> read(String path) async {
    reads.add(path);
    return utf8.encode(saved);
  }

  @override
  Future<void> save(String path, Uint8List bytes, Uint8List expected) async {
    if (rejectSave) throw PlatformException(code: 'offline');
    saves.add(path);
    saved = utf8.decode(bytes);
  }
}

class TestDevice extends DeviceState {
  TestDevice(super.directory);
  late final files = TestFiles(
    Vault({'tree': 'test', 'name': 'Notebook'}, last: '旅行/周末徒步计划.md', folders: {'旅行'}),
  );
  late final nas = TestFiles(
    Vault({
      'host': '192.168.1.10',
      'port': '445',
      'name': 'share',
      'share': 'share',
      'root': '',
      'user': '',
      'domain': '',
    }, last: '服务器.md'),
  )..documents.add('服务器.md');
  @override
  Future<Files> connect(Vault v) async => v == files.vault
      ? files
      : v == nas.vault
      ? nas
      : TestFiles(v);
}

void main() {
  final root = GlobalKey();
  const capture = bool.fromEnvironment('CAPTURE');
  Future<void> shot(WidgetTester tester, String name) async {
    if (!capture) return;
    final boundary = root.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: 2);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      File('../checks/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
      image.dispose();
    });
  }

  Future<TestDevice> run(WidgetTester tester, {bool start = true, String content = sample}) async {
    final folder = Directory.systemTemp.createTempSync('mist-test');
    final d = TestDevice(folder);
    d.files.saved = content;
    if (start) {
      d.active = d.files.vault;
      d.vaults.add(d.active!);
    }
    addTearDown(() => folder.deleteSync(recursive: true));
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    if (capture) {
      await tester.runAsync(() async {
        for (final (name, path) in [
          ('DshIcons', 'assets/fonts/DshIcons.ttf'),
          ('MaterialIcons', 'build/unit_test_assets/fonts/MaterialIcons-Regular.otf'),
          ('Ahem', '${Platform.environment['DSH_TOOLCHAIN']}/test-fonts/NotoSansCJK-Regular.ttc'),
          ('Roboto', '${Platform.environment['DSH_TOOLCHAIN']}/test-fonts/NotoSansCJK-Regular.ttc'),
        ]) {
          if (File(path).existsSync()) {
            final loader = FontLoader(name)
              ..addFont(Future.value(ByteData.sublistView(File(path).readAsBytesSync())));
            await loader.load();
          }
        }
      });
    }
    await tester.pumpWidget(RepaintBoundary(key: root, child: Mistnote(d)));
    await tester.pumpAndSettle();
    return d;
  }

  testWidgets('首屏只有打开目录、添加 SMB 和设置', (t) async {
    await run(t, start: false);
    expect(find.text('打开本地目录'), findsOneWidget);
    expect(find.text('添加 SMB 共享'), findsOneWidget);
    await shot(t, 'start');
    await t.tap(find.text('添加 SMB 共享'));
    await t.pumpAndSettle();
    expect(find.text('连接并打开'), findsOneWidget);
  });
  Future<TestDevice> startNas(
    WidgetTester t,
    List<String> shares,
    List<MethodCall> calls, {
    String address = '192.168.1.10',
  }) async {
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(Files.channel, (call) async {
      calls.add(call);
      if (call.method == 'shares') return shares;
      if (call.method == 'list') {
        return [
          {'name': '计划.md', 'folder': false},
        ];
      }
      throw StateError(call.method);
    });
    addTearDown(() => messenger.setMockMethodCallHandler(Files.channel, null));
    final device = await run(t, start: false);
    await t.tap(find.text('添加 SMB 共享'));
    await t.pumpAndSettle();
    expect(find.byType(TextFormField), findsOneWidget);
    expect(find.text('共享目录'), findsNothing);
    await t.enterText(find.byType(TextFormField), address);
    await t.pumpAndSettle();
    await shot(t, 'smb');
    await t.tap(find.text('连接并打开'));
    await t.pumpAndSettle();
    return device;
  }

  testWidgets('只填服务器地址，访客自动打开唯一共享，存储时不写入密码', (t) async {
    final calls = <MethodCall>[];
    final device = await startNas(t, ['share'], calls);
    expect(calls.first.method, 'shares');
    expect(calls.first.arguments['vault'], {
      'host': '192.168.1.10',
      'port': '445',
      'user': '',
      'domain': '',
      'password': '',
    });
    expect(calls[1].method, 'list');
    expect(calls.where((c) => c.method == 'list'), hasLength(1));
    expect(device.active!.info['share'], 'share');
    expect(device.active!.info['root'], '');
    expect(device.config.readAsStringSync(), isNot(contains('password')));
    expect(find.text('计划'), findsOneWidget);
  });

  testWidgets('多个共享时只打开点选的目录', (t) async {
    final calls = <MethodCall>[];
    final device = await startNas(t, ['工作', '生活'], calls);
    expect(calls.length, 1);
    expect(device.active, isNull);
    await shot(t, 'shares');
    await t.tap(find.text('生活'));
    await t.pumpAndSettle();
    expect(calls[1].arguments['vault']['share'], '生活');
    expect(device.active!.name, '生活');
  });

  testWidgets('未公布列表时显示完整地址提示，手填路径直连，不重复发现', (t) async {
    final calls = <MethodCall>[];
    final device = await startNas(t, [], calls);
    expect(find.textContaining('没有可见的共享'), findsOneWidget);
    expect(device.active, isNull);
    await t.enterText(find.byType(TextFormField), 'smb://nas:1445/Notes/工作');
    await t.tap(find.text('连接并打开'));
    await t.pumpAndSettle();
    expect(calls[1].method, 'list');
    expect(device.active!.info['port'], '1445');
    expect(device.active!.info['share'], 'Notes');
    expect(device.active!.info['root'], '工作');
  });

  testWidgets('顶栏圆钮和胶囊不做背景采样，保留描边和形状', (t) async {
    await run(t);
    for (final name in ['文件管理', '更多']) {
      final glass = find.ancestor(of: find.byTooltip(name), matching: find.byType(GlassSurface));
      expect(glass, findsOneWidget);
      expect(find.descendant(of: glass, matching: find.byType(BackdropFilter)), findsNothing);
      expect(t.widget<GlassSurface>(glass).circle, name == '文件管理');
      expect(t.widget<GlassSurface>(glass).stadium, name == '更多');
    }
  });

  testWidgets('编辑菜单淡入时，键盘逐帧收起不会推移菜单', (t) async {
    await run(t);
    await t.tap(find.byTooltip('编辑'));
    await t.pumpAndSettle();
    t.view.viewPadding = const FakeViewPadding(bottom: 24);
    t.view.viewInsets = const FakeViewPadding(bottom: 310);
    await t.pumpAndSettle();
    expect(find.byType(EditBar), findsOneWidget);
    await t.tap(find.byTooltip('更多'));
    await t.pump();
    final item = find.text('源码模式');
    final position = t.getCenter(item);
    expect(position.dy, greaterThan(520));
    for (final inset in [310.0, 280.0, 220.0, 160.0, 75.0, 0.0]) {
      t.view.viewInsets = FakeViewPadding(bottom: inset);
      if (inset == 0) t.view.padding = const FakeViewPadding(bottom: 24);
      await t.pump(const Duration(milliseconds: 28));
      expect(t.getCenter(item), position);
    }
    await t.pumpAndSettle();
    expect(t.getCenter(item), position);
    await t.tapAt(const Offset(28, 120));
    await t.pumpAndSettle();
    expect(item, findsNothing);
    expect(find.byType(Editor), findsOneWidget);
  });

  testWidgets('阅读与编辑菜单、表格写回与模式切换', (t) async {
    final d = await run(t);
    expect(find.byType(Reader), findsOneWidget);
    await shot(t, 'read');
    await t.tap(find.byTooltip('更多'));
    await t.pumpAndSettle();
    expect(find.text('源码模式'), findsNothing);
    expect(find.text('重命名'), findsOneWidget);
    await t.tapAt(const Offset(80, 80));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('编辑'));
    await t.pumpAndSettle();
    expect(find.byType(Editor), findsOneWidget);
    expect(find.text('江月'), findsOneWidget);
    await t.tap(find.text('07:30'));
    await t.pumpAndSettle();
    final cell = find.byWidgetPredicate((w) => w is TextField && w.controller?.text == '07:30');
    expect(cell, findsOneWidget);
    await t.enterText(cell, '07:55');
    await t.pump();
    t.view.viewInsets = const FakeViewPadding(bottom: 260);
    await t.pumpAndSettle();
    expect(find.byType(EditBar), findsOneWidget);
    await shot(t, 'edit');
    t.view.resetViewInsets();
    await t.tap(find.byTooltip('更多'));
    await t.pumpAndSettle();
    await shot(t, 'menu');
    await t.tap(find.text('源码模式'));
    await t.pumpAndSettle();
    expect(t.widget<TextField>(find.byType(TextField)).controller!.text, contains('07:55'));
    await t.tap(find.byTooltip('更多'));
    await t.pumpAndSettle();
    await t.tap(find.text('源码模式'));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('阅读'));
    await t.pumpAndSettle();
    expect(d.files.saved, sample.replaceFirst('07:30', '07:55'));
  });
  testWidgets('编辑中右滑后下拉关闭文件管理弹层，不恢复后台输入焦点', (t) async {
    await run(t);
    await t.tap(find.byTooltip('编辑'));
    await t.pumpAndSettle();
    expect(t.testTextInput.isVisible, isTrue);
    await t.flingFrom(const Offset(55, 92), const Offset(252, 0), 1100);
    await t.pumpAndSettle();
    expect(find.byTooltip('新建文件'), findsOneWidget);
    for (final trigger in [
      find.byTooltip('设置'),
      find.byTooltip('新建文件'),
      find.byTooltip('新建文件夹'),
      find.text('Notebook'),
    ]) {
      await t.tap(trigger);
      await t.pumpAndSettle();
      final panel = find.byType(BottomSheet);
      expect(panel, findsOneWidget);
      t.testTextInput.log.clear();
      await t.flingFrom(t.getRect(panel).topCenter + const Offset(0, 10), const Offset(0, 490), 1800);
      await t.pumpAndSettle();
      expect(panel, findsNothing);
      expect(
        t.testTextInput.log.where((call) => call.method == 'TextInput.show'),
        isEmpty,
        reason: trigger.toString(),
      );
      expect(t.testTextInput.isVisible, isFalse);
      expect(find.byTooltip('新建文件'), findsOneWidget);
      await t.pump(const Duration(milliseconds: 510));
    }
    await t.tapAt(const Offset(366, 430));
    await t.pumpAndSettle();
    expect(find.byType(Editor), findsOneWidget);
    expect(t.testTextInput.isVisible, isFalse);
    await t.tap(find.byType(TextField).first);
    await t.pumpAndSettle();
    expect(t.testTextInput.isVisible, isTrue);
  });

  Future<void> tapItem(WidgetTester t, Finder widget) async {
    await t.tap(widget);
    await t.pumpAndSettle();
  }

  List<String> trackLibraries() {
    final calls = <String>[];
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(Files.channel, (call) async {
      calls.add(call.method);
      expect(call.method, anyOf('disconnect', 'release'));
      expect(call.arguments['vault'], isNot(contains('password')));
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(Files.channel, null));
    return calls;
  }

  Future<void> holdVault(WidgetTester t, String title) async {
    await t.longPress(find.text(title).last);
    await t.pumpAndSettle();
    expect(find.text('删除库'), findsOneWidget);
  }

  Future<void> longItem(WidgetTester t, String name) async {
    await t.longPress(find.descendant(of: find.byType(FileTree), matching: find.text(name)));
    await t.pumpAndSettle();
  }

  Future<void> renameItem(WidgetTester t, String name) async {
    await tapItem(t, find.text('重命名'));
    await t.enterText(find.byType(TextField).last, name);
    await tapItem(t, find.text('确定'));
    await t.pump(const Duration(milliseconds: 600));
  }

  testWidgets('设置切换主题立即生效，重启恢复，跟随系统继续响应系统变化', (t) async {
    final d = await run(t);
    Brightness active() => Theme.of(t.element(find.byType(Workspace))).brightness;
    expect(active(), Brightness.dark);
    await tapItem(t, find.byTooltip('文件管理'));
    await tapItem(t, find.byTooltip('设置'));
    expect(find.text('主题模式'), findsOneWidget);
    expect(find.text('关于'), findsOneWidget);
    await shot(t, 'settings');
    await tapItem(t, find.text('浅色'));
    expect(active(), Brightness.light);
    final restored = DeviceState(d.directory);
    await t.runAsync(() => restored.load());
    expect(restored.themeMode.value, ThemeMode.light);
    expect(restored.active!.last, '旅行/周末徒步计划.md');
    await shot(t, 'settings-light');
    await t.tapAt(const Offset(337, 90));
    await t.pumpAndSettle();
    await t.tapAt(const Offset(337, 90));
    await t.pumpAndSettle();
    await shot(t, 'light');
    await tapItem(t, find.byTooltip('文件管理'));
    await tapItem(t, find.byTooltip('设置'));
    await tapItem(t, find.text('深色'));
    t.platformDispatcher.platformBrightnessTestValue = Brightness.light;
    await t.pumpAndSettle();
    expect(active(), Brightness.dark);
    await tapItem(t, find.text('跟随系统'));
    expect(active(), Brightness.light);
    await tapItem(t, find.text('关于'));
    expect(find.textContaining('0.1.3'), findsOneWidget);
  });

  testWidgets('从文件树重命名和删除其他文件，取消删除不改动当前文档', (t) async {
    final d = await run(t);
    await tapItem(t, find.byTooltip('文件管理'));
    await longItem(t, '路线与地图');
    expect(find.text('新建文件夹'), findsNothing);
    await shot(t, 'file-menu');
    await renameItem(t, '行程');
    expect(d.files.actions.single, 'move 旅行/路线与地图.md 旅行/行程.md');
    expect(d.active!.last, '旅行/周末徒步计划.md');
    await longItem(t, '行程');
    await tapItem(t, find.text('删除'));
    await t.tapAt(const Offset(320, 85));
    await t.pumpAndSettle();
    expect(d.files.actions.length, 1);
    await longItem(t, '行程');
    await tapItem(t, find.text('删除'));
    await tapItem(t, find.text('确认删除'));
    expect(find.text('行程'), findsNothing);
    expect(d.files.actions.last, 'delete 旅行/行程.md');
    expect(d.active!.last, '旅行/周末徒步计划.md');
    expect(find.byType(Reader), findsOneWidget);
  });

  testWidgets('重命名当前笔记和父目录保留编辑状态，后续写回新路径，删除目录关闭受影响文档', (t) async {
    final d = await run(t, content: '第一版');
    await tapItem(t, find.byTooltip('编辑'));
    await t.enterText(find.byType(TextField), '第二版');
    await tapItem(t, find.byTooltip('文件管理'));
    await longItem(t, '旅行');
    expect(find.text('新建文件夹'), findsOneWidget);
    expect(find.text('新建文件'), findsOneWidget);
    await shot(t, 'folder-menu');
    await renameItem(t, '出游');
    expect(d.files.saved, '第二版');
    expect(d.active!.last, '出游/周末徒步计划.md');
    expect(d.active!.expanded, contains('出游'));
    expect(d.active!.expanded, isNot(contains('旅行')));
    expect(find.byType(Editor), findsOneWidget);
    expect(t.testTextInput.isVisible, isFalse);
    await longItem(t, '周末徒步计划');
    await renameItem(t, '徒步.md');
    expect(d.active!.last, '出游/徒步.md');
    await t.tapAt(const Offset(354, 440));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField), '第三版');
    expect(d.draft(d.active!, '出游/徒步.md').existsSync(), isTrue);
    await t.pump(const Duration(seconds: 3));
    expect(d.files.saves, ['旅行/周末徒步计划.md', '出游/徒步.md']);
    await tapItem(t, find.byTooltip('文件管理'));
    await longItem(t, '出游');
    await tapItem(t, find.text('删除'));
    expect(find.textContaining('全部内容'), findsOneWidget);
    expect(d.files.documents.length, 2);
    await tapItem(t, find.text('确认删除'));
    expect(d.files.documents, isEmpty);
    expect(d.files.folders, contains('工作'));
    expect(d.active!.last, isEmpty);
    expect(find.byType(Editor), findsNothing);
    expect(find.byType(FileTree), findsOneWidget);
    await t.pump(const Duration(seconds: 3));
    expect(d.files.saves.length, 2);
  });

  testWidgets('当前文件无法保存时阻止删除父文件夹并保留本地草稿', (t) async {
    final d = await run(t, content: '原文');
    d.files.rejectSave = true;
    await tapItem(t, find.byTooltip('编辑'));
    await t.enterText(find.byType(TextField), '离线修改');
    await tapItem(t, find.byTooltip('文件管理'));
    await longItem(t, '旅行');
    await tapItem(t, find.text('删除'));
    await tapItem(t, find.text('确认删除'));
    expect(d.files.actions, isEmpty);
    expect(d.draft(d.active!, d.active!.last).existsSync(), isTrue);
    expect(find.byType(Editor), findsOneWidget);
    await t.pump(const Duration(seconds: 6));
    await t.pumpAndSettle();
  });

  testWidgets('源码编辑和表格编辑时取消侧栏设置不唤起键盘', (t) async {
    await run(t);
    await tapItem(t, find.byTooltip('编辑'));
    await tapItem(t, find.text('07:30'));
    for (final source in [false, true]) {
      if (source) {
        await tapItem(t, find.byTooltip('更多'));
        await tapItem(t, find.text('源码模式'));
      }
      expect(t.testTextInput.isVisible, isTrue);
      await tapItem(t, find.byTooltip('文件管理'));
      await tapItem(t, find.byTooltip('设置'));
      await tapItem(t, find.text('关于'));
      for (int i = 0; i < 2; i++) {
        await t.tapAt(const Offset(23, 95));
        await t.pumpAndSettle();
        expect(t.testTextInput.isVisible, isFalse);
      }
      await t.tapAt(const Offset(356, 440));
      await t.pumpAndSettle();
      expect(t.testTextInput.isVisible, isFalse);
    }
  });

  testWidgets('切库后留在文件管理，不读取历史文档，手动选择才打开', (t) async {
    final d = await run(t);
    d.vaults.add(d.nas.vault);
    await tapItem(t, find.byTooltip('文件管理'));
    await tapItem(t, find.text('Notebook'));
    await tapItem(t, find.text('share'));
    expect(d.nas.reads, isEmpty);
    expect(find.byType(FileTree), findsOneWidget);
    expect(find.text('服务器'), findsOneWidget);
    expect(find.byType(Reader), findsNothing);
    await tapItem(t, find.text('服务器'));
    expect(d.nas.reads, ['服务器.md']);
    expect(find.byType(Reader), findsOneWidget);
  });

  testWidgets('本地展开慢目录不转圈，收起再展开保留列表', (t) async {
    final d = await run(t);
    await tapItem(t, find.byTooltip('文件管理'));
    final first = d.files.pending['工作'] = Completer<List<Item>>();
    await t.tap(find.text('工作'));
    await t.pump();
    expect(find.byType(CircularProgressIndicator), findsNothing);
    first.complete([Item('工作/周报.md', false)]);
    await t.pumpAndSettle();
    expect(find.text('周报'), findsOneWidget);
    await tapItem(t, find.text('工作'));
    final next = d.files.pending['工作'] = Completer<List<Item>>();
    await t.tap(find.text('工作'));
    await t.pump();
    expect(find.text('周报'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    next.complete([Item('工作/新版.md', false)]);
    await t.pumpAndSettle();
    expect(find.text('新版'), findsOneWidget);
  });

  testWidgets('SMB 无响应时可立即切回本地，旧请求不改列表，重启仍停在文件管理', (t) async {
    final calls = trackLibraries();
    final d = await run(t);
    d.vaults.add(d.nas.vault);
    await tapItem(t, find.byTooltip('文件管理'));
    final old = d.nas.pending[''] = Completer<List<Item>>();
    await tapItem(t, find.text('Notebook'));
    await tapItem(t, find.text('share'));
    await t.pump(const Duration(seconds: 2));
    expect(find.text('正在连接共享…'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.byType(RefreshProgressIndicator), findsNothing);
    final local = d.files.pending[''] = Completer<List<Item>>();
    await tapItem(t, find.text('share'));
    await tapItem(t, find.text('Notebook'));
    expect(find.text('周末徒步计划'), findsOneWidget);
    expect(find.text('正在连接共享…'), findsNothing);
    expect(calls, ['disconnect']);
    expect(d.files.reads, ['旅行/周末徒步计划.md']);
    expect(find.byType(Reader), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    local.complete([Item('本地.md', false)]);
    await t.pumpAndSettle();
    old.complete([Item('远端.md', false)]);
    await t.pumpAndSettle();
    expect(find.text('本地'), findsOneWidget);
    expect(find.text('远端'), findsNothing);
    expect(d.nas.vault.directories[''], isNull);
    final restart = TestDevice(d.directory);
    await t.runAsync(restart.load);
    expect(restart.resumeDocument, isFalse);
    expect(restart.active!.last, '旅行/周末徒步计划.md');
    await t.pumpWidget(Mistnote(restart));
    await t.pumpAndSettle();
    expect(find.byType(FileTree), findsOneWidget);
    expect(find.byType(Reader), findsNothing);
  });

  testWidgets('手动下拉时只有一个刷新圈，目录保留，更新完成后自动消失', (t) async {
    final d = await run(t);
    d.vaults.add(d.nas.vault);
    await tapItem(t, find.byTooltip('文件管理'));
    await tapItem(t, find.text('Notebook'));
    await tapItem(t, find.text('share'));
    final listing = d.nas.pending[''] = Completer<List<Item>>();
    await t.dragFrom(const Offset(155, 155), const Offset(0, 425));
    await t.pump();
    await t.pump(const Duration(milliseconds: 250));
    await t.pump(const Duration(milliseconds: 150));
    expect(find.byType(RefreshProgressIndicator), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.text('服务器'), findsOneWidget);
    expect(d.nas.listings, ['', '']);
    await shot(t, 'pull-refresh');
    listing.complete([Item('新笔记.md', false)]);
    await t.pumpAndSettle();
    expect(find.byType(RefreshProgressIndicator), findsNothing);
    expect(find.text('新笔记'), findsOneWidget);
  });

  testWidgets('可见时静默检查展开目录，超时可重试，离开文件管理停止轮询', (t) async {
    final d = await run(t);
    await tapItem(t, find.byTooltip('文件管理'));
    d.files.listings.clear();
    d.files.documents.add('旅行/新路线.md');
    await t.pump(const Duration(seconds: 21));
    await t.pumpAndSettle();
    expect(d.files.listings, ['', '旅行']);
    expect(find.text('新路线'), findsOneWidget);
    final stall = d.files.pending[''] = Completer<List<Item>>();
    await t.pump(const Duration(seconds: 20));
    await t.pump(const Duration(seconds: 16));
    await t.pumpAndSettle();
    expect(find.text('读取超时 · 重试'), findsOneWidget);
    expect(find.byType(RefreshProgressIndicator), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.text('新路线'), findsOneWidget);
    d.files.pending.clear();
    d.files.documents.add('恢复.md');
    await tapItem(t, find.text('读取超时 · 重试'));
    stall.complete([]);
    await t.pumpAndSettle();
    expect(find.text('恢复'), findsOneWidget);
    await tapItem(t, find.text('新路线'));
    d.files.listings.clear();
    await t.pump(const Duration(seconds: 45));
    expect(d.files.listings, isEmpty);
  });

  testWidgets('长按库列表项可取消或移除其他库，不动原文件及当前阅读状态', (t) async {
    final calls = trackLibraries();
    final d = await run(t);
    d.vaults.add(d.nas.vault);
    d.nas.vault.directories.seed([Item('远端.md', false)]);
    await tapItem(t, find.byTooltip('文件管理'));
    await tapItem(t, find.text('Notebook'));
    await shot(t, 'vaults');
    await holdVault(t, 'share');
    expect(find.byType(BottomSheet), findsOneWidget);
    expect(find.textContaining('NAS 上的文件和文件夹都会保留'), findsOneWidget);
    await shot(t, 'remove-vault');
    await tapItem(t, find.text('取消'));
    expect(calls, isEmpty);
    expect(d.vaults, hasLength(2));
    await holdVault(t, 'share');
    await tapItem(t, find.text('删除库'));
    expect(calls, ['disconnect']);
    expect(d.vaults, [d.files.vault]);
    expect(d.active, d.files.vault);
    expect(d.resumeDocument, isTrue);
    expect(find.byType(Reader), findsOneWidget);
    expect(d.nas.actions, isEmpty);
    expect(d.nas.vault.directories[''], isNull);
    expect(d.config.readAsStringSync(), isNot(contains('192.168.1.10')));
    await t.pump(const Duration(seconds: 5));
    await t.pumpAndSettle();
  });

  testWidgets('退至后台不轮询，回到前台刷新文件管理，不扫描收起的目录', (t) async {
    final d = await run(t);
    await tapItem(t, find.byTooltip('文件管理'));
    await tapItem(t, find.text('旅行'));
    d.files.listings.clear();
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    d.files.documents.add('再次打开.md');
    await t.pump(const Duration(seconds: 45));
    expect(d.files.listings, isEmpty);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await t.pumpAndSettle();
    expect(d.files.listings, ['']);
    expect(find.text('再次打开'), findsOneWidget);
    expect(find.byType(RefreshProgressIndicator), findsNothing);
  });

  testWidgets('移除当前库后只列出剩余库，移除最后一个库回到添加页', (t) async {
    final calls = trackLibraries();
    final d = await run(t);
    d.vaults.add(d.nas.vault);
    await tapItem(t, find.byTooltip('文件管理'));
    await tapItem(t, find.text('Notebook'));
    await holdVault(t, 'Notebook');
    expect(find.textContaining('手机上的文件和文件夹都会保留'), findsOneWidget);
    await tapItem(t, find.text('删除库'));
    expect(calls, ['release']);
    expect(d.active, d.nas.vault);
    expect(d.nas.reads, isEmpty);
    expect(find.text('服务器'), findsOneWidget);
    expect(d.resumeDocument, isFalse);
    await t.pump(const Duration(seconds: 5));
    await t.pumpAndSettle();
    await holdVault(t, 'share');
    await tapItem(t, find.text('删除库'));
    expect(calls, ['release', 'disconnect']);
    expect(d.active, isNull);
    expect(d.vaults, isEmpty);
    expect(d.files.actions, isEmpty);
    expect(d.nas.actions, isEmpty);
    expect(find.text('打开本地目录'), findsOneWidget);
    expect(find.text('添加 SMB 共享'), findsOneWidget);
    expect(jsonDecode(d.config.readAsStringSync())['vaults'], isEmpty);
    await t.pump(const Duration(seconds: 5));
    await t.pumpAndSettle();
  });

  testWidgets('移除当前库前若保存失败则保留访问权限和本机草稿', (t) async {
    final calls = trackLibraries();
    final d = await run(t, content: '原文');
    d.files.rejectSave = true;
    await tapItem(t, find.byTooltip('编辑'));
    await t.enterText(find.byType(TextField), '未写回');
    await tapItem(t, find.byTooltip('文件管理'));
    await holdVault(t, 'Notebook');
    await tapItem(t, find.text('删除库'));
    expect(calls, isEmpty);
    expect(d.active, d.files.vault);
    expect(d.draft(d.active!, d.active!.last).existsSync(), isTrue);
    expect(find.byType(Editor), findsOneWidget);
    await t.pump(const Duration(seconds: 6));
    await t.pumpAndSettle();
  });

  testWidgets('两侧面板与大纲定位', (t) async {
    await run(t);
    await t.tap(find.byTooltip('文件管理'));
    await t.pumpAndSettle();
    await shot(t, 'files');
    expect(t.getSize(find.byType(LibraryPanel)).width, 390 * .75);
    expect(find.byTooltip('新建文件'), findsOneWidget);
    expect(find.byTooltip('新建文件夹'), findsOneWidget);
    await t.tapAt(const Offset(365, 380));
    await t.pumpAndSettle();
    await t.dragFrom(const Offset(325, 138), const Offset(-270, 0));
    await t.pumpAndSettle();
    await shot(t, 'outline');
    expect(t.getSize(find.byType(OutlinePanel)).width, 390 * .75);
    expect(find.text('大纲'), findsOneWidget);
    await t.tap(find.text('备注').last);
    await t.pumpAndSettle();
    expect(find.text('大纲'), findsNothing);
  });
  testWidgets('中文组词与语法隐藏保持原始文本偏移', (t) async {
    final ctrl = LiveText('## 中文 **标记**')..active = true;
    addTearDown(ctrl.dispose);
    await t.pumpWidget(
      MaterialApp(
        theme: mistTheme(false),
        home: Material(child: TextField(controller: ctrl)),
      ),
    );
    ctrl.selection = const TextSelection.collapsed(offset: 8);
    final span = ctrl.buildTextSpan(
      context: t.element(find.byType(TextField)),
      style: null,
      withComposing: true,
    );
    expect(span.toPlainText(), ctrl.text);
    expect(
      span.children!.whereType<TextSpan>().where((s) => s.text == '**').first.style?.fontSize,
      isNot(.01),
    );
    ctrl.value = ctrl.value.copyWith(composing: const TextRange(start: 3, end: 5));
    expect(
      ctrl
          .buildTextSpan(context: t.element(find.byType(TextField)), style: null, withComposing: true)
          .toPlainText(),
      ctrl.text,
    );
  });

  testWidgets('空文档创建、自动保存、重命名、移动和二次确认删除', (t) async {
    final d = await run(t);
    Future<void> tap(Finder f) async {
      await t.tap(f);
      await t.pumpAndSettle();
    }

    Future<void> typeName(String name) async {
      await t.enterText(find.byType(TextField).last, name);
      await tap(find.text('确定'));
      await t.pump(const Duration(milliseconds: 600));
    }

    await tap(find.byTooltip('文件管理'));
    await tap(find.byTooltip('新建文件夹'));
    await typeName('草稿');
    await tap(find.byTooltip('新建文件'));
    await typeName('清单.md');
    expect(find.byType(Editor), findsOneWidget);
    await t.enterText(find.byType(TextField), '# 物品\n\n茶杯');
    await t.pump(const Duration(milliseconds: 2100));
    expect(d.files.saved, '# 物品\n\n茶杯');
    await tap(find.byTooltip('更多'));
    await tap(find.text('重命名'));
    await typeName('茶单');
    await tap(find.byTooltip('更多'));
    await tap(find.text('移动'));
    await tap(find.text('工作'));
    await tap(find.byTooltip('更多'));
    await tap(find.text('删除'));
    expect(d.files.actions.length, 4);
    await tap(find.text('确认删除'));
    expect(d.files.actions, [
      'create 旅行/草稿',
      'create 旅行/清单.md',
      'move 旅行/清单.md 旅行/茶单.md',
      'move 旅行/茶单.md 工作/茶单.md',
      'delete 工作/茶单.md',
    ]);
  });

  testWidgets('长文上滑沉浸、向下恢复，表格横滑不触发侧栏', (t) async {
    final long =
        '| 项目 | 时间 | 负责人 | 详细资料 | 地点 |\n|---|---|---|---|---|\n| 出发 | 09:00 | 李华 | 这里是一个需要横向查看的单元格 | 车站 |\n\n${'正文段落内容。\n\n' * 55}';
    await run(t, content: long);
    await t.dragFrom(const Offset(300, 180), const Offset(-170, 0));
    await t.pumpAndSettle();
    expect(find.text('大纲'), findsNothing);
    await shot(t, 'wide');
    await t.dragFrom(const Offset(150, 590), const Offset(0, -210));
    await t.pumpAndSettle();
    expect(find.byTooltip('编辑').hitTestable(), findsNothing);
    await t.dragFrom(const Offset(160, 300), const Offset(0, 100));
    await t.pumpAndSettle();
    expect(find.byTooltip('编辑').hitTestable(), findsOneWidget);
    await t.pump(const Duration(seconds: 1));
  });

  testWidgets('表格插列后撤销，普通段落工具栏加粗', (t) async {
    await run(t);
    await t.tap(find.byTooltip('编辑'));
    await t.pumpAndSettle();
    await t.longPress(find.text('07:30'));
    await t.pumpAndSettle();
    await t.tap(find.text('在右侧插入列'));
    await t.pumpAndSettle();
    final state = t.state<EditorState>(find.byType(Editor));
    expect(state.buffer.index.tables.single.columns, 5);
    state.history(false);
    await t.pumpAndSettle();
    expect(state.buffer.text, sample);
    final field = find.byType(TextField).first;
    await t.tap(field);
    await t.pumpAndSettle();
    final c = t.widget<TextField>(field).controller!;
    c.selection = const TextSelection(baseOffset: 3, extentOffset: 5);
    state.format('**', '**');
    await t.pump();
    expect(state.buffer.text, startsWith('## **出发**'));
    await t.pump(const Duration(seconds: 3));
  });
}
