import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' show ThemeMode;
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

String base(String path) => path.split('/').last;
String parent(String path) => path.contains('/') ? path.substring(0, path.lastIndexOf('/')) : '';
String join(String folder, String leaf) => folder.isEmpty ? leaf : '$folder/$leaf';
final markdownExt = RegExp(r'\.(md|markdown)$', caseSensitive: false);
String titleOf(String path) => base(path).replaceFirst(markdownExt, '');
String? relativeFile(String current, String link) {
  final uri = Uri.tryParse(link);
  if (uri == null || uri.hasScheme || uri.hasAuthority || uri.path.startsWith('/')) return null;
  final parts = current.split('/')..removeLast();
  for (final part in uri.pathSegments) {
    if (part == '.' || part.isEmpty) continue;
    if (part.contains('/') || part.contains('\\') || part.contains(':')) return null;
    if (part == '..') {
      if (parts.isEmpty) return null;
      parts.removeLast();
    } else {
      parts.add(part);
    }
  }
  return parts.join('/');
}

String describe(Object e) => e is PlatformException
    ? e.message ?? '操作失败'
    : e is TimeoutException
    ? '读取超时'
    : e is FormatException
    ? '文件不是有效的 UTF-8 文本'
    : '文件操作失败，请检查存储空间或连接';

class Vault {
  // Session-only snapshots. Neither file contents nor listings are persisted.
  final directories = DirectoryCache();
  final Map<String, String> info;
  final Set<String> expanded;
  final Map<String, double> positions;
  String last;
  Vault(this.info, {this.last = '', Set<String>? folders, Map<String, double>? scroll})
    : expanded = folders ?? {},
      positions = scroll ?? {};
  bool get remote => !info.containsKey('tree');
  String get name => info['name']!;
  // Update only the exact item or its descendants, never same-prefix siblings.
  void remap(Item item, String? target) {
    directories.changed(item, target);
    final nextPositions = <String, double>{};
    final nextExpanded = <String>{};
    for (final entry in positions.entries) {
      final path = item.remap(entry.key, target);
      if (path != null) nextPositions[path] = entry.value;
    }
    for (final dir in expanded) {
      final path = item.remap(dir, target);
      if (path != null) nextExpanded.add(path);
    }
    positions
      ..clear()
      ..addAll(nextPositions);
    expanded
      ..clear()
      ..addAll(nextExpanded);
    last = item.remap(last, target) ?? '';
  }

  late final id = sha256
      .convert(
        utf8.encode(
          jsonEncode([
            for (final key in ['tree', 'host', 'port', 'share', 'root', 'user', 'domain']) info[key],
          ]),
        ),
      )
      .toString();
  Map<String, dynamic> toJson() => {
    'info': info,
    'last': last,
    'open': expanded.toList(),
    'positions': positions,
  };
  factory Vault.restore(Map map) => Vault(
    Map<String, String>.from(map['info']),
    last: map['last'],
    folders: Set<String>.from(map['open']),
    scroll: Map<String, double>.from(map['positions']),
  );
}

class Item {
  final String path;
  final bool folder;
  Item(this.path, this.folder);
  @override
  bool operator ==(Object other) => other is Item && other.path == path && other.folder == folder;
  @override
  int get hashCode => Object.hash(path, folder);

  static int compare(Item a, Item b) {
    if (a.folder != b.folder) return a.folder ? -1 : 1;
    return a.path.toLowerCase().compareTo(b.path.toLowerCase());
  }

  bool contains(String other) => path == other || (folder && other.startsWith('$path/'));
  String? remap(String other, String? target) {
    if (!contains(other)) return other;
    return target == null ? null : target + other.substring(path.length);
  }
}

/// A vault owns its directory snapshots, so rebuilding the drawer or returning
/// to a vault never throws away a good listing while its replacement is in flight.
class DirectoryCache {
  final _entries = <String, List<Item>>{};
  final _pending = <String, Future<void>>{};
  bool _justConnected = false;

  List<Item>? operator [](String path) => _entries[path];

  void seed(List<Item> root) {
    _entries[''] = root;
    _justConnected = true;
  }

