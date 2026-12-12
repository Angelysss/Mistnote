# 雾笺 · Android 构建与验收

2026-12-12 · [使用说明和首版交互](../README.md) · [第三方来源](../THIRD_PARTY_NOTICES.md)

本次构建在 `lift` 完成，项目目录为 `~/projects/dsh_markdown`。工作站原有的 `~/projects/dshgo` 用作组件参考，保持原样。

## 构建

应用目录为 `app/`。工作站的 Android 工具链已通过 Flutter Doctor 检查。会话配置使用已有的 SDK 和 JDK，Gradle 使用 `$HOME/.gradle`，先前测试的工具链专用 Gradle 缓存出现过 Kotlin DSL 解析失败。环境变量只对当前 shell 生效。新环境需先安装 Flutter 及 Android SDK。

```sh
ssh lift
cd ~/projects/dsh_markdown
. ./env/lift.sh
cd app
flutter --no-version-check pub get --offline
flutter analyze --no-pub
flutter test --no-pub -r expanded
flutter --no-version-check build apk --release --target-platform android-arm64 --split-per-abi --no-pub
```

Pub 依赖已缓存。首次在空缓存环境构建时移除 `--offline`。工作站配置采用 Flutter 国内镜像和阿里云 Maven 镜像，默认可通过 `MIST_MIRRORS=0` 关闭附加 Maven 镜像。Gradle Wrapper 使用已固定校验值的腾讯云镜像。

输出为 `app/build/app/outputs/flutter-apk/app-arm64-v8a-release.apk`。本地交付副本为 `artifacts/Mistnote-0.1.3-arm64.apk`。当前预览版使用工作站调试密钥签署 release 构建，未使用原项目的签名。正式分发前应改用独立发布密钥。密钥未包含在源码中。

| 核验项 | 结果 |
| --- | --- |
| 应用 | 雾笺 0.1.3，包名 `io.mistnote.mistnote`，版本号 2004 |
| 平台 | 最低 API 26，目标 API 36，仅 arm64-v8a |
| 签名 | apksigner 验证通过，APK Signature Scheme v2，证书与 0.1.2 相同 |
| SHA-256 | `4e766763d1088be3b6abc2ed4f65c16c55230e30fdaaf21ebbb04d5b12bb188b` |
| 静态检查 | flutter analyze 未发现问题 |
| 自动化 | 12 项文档与存储测试、27 项 Flutter 组件测试通过 |
| SMB | 使用 APK 同一份 Kotlin 文件操作类在 JVM 上连接本机临时 Samba 共享，成功创建中文目录、创建文件、读取、校验写回、拒绝过期写入、重命名、列目录、删除 |

## 0.1.3 回归结果

- 在旧版组件测试中复现本地文件夹短暂出现加载圈，以及切库后自动读取历史文档。新版检查切库后保持文件树、主动点选才读取文档、重启恢复库浏览状态。
- 模拟 SMB 列表迟迟不返回，切回本地时先显示本库的目录快照。确认原 SMB 请求完成后不能影响当前目录。用 Kotlin 实际任务队列阻塞网络线程，验证本地任务独立完成，远端任务依序执行。
- 检查下拉刷新时只显示一个深色刷新圈，保留旧列表。验证 20 秒静默刷新、进入后台暂停、回到前台更新、超时后重试、相同目录请求合并、重命名和删除目录的缓存更新。
- 检查长按其他库和当前库、取消、移除最后一个库、未保存时保留草稿及访问权限。组件测试核对移除库时只向平台发出断开连接或释放授权的请求，没有文件或文件夹删除调用。手机上的 Android 授权回收仍需实机验证。

## 0.1.2 回归结果

