# 雾笺 Mistnote · AI 开发交接

适用于整个项目。新会话先读本文件，再按任务定位源码和测试。以下是已落地的设计决定，用户后续明确提出的变更优先。用简体中文沟通。

## 先确认当前状态

- 目标是轻量的 Android Markdown 阅读器和编辑器，直接打开手机目录或 NAS 共享里的普通文件并原地保存。**全应用延续 DSH Go 的视觉风格**。Obsidian iOS 仅参考布局和操作，保持功能精简，不主动引入其专有语法、插件、图谱等。
- Flutter 包在项目根目录下的 `app/`。先看 `app/pubspec.yaml`，在有 Git 的副本上执行 `git status --short --branch`。交接时 Mac 副本尚无初始提交，`??` 里有完整源码，单看 `git diff` 会漏掉它们。保留现有改动。
- 2026-12-12 基线为 `0.1.3+4`，Android 包名 `io.mistnote.mistnote`，最低 API 26。ARM64 拆分包的 versionCode 为 2004。该版通过静态检查、12 项单元测试、27 项组件测试和独立 Samba 测试，尚未做真机验收。后续版本以源码、构建产物和当次测试为准。
- [README.md](README.md) 记录产品行为，[docs/preview/](docs/preview/) 存放组件预览图，[docs/ANDROID_BUILD.md](docs/ANDROID_BUILD.md) 记录工具链、构建、验收和仍需实机验证的项目。只改文档时核对引用和命令即可，无需升版或重打 APK。

## 按问题找代码

下表中的 Dart 文件均在 [app/lib/](app/lib/) 下。

| 要改的部分 | 入口与关联 |
| --- | --- |
| 启动、手势、切库、文档切换、菜单与文件操作 | `main.dart` 的 `Mistnote`、`_WorkspaceState`。手动切库走 `switchVault → install(null)`，点文件走 `open → readFile → install(note)`。另看 `commit`、`changeMode`、`operate`、`removeVault`。 |
| 文件树、库选择、SMB 连接、大纲、设置与关于 | `panels.dart` 的 `LibraryPanel`、`FileTree`、`chooseLibrary`、`NasForm`、`OutlinePanel`。弹层和按钮复用 `mist.dart` 的 `sheet`、`actionSheet`、`choice`、`capsule`。 |
| 全局外观、阅读渲染 | `mist.dart` 的 `mistTheme` 和 `Mist`，以及 `dsh/` 的配色、字阶、玻璃材质、图标。阅读从 `reader.dart` 的 `Reader` 进入 `GptMarkdown`，表格、数学公式、渐隐和排版见 `dsh/`。 |
| 实时编辑、源码、输入法、撤销和表格 | `editor.dart` 的 `EditorState`、`_Block`、`_Grid`、`EditBar`，`live_text.dart` 的 `LiveText`。共享文本、光标、历史和结构索引见 `document.dart` 的 `DocumentBuffer`、`MarkdownIndex`、`PipeTable`。 |
| 库、目录缓存、文档写回、草稿 | `storage.dart` 的 `DeviceState`、`Vault`、`DirectoryCache`、`Files`、`Note`。Dart 通过 `MethodChannel('mistnote/files')` 调用 Android。 |
| Android 本地目录与 SMB | [原生源码目录](app/android/app/src/main/kotlin/io/mistnote/mistnote/) 中的 `MainActivity.kt` 负责通道分发、`StorageWorkers` 和本地 SAF。`NasStore.kt` 负责 SMBJ 会话、共享枚举与远端文件操作。改通道时同步检查 Dart、Kotlin 和测试替身。 |

## 已修过的交互，避免回退

- 正文右滑打开左侧文件管理，左滑打开右侧「大纲」，宽度各为屏幕的 75%。表格与代码块优先响应自身横滑。文件名作为正文前的独立标题，隐藏扩展名，不写进 Markdown 或大纲。
- 阅读上滑隐藏顶部按钮和状态栏，下滑恢复，正文位置保持稳定。无常驻底栏。顶栏小按钮保持 `blur: false`，避免 Android 背景采样横纹。「···」用原位淡入的 `actionSheet`，避免键盘收起时菜单跳动。侧栏打开时保留 `ExcludeFocus`，关闭弹层不能唤起被遮挡的编辑器键盘。
- 三种模式为 `read / live / source`。铅笔进入实时编辑，书本回到阅读。「···」常规项仅重命名、移动、删除。编辑时额外显示可勾选的「源码模式」。工具栏仅在编辑且软键盘展开时显示。设置只有主题模式和关于。
- 实时编辑只露出光标所在语法的标记，中文组词期间保持输入偏移。表格始终按单元格编辑，只有整篇源码模式显示管道符。两种编辑模式共用 `DocumentBuffer`，切换不改原文、不重置撤销链。大纲按源码偏移定位，排除围栏代码，支持重复标题。
- **手动切库停在文件树**。只有冷启动且 `resumeDocument` 为真、有历史文件时才自动打开。切库后尚未点文件就重启，仍显示文件树。不要用 `Vault.last` 单独判断是否恢复。
- 每库单独缓存目录快照，仅存内存。进入文件管理、回前台或展开时静默更新。树可见时每 20 秒检查根目录与已展开分支，保留已有列表，超时可重试。只有主动下拉显示一个深色刷新圈。切库丢弃旧请求的迟到结果，保持本地和 SMB 两条独立串行队列。这里的刷新只更新列表，不做整库镜像。

## 文件与数据约束

