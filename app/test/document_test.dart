import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mistnote/document.dart';
import 'package:mistnote/storage.dart';

class Memory extends Files {
  Uint8List bytes;
  Completer<void>? gate;
  bool offline = false;
  Memory(String data) : bytes = utf8.encode(data), super(Vault({'name': '临时库', 'tree': 'test'}));
  @override
  Future<Uint8List> read(String path) async => bytes;
  @override
  Future<void> save(String path, Uint8List bytes, Uint8List expected) async {
    if (offline) throw PlatformException(code: 'io', message: '断开');
    if (base64Encode(expected) != base64Encode(digest(this.bytes))) throw PlatformException(code: 'changed');
    await gate?.future;
    this.bytes = bytes;
  }
}

class Listing extends Files {
  Listing() : super(Vault({'tree': 'test', 'name': '笔记'}));
  final requests = <Completer<List<Item>>>[];
  @override
  Future<List<Item>> list(String path) {
    final next = Completer<List<Item>>();
    requests.add(next);
    return next.future;
  }
}

void main() {
  test('目录刷新共用请求，内容未变复用快照，迟到的列表不能覆盖新文件', () async {
    final src = Listing();
    final cache = src.vault.directories;
    cache.seed([Item('一.md', false)]);
    final snapshot = cache[''];
    await cache.refresh(src, '', first: true);
    expect(src.requests, isEmpty);
    final request = cache.refresh(src, '');
    expect(cache.refresh(src, ''), same(request));
    src.requests.single.complete([Item('一.md', false)]);
    await request;
    expect(cache[''], same(snapshot));
    final stale = cache.refresh(src, '');
    cache.created(Item('二.md', false));
    src.requests.last.complete([]);
    await stale;
    expect(cache['']!.map((e) => e.path), ['一.md', '二.md']);
    expect(jsonEncode(src.vault), isNot(contains('二.md')));
  });

  test('父文件夹重命名、移除及后台刷新时同步更新目录快照', () async {
    final src = Listing();
    final cache = src.vault.directories;
    cache.seed([Item('A', true), Item('AB', true)]);
    final child = cache.refresh(src, 'A');
    src.requests.single.complete([Item('A/一.md', false)]);
    await child;
    src.vault.remap(Item('A', true), 'B');
    expect(cache['A'], isNull);
    expect(cache['B']!.single.path, 'B/一.md');
    final lateChild = cache.refresh(src, 'B');
    final root = cache.refresh(src, '');
    src.requests.last.complete([Item('AB', true)]);
    await root;
    src.requests[1].complete([Item('B/二.md', false)]);
    await lateChild;
    expect(cache['B'], isNull);
    expect(cache['']!.single.path, 'AB');
  });

  test('目录变更逐级更新上次文件、展开状态和滚动位置，保留同名前缀的其他目录', () {
    final vault = Vault(
      {'tree': 'test', 'name': '笔记'},
      last: 'A/目录/笔记.md',
      folders: {'A', 'A/目录', 'AB'},
      scroll: {'A/目录/笔记.md': 153.0, 'AB/其他.md': 40.0},
    );
    vault.remap(Item('A', true), 'B');
    expect(vault.last, 'B/目录/笔记.md');
    expect(vault.expanded, {'B', 'B/目录', 'AB'});
    expect(vault.positions, {'B/目录/笔记.md': 153.0, 'AB/其他.md': 40.0});
    vault.remap(Item('B', true), null);
    expect(vault.last, isEmpty);
    expect(vault.expanded, {'AB'});
    expect(vault.positions, {'AB/其他.md': 40.0});
  });

  test('旧版文档库配置保留库和文件，主题默认跟随系统', () async {
    final dir = Directory.systemTemp.createTempSync();
    addTearDown(() => dir.deleteSync(recursive: true));
    final device = DeviceState(dir);
    final vault = Vault({'tree': 'test', 'name': '本地'}, last: '工作.md');
    device.config.writeAsStringSync(
      jsonEncode({
        'vaults': [vault],
        'active': vault.id,
      }),
    );
    await device.load();
    expect(device.resumeDocument, isTrue);
    expect(device.active!.last, '工作.md');
    expect(device.themeMode.value.name, 'system');
  });

  test('SMB 地址可只填主机或包含端口、共享、子目录，不混入账号或上级路径', () {
    expect(SmbAddress.parse(' 192.168.1.14 ')!.path, isEmpty);
    expect(SmbAddress.parse('smb://NAS')!.host, 'nas');
    expect(SmbAddress.parse('nas', port: '1445')!.port, 1445);
    expect(SmbAddress.parse('smb://[::1]:1445/share/My%20Docs')!.path, ['share', 'My Docs']);
    expect(SmbAddress.parse(r'\\NAS\share\中文')!.path, ['share', '中文']);
    for (final bad in [
      '',
      '/home/user/share',
      'smb://',
      'host:65536',
      'nas:0',
      'nas:no',
      'smb://usr:pwd@host/share',
      'nas/share/../other',
      'nas/share/%2e%2e',
      'nas/share/a%2fb',
      'http://nas',
      'nas/?q=a',
    ]) {
      expect(SmbAddress.parse(bad), isNull, reason: bad);
    }
  });

  test('标题偏移排除围栏、保留重复章节和中文', () {
    const doc = '# 标题\n内容\n~~~dart\n# 不显示\n~~~\n## 内容\n## 内容\n末章\n===\n';
    final h = MarkdownIndex(doc).headings;
    expect(h.map((v) => v.label), ['标题', '内容', '内容', '末章']);
    expect(h[2].offset, doc.lastIndexOf('##'));
    expect(h[3].level, 1);
  });
  test('单元格编辑保留表头、对齐、转义和前后正文', () {
    const doc = '开头\n| 名称 | 数量 |\n| :--- | ---: |\n| A\\|B | 20 |\n\n末尾';
    final t = MarkdownIndex(doc).tables.single;
    expect(t.cell(doc, 2, 0), 'A|B');
    expect(doc.replaceRange(t.start, t.end, t.edit(doc, 2, 1, '3|4')), doc.replaceFirst('20', r'3\|4'));
    final more = t.change(doc, 2, 0, GridAction.right);
    final u = MarkdownIndex(more).tables.single;
    expect(u.columns, 3);
    expect(u.cell(more, 2, 2), '20');
    expect(u.change(more, 2, 1, GridAction.removeColumn), doc.substring(t.start, t.end));
  });
  test('插入与删除行，源码切换共享撤销链', () {
    const doc = '| 地点 | 天气 |\n| --- | --- |\n| 上海 | 晴 |';
    final buf = DocumentBuffer(doc, (_) {});
    final table = buf.index.tables.single;
    buf.replace(0, doc.length, table.change(doc, 2, 1, GridAction.below));
    expect(buf.index.tables.single.rows.length, 4);
    buf.undo();
    expect(buf.text, doc);
    buf.redo();
    expect(buf.index.tables.single.rows.length, 4);
  });
  test('相对图片不能越过库根目录', () {
    expect(relativeFile('笔记/a.md', '../图/1%202.png'), '图/1 2.png');
    for (final url in ['../x.png', '%2e%2e/x', '//other/share', 'file:///etc/a', 'a%2fb', '..%5cfoo']) {
      expect(relativeFile('a.md', url), isNull, reason: url);
    }
  });
  test('原有 BOM 和 CRLF 写回保留，浏览不写回', () async {
    final dir = Directory.systemTemp.createTempSync();
    addTearDown(() => dir.deleteSync(recursive: true));
    final f = Memory('\uFEFF# 文件\r\n内容\r\n');
    final n = await Note.open(f, 'a.md', File('${dir.path}/draft'));
    expect(n.text, '# 文件\n内容\n');
    n.edit('${n.text}追加\n');
    expect(await n.flush(), true);
    expect(f.bytes, utf8.encode('\uFEFF# 文件\r\n内容\r\n追加\r\n'));
    expect(n.draft.existsSync(), false);
    n.dispose();
  });
  test('断网恢复草稿，检测其他设备改动，不覆盖 NAS', () async {
    final dir = Directory.systemTemp.createTempSync();
    addTearDown(() => dir.deleteSync(recursive: true));
    final f = Memory('旧文件')..offline = true;
    final draft = File('${dir.path}/draft');
    final n = await Note.open(f, 'a.md', draft);
    n.edit('我的改动');
    expect(await n.flush(), false);
    n.dispose();
    f.offline = false;
    final restored = await Note.open(f, 'a.md', draft);
    expect(restored.text, '我的改动');
    f.bytes = utf8.encode('外部改动');
    expect(await restored.flush(), false);
    expect(restored.conflict, true);
    expect(utf8.decode(f.bytes), '外部改动');
    expect(draft.existsSync(), true);
    restored.dispose();
  });
  test('写入期间的新修改不能被旧结果清除', () async {
    final dir = Directory.systemTemp.createTempSync();
    addTearDown(() => dir.deleteSync(recursive: true));
    final f = Memory('旧文件')..gate = Completer();
    final n = await Note.open(f, 'a.md', File('${dir.path}/draft'));
    n.edit('第一个');
    final saving = n.flush();
    n.edit('第二个');
    f.gate!.complete();
    await saving;
    expect(n.dirty, true);
    expect(n.draft.existsSync(), true);
    expect(await n.flush(), true);
    expect(utf8.decode(f.bytes), '第二个');
    n.dispose();
  });
}