- 在 0.1.1 的组件测试中复现弹层下滑关闭后再次发出 `TextInput.show`。0.1.2 测试验证设置、两个新建按钮与切换库的弹层取消后均无多余请求。另测源码、表格编辑、嵌套的「关于」弹层，以及回到正文后主动点按可重新输入。
- 验证两个侧栏的宽度均等于视口宽度的 75%，并检查「大纲」标题。验证旧版库配置的读入、主题切换、主题持久化及跟随系统。
- 测试长按其他文件、当前文件及父目录后的重命名、二次确认和取消、路径更新及保存失败时保留草稿。临时 Samba 容器验证非空中文目录重命名、同名保护、嵌套和隐藏文件删除、阻止删除根目录、相邻目录内容不变。本版操作未在正式共享上执行。

## 0.1.1 回归结果

- 组件测试检查了顶栏两处按钮的形状和绘制层，确认均不使用背景采样。模拟输入法收起时从 310 到 0 的六个底部间距取值，逐帧检查「源码模式」的位置保持不变。
- 测试覆盖只填主机名、单共享自动进入、多共享点选、未公布列表时的地址直连、中文子目录、端口、路径校验及访客配置保存。
- 使用 release 编译的 Kotlin 客户端在工作站 JVM 上以访客身份访问本机 Samba，确认仅有一个可见文件共享 `share`，挂载并列出其根目录。不读取文件内容，不修改工作站共享。独立的临时服务器验证了多共享筛选、账号登录和文件写回。

## 复测

在 `app/` 下检查签名及架构。命令采用上述会话配置。

```sh
apk=build/app/outputs/flutter-apk/app-arm64-v8a-release.apk
"$ANDROID_HOME/build-tools/36.0.0/apksigner" verify --verbose "$apk"
"$ANDROID_HOME/build-tools/36.0.0/aapt" dump badging "$apk"
sha256sum "$apk"
```

使用 `bash tool/smb-smoke.sh` 复测 SMB。该脚本依赖工作站已有的 Docker、dperson/samba 镜像和 release 编译产物。临时容器仅绑定回环地址，在内存目录里测试，使用随机测试密码并在退出时停止容器。默认测试不接触个人 NAS。另在 `lift` 执行 `bash tool/smb-smoke.sh --guest-only share` 时，仅以访客身份验证回环地址 445 端口上的指定共享，不写入文件。

使用 `mkdir -p ../checks` 后执行 `flutter test --no-pub --dart-define=CAPTURE=true`，可在 `../checks/` 生成组件测试截图。截图使用工作站的 Noto Sans CJK 测试字体。

## 尚未实测

工作站未连接 Android 设备。本次未在手机或模拟器上安装 0.1.3，组件截图不代表真机截图。设备输入法与侧栏焦点仍需在原机复核。系统文档提供程序的重命名、目录删除、移动及重写支持，手势导航下的状态栏显隐、中文输入法与具体 NAS 的行为仍需设备验收。Markdown 文件的完整读写、版本冲突和断网草稿已经用测试替身验证。NAS 替换需要目录内创建、重命名和删除权限。跨设备版本检查与替换存在很短的竞争窗口。

## 已核验的工具

| 组件 | 工作站实测 | 依据 |
| --- | --- | --- |
| 系统 | Ubuntu 24.04.5 LTS，x86_64 | Flutter 环境诊断 |
| Flutter / Dart | 3.47.7 stable / 3.13.5 | 命令行版本，Flutter 修订 `abaf9c5237` |
| JDK | Temurin 17.0.21.1+2 | `java`、`javac` 和 Flutter 诊断均使用工具链内的 JDK |
| SDK 平台 | Android API 34、35、36 | `sdkmanager --list_installed` |
| Build Tools | 36.0.0 | AAPT2、D8、apksigner 版本命令可运行 |
| Platform Tools | 37.0.3 | `adb version` |
| Gradle | 9.3.1 | 已缓存的发行包可离线执行版本命令 |
| NDK / CMake | 28.2.13676358 / 3.22.1 | 直接检查 NDK 版本、Clang 和 CMake 可执行文件，SDK Manager 清单未列出这两项 |