  Future<void> refresh(Files source, String path, {bool first = false}) {
    if (path.isEmpty && _justConnected) {
      _justConnected = false;
      if (first) return Future.value();
    }
    final existing = _pending[path];
    if (existing != null) return existing;
    late final Future<void> request;
    request = source
        .list(path)
        .timeout(const Duration(seconds: 15))
        .then((items) {
          if (!identical(_pending[path], request)) return;
          final previous = _entries[path];
          // Do not rebuild a large tree on every poll if its listing is unchanged.
          if (listEquals(previous, items)) return;
          if (previous != null) {
            final folders = {
              for (final item in items)
                if (item.folder) item.path,
            };
            for (final old in previous) {
              if (old.folder && !folders.contains(old.path)) _prune(old);
            }
          }
          _entries[path] = items;
        })
        .whenComplete(() {
          if (identical(_pending[path], request)) _pending.remove(path);
        });
    _pending[path] = request;
    return request;
  }

  void _prune(Item dir) {
    _entries.removeWhere((path, _) => dir.contains(path));
    _pending.removeWhere((path, _) => dir.contains(path));
  }

  void detach({bool forget = false}) {
    _pending.clear();
    _justConnected = false;
    if (forget) _entries.clear();
  }

  void created(Item entry) {
    final dir = parent(entry.path);
    _pending.remove(dir);
    final items = _entries[dir];
    if (items == null) return;
    _entries[dir] = [
      for (final item in items)
        if (item.path != entry.path) item,
      entry,
    ]..sort(Item.compare);
  }

  void changed(Item item, String? target) {
    final dir = parent(item.path);
    _pending.remove(dir);
    final items = _entries[dir];
    if (items != null) _entries[dir] = items.where((e) => e.path != item.path).toList();
    if (item.folder) {
      final branch = {
        for (final path in _entries.keys)
          if (item.contains(path)) path: _entries[path]!,
      };
      _prune(item);
      if (target != null) {
        for (final entry in branch.entries) {
          _entries[item.remap(entry.key, target)!] = [
            for (final child in entry.value) Item(item.remap(child.path, target)!, child.folder),
          ];
        }
      }
    }
    if (target != null) created(Item(target, item.folder));
  }
}

// A server alone means "show this server's published shares". A complete
// address is also accepted for hidden shares and libraries in a subfolder.
class SmbAddress {
  final String host;
  final int port;
  final List<String> path;
  const SmbAddress._(this.host, this.port, this.path);

  static SmbAddress? parse(String input, {String port = '445'}) {
    var text = input.trim().replaceAll('\\', '/');
    text = text.replaceFirst(RegExp(r'^(smb:)?//', caseSensitive: false), '');
    final server = text.split('/').first;
    if (server.isEmpty ||
        server.endsWith(':') ||
        RegExp(r'[\s@%?#]').hasMatch(server) ||
        text.contains(RegExp(r'[?#]'))) {
      return null;
    }
    final uri = Uri.tryParse('smb://$server');
    if (uri == null || uri.host.isEmpty) return null;
    final number = server.lastIndexOf(':') > server.lastIndexOf(']') ? uri.port : int.tryParse(port.trim());
    if (number == null || number < 1 || number > 65535) return null;
    try {
      // A pasted path can mix literal Chinese characters and UTF-8 escapes.
      // Decode only escaped bytes, keeping each component separate for validation.
      final escaped = RegExp(r'(?:%[0-9A-Fa-f]{2})+');
      final path = text
          .split('/')
          .skip(1)
          .where((p) => p.isNotEmpty)
          .map((part) => part.replaceAllMapped(escaped, (m) => Uri.decodeComponent(m[0]!)))
          .toList();
      if (path.any(
        (p) => p.trim().isEmpty || p == '.' || p == '..' || RegExp(r'[\\/:\x00-\x1f]').hasMatch(p),
      )) {
        return null;
      }
      return SmbAddress._(uri.host, number, path);
    } on FormatException {
      return null;
    } on ArgumentError {
      return null;
    }
  }
}

class Files {
  final Vault vault;
  final String _secret;
  Files(this.vault, [this._secret = '']);
  static const channel = MethodChannel('mistnote/files');
  static Future<List<String>> shares(Map<String, String> connection, String password) async =>
      await channel.invokeListMethod<String>('shares', {
        'vault': {...connection, 'password': password},
      }) ??
      [];

