# 来源与修改说明

雾笺（Mistnote）为独立的 Android 应用。2026-12-12 初版以上游 [ccch1mneyyy/dsh-go](https://github.com/ccch1mneyyy/dsh-go) 的工作站副本为参考，基线提交为 [b85a3ca](https://github.com/ccch1mneyyy/dsh-go/tree/b85a3ca4f0e604da6df1f09fffc0d3d27b5d2b16)，其中 Markdown 相关文件已有本地调整。未修改原工作区。应用按 [AGPL-3.0](LICENSE) 提供，保留各组件的独立声明。

## 复用范围

| 本项目 | 上游位置与变动 |
| --- | --- |
| `app/lib/dsh/markdown_style.dart` | 取自 `app/lib/ui/chat/render/markdown_body.dart` 的文档渲染样式和限制列宽逻辑。移除聊天、流式响应、主题包与会话状态依赖 |
| `app/lib/dsh/{math_syntax,table_syntax,edge_fade}.dart` | 取自上游 `ui/chat/render` 及 `ui/common`，处理数学语法、表头加粗和横向边缘渐隐 |
| `app/lib/dsh` 的主题文件 | 取自 `app/lib/ui/theme`。保留雾蓝配色、字阶、形状、图标、玻璃层级和阴影绘制，移除切换主题包、跟踪和聊天交互。`app/lib/mist.dart` 根据默认背景绘制逻辑适配两个角落的光晕 |
| `app/assets/fonts` | 采用上游生成的 Phosphor 子集与 JetBrains Mono Regular、Bold，保留原授权 |
| 应用图标和名称 | 本项目的独立名称与矢量图标。未采用上游品牌图形、启动图或吉祥物 |

上游部分代码源自 [CikeSeven/PiPilot](https://github.com/CikeSeven/pi_pilot)，保留文件头 MIT 声明。Phosphor Icons 2.1.1、PiPilot 的 MIT 文本见 [应用内声明](app/assets/NOTICES)，JetBrains Mono 的 SIL OFL 见 [OFL.txt](app/assets/fonts/OFL.txt)。

## 依赖

Flutter 与 Dart 依赖版本由 [pubspec.lock](app/pubspec.lock) 记录。原生 SMB 客户端使用 SMBJ 0.14.0、ASN One 0.6.0、MBassador 1.3.0、SLF4J API 2.0.9 和 Bouncy Castle 1.79。0.1.1 增加 [Rapid7 SMBJ-RPC](https://github.com/rapid7/smbj-rpc) 的 dcerpc 0.12.13、Guava Android 33.4.8、Commons IO 2.19.0 及 Commons Lang 3.18.0，用于列出服务器提供的共享。对应许可收录于 [应用内声明](app/assets/NOTICES)，可在「关于 → 开源许可」查看。

对外提供 APK 时，同时提供该版本对应的完整源码和构建说明，保留作者、上游、修改及许可声明。