1. 库内路径用相对路径，根为 `''`。本地使用 Android SAF 的持久化目录 URI。SMB 默认只填主机、访客访问，单共享直入，多共享点选，也支持 `smb://主机/共享名/子目录`。密码由 `flutter_secure_storage` 保管，不写入 `library.json`、日志或测试截图。
2. `DeviceState` 在应用支持目录保存 `library.json`，其中有库、展开状态、位置、主题和恢复标志。草稿按库 ID 与路径摘要定位。改 `Vault.id` 或配置格式前考虑旧库、凭据及草稿迁移。重命名和移动需维护 `Vault.remap`、`Note.relocate`、展开状态和缓存，避免旧路径被延迟保存重新创建。
3. 修改沿 `DocumentBuffer.replace → Note.edit → 本机草稿 → 约 2 秒后 flush → Files.save` 写回。切文件、切库或移除当前库前先确认修改已写回。保留单文档串行写入和代次检查，旧请求完成时不能清除新草稿。失败或冲突保留草稿，允许重试或另存副本，禁止静默覆盖。
4. 完整读取 UTF-8，保留 BOM 和 CRLF，当前单文件读取上限 32 MiB。文件写回、移动、删除均校验原始字节的 SHA-256。SMB 先写同目录临时文件、回读验证、核对原件后替换。本地 SAF 写后回读，失败尝试还原。跨设备校验与替换仍有竞争窗口。
5. **删除库只解除关联**。长按库列表项或底部库名，确认后走 `DeviceState.forget`，释放对应授权或清理凭据、断开连接。不得调用文件删除接口。长按文件或文件夹的删除会操作原件，必须保留确认及库根目录保护。测试新增、写入、移动和删除使用临时数据，勿在用户真实 NAS 上做破坏性测试。

## 工作站与验证

通常在 Mac 的 `~/Documents/ChatGPT/DSH_Markdown` 编辑，使用 `ssh lift` 在 `~/projects/dsh_markdown` 编译。两端各有一份目录，修改前检查差异，确认没有覆盖另一端的独立改动。工作站的 `~/projects/dshgo` 是上游参考，保持原样。

在 Mac 根目录执行。第二条为按相对路径同步的示例，替换为本次实际改动的文件。不要对整个项目做带删除的镜像同步。

```sh
rsync -rnic app/ lift:projects/dsh_markdown/app/
rsync -rtcR app/lib/panels.dart app/test/workspace_test.dart lift:projects/dsh_markdown/
```

以下命令在 **lift** 执行。每个新的 SSH shell 都要从项目根目录加载环境，保留工作站现有 SDK、JDK 17 和 Gradle 缓存。依赖缓存不足时去掉 `--offline`。Dart 格式化沿用 `dart format -l 110`，只处理改动文件。若在工作站修改源码，记得核对并取回本地。

```sh
cd ~/projects/dsh_markdown
. ./env/lift.sh
cd app
flutter --no-version-check pub get --offline
flutter --no-version-check analyze --no-pub
flutter --no-version-check test --no-pub -r expanded
```

- 文档解析、保存、缓存和冲突测试放在 [document_test.dart](app/test/document_test.dart)。界面、手势、键盘和库切换测试放在 [workspace_test.dart](app/test/workspace_test.dart)。修复缺陷时优先补能复现原问题的测试。
- 需要比对界面时，在上述 `app/` 下执行 `mkdir -p ../checks` 和 `flutter test --no-pub --dart-define=CAPTURE=true test/workspace_test.dart`。检查 `../checks/*.png`，按需更新 `docs/preview/`。这是组件截图。实机验证另查 `adb devices`，重点看中文输入法、SAF 授权与具体 NAS 行为。
- 需要 APK 时在同一环境执行下列命令。涉及 SMB 或原生文件操作时，在 release 编译后运行最后一行，使用回环地址上的临时 Samba 容器。脚本依赖 Docker、已缓存的镜像和 JVM 依赖，更新原生依赖时核对 [脚本类路径](app/tool/smb-smoke.sh)。

```sh
flutter --no-version-check build apk --release --target-platform android-arm64 --split-per-abi --no-pub
apk=build/app/outputs/flutter-apk/app-arm64-v8a-release.apk
"$ANDROID_HOME/build-tools/36.0.0/apksigner" verify --verbose --print-certs "$apk"
"$ANDROID_HOME/build-tools/36.0.0/aapt" dump badging "$apk" | grep -E '^(package|sdkVersion|targetSdkVersion|native-code):'
sha256sum "$apk"
bash tool/smb-smoke.sh
```

## 交付新版本时

- 同步检查 `app/pubspec.yaml` 的版本与构建号、`panels.dart` 的关于页和许可页、`workspace_test.dart` 的版本断言、`README.md` 和 `docs/ANDROID_BUILD.md`。个人预览版的 release 构建沿用 lift 调试签名。覆盖安装前比对上版证书摘要和版本号，密钥留在工作站。
- 安装包、对应源码和校验清单分别放在 `artifacts/Mistnote-<版本>-arm64.apk`、`artifacts/Mistnote-<版本>-source.zip`、`artifacts/SHA256SUMS`。核对两端摘要，保留旧版。此目录被 Git 忽略。源码包保留 Gradle Wrapper 与执行权限、锁文件、资源、测试、构建说明和本文件，排除生成缓存、签名密钥和机器私有配置。
- 复用来源、修改和授权见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)、[LICENSE](LICENSE) 和 [应用内声明](app/assets/NOTICES)。发布时保留上游声明并提供对应源码。若改变架构、工作流或用户约定，同时更新本交接文件，避免新会话沿用过期结论。