  static Future<Vault?> pick() async {
    final info = await channel.invokeMapMethod<String, String>('pick');
    return info == null ? null : Vault(info);
  }

  Future<T?> _call<T>(String method, String path, {Uint8List? bytes, Uint8List? expected, String? to}) =>
      channel.invokeMethod<T>(method, {
        'vault': {...vault.info, if (vault.remote) 'password': _secret},
        'path': path,
        'bytes': ?bytes,
        'expected': ?expected,
        'destination': ?to,
      });
  Future<List<Item>> list(String path) async {
    final values = await _call<List>('list', path);
    final items = <Item>[];
    for (final m in values!) {
      final name = m['name'] as String;
      if (name.startsWith('.') || name.contains('/') || name.contains('\\')) continue;
      if (m['folder'] || markdownExt.hasMatch(name)) items.add(Item(join(path, name), m['folder']));
    }
    items.sort(Item.compare);
    return items;
  }

  Future<Uint8List> read(String path) async => (await _call<Uint8List>('read', path))!;
  Future<void> create(String path, {bool folder = false, Uint8List? bytes}) =>
      _call<void>(folder ? 'mkdir' : 'create', path, bytes: bytes);
  Future<void> save(String path, Uint8List bytes, Uint8List expected) =>
      _call<void>('save', path, expected: expected, bytes: bytes);
  Future<void> move(String path, String dest, Uint8List expected) =>
      _call<void>('move', path, to: dest, expected: expected);
  Future<void> delete(String path, Uint8List expected) => _call<void>('delete', path, expected: expected);
  Future<void> renameFolder(String path, String target) => _call<void>('renameFolder', path, to: target);
  Future<void> deleteFolder(String path) => _call<void>('deleteFolder', path);
}

class DeviceState {
  final themeMode = ValueNotifier(ThemeMode.system);
  void setTheme(ThemeMode mode) {
    themeMode.value = mode;
    persist();
  }

  final Directory directory;
  final secrets = const FlutterSecureStorage();
  final vaults = <Vault>[];
  Vault? active;
  bool resumeDocument = true;
  DeviceState(this.directory);
  File get config => File('${directory.path}/library.json');
  File draft(Vault vault, String path) =>
      File('${directory.path}/${vault.id}-${sha256.convert(utf8.encode(path))}.draft');
  bool hasDraft(Vault vault, Item item) {
    if (!item.folder) return draft(vault, item.path).existsSync();
    for (final file in directory.listSync(followLinks: false).whereType<File>()) {
      if (!base(file.path).startsWith('${vault.id}-') || !file.path.endsWith('.draft')) continue;
      final path = jsonDecode(file.readAsStringSync())['path'] as String?;
      if (path != null && item.contains(path)) return true;
    }
    return false;
  }

  Future<void> load() async {
    if (!await config.exists()) return;
    final map = jsonDecode(await config.readAsString());
    resumeDocument = map['resumeDocument'] as bool? ?? true;
    themeMode.value = ThemeMode.values.where((m) => m.name == map['theme']).firstOrNull ?? ThemeMode.system;
    for (final v in map['vaults']) {
      vaults.add(Vault.restore(v));
    }
    active = vaults.where((v) => v.id == map['active']).firstOrNull;
  }

  Future<Files> connect(Vault v) async =>
      Files(v, v.remote && v.info['user'] != '' ? (await secrets.read(key: v.id) ?? '') : '');
  Future<void> select(Files files) async {
    final v = files.vault;
    if (v.remote && v.info['user'] != '') await secrets.write(key: v.id, value: files._secret);
    vaults.removeWhere((e) => e.id == v.id);
    vaults.add(v);
    active = v;
    resumeDocument = false;
    persist();
  }

  Future<void> disconnect(Vault vault) async {
    vault.directories.detach();
    if (vault.remote) {
      // Native teardown is queued on the SMB worker and returns immediately.
      await Files.channel.invokeMethod<void>('disconnect', {'vault': vault.info});
    }
  }

  Future<void> forget(Vault vault) async {
    if (!vaults.contains(vault)) return;
    if (vault.remote) {
      if (vault.info['user']?.isNotEmpty == true) await secrets.delete(key: vault.id);
      await disconnect(vault);
    } else {
      await Files.channel.invokeMethod<void>('release', {'vault': vault.info});
    }
    vault.directories.detach(forget: true);
    vaults.remove(vault);
    if (active == vault) {
      active = vaults.lastOrNull;
      resumeDocument = false;
    }
    persist();
  }

  void persist() {
    final tmp = File('${config.path}.part');
    tmp.writeAsStringSync(
      jsonEncode({
        'vaults': vaults,
        'active': active?.id,
        'theme': themeMode.value.name,
        'resumeDocument': resumeDocument,
      }),
    );
    tmp.renameSync(config.path);
  }
}

Uint8List digest(List<int> data) => Uint8List.fromList(sha256.convert(data).bytes);

/// One writer per document. A completed save only acknowledges its own
/// snapshot. Edits that arrived in the meantime keep their recovery file.
class Note extends ChangeNotifier {
  final Files files;
  String path;
  File draft;
  Uint8List version;
  String text;
  final bool bom, crlf;
  bool dirty = false, conflict = false;
  String? problem;
  Timer? _timer;
  Future<bool>? _saving;
  bool _closed = false;
  int _generation = 0;

  Note._(this.files, this.path, this.draft, this.version, this.text, this.bom, this.crlf);
  void relocate(String newPath, File newDraft) {
    assert(!dirty && _saving == null);
    path = newPath;
    draft = newDraft;
  }

  static Future<Note> open(Files files, String path, File draft) async {
    final bytes = await files.read(path);
    final version = digest(bytes);
    final raw = utf8.decode(bytes);
    final bom = bytes.length >= 3 && bytes[0] == 239 && bytes[1] == 187 && bytes[2] == 191;
    final note = Note._(files, path, draft, version, raw.replaceAll('\r\n', '\n'), bom, raw.contains('\r\n'));
    if (draft.existsSync()) {
      final saved = jsonDecode(await draft.readAsString());
      if (saved['text'] == note.text) {
        await draft.delete();
      } else {
        note.text = saved['text'];
        note.dirty = true;
        note.conflict = base64Encode(version) != saved['version'];
        note.problem = note.conflict ? '原文件有更新，草稿未覆盖原件' : '已恢复本机草稿，尚未写回';
      }
    }
    return note;
  }

  Uint8List get bytes => utf8.encode('${bom ? '\uFEFF' : ''}${crlf ? text.replaceAll('\n', '\r\n') : text}');
  void _backup() {
    final tmp = File('${draft.path}.part');
    tmp.writeAsStringSync(jsonEncode({'path': path, 'version': base64Encode(version), 'text': text}));
    tmp.renameSync(draft.path);
  }

  void edit(String s) {
    text = s;
    _generation++;
    dirty = true;
    try {
      _backup();
    } on FileSystemException {
      problem = '本机草稿写入失败，请检查存储空间';
    }
    _timer?.cancel();
    if (!conflict) _timer = Timer(const Duration(seconds: 2), flush);
    notifyListeners();
  }

  Future<bool> flush() async {
    _timer?.cancel();
    if (_saving != null && !(await _saving!)) return false;
    if (!dirty) return true;
    if (conflict || _closed) return false;
    return _saving ??= _write();
  }

  Future<bool> _write() async {
    final snapshot = bytes;
    final gen = _generation;
    try {
      await files.save(path, snapshot, version);
      version = digest(snapshot);
      problem = null;
      dirty = gen != _generation;
      if (dirty) {
        _backup();
      } else if (draft.existsSync()) {
        draft.deleteSync();
      }
      return true;
    } catch (e) {
      conflict = e is PlatformException && e.code == 'changed';
      problem = conflict ? '原文件有更新，未覆盖' : '未写回 · ${describe(e)}';
      return false;
    } finally {
      _saving = null;
      if (!_closed) notifyListeners();
    }
  }

  Future<void> saveCopy(String destination, {Files? to}) async {
    _timer?.cancel();
    await _saving;
    await (to ?? files).create(destination, bytes: bytes);
    if (draft.existsSync()) draft.deleteSync();
    dirty = false;
  }

  @override
  void dispose() {
    _closed = true;
    _timer?.cancel();
    super.dispose();
  }
}
