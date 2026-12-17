# Coda

面向 iPhone 与 iPad 的原生 SwiftUI 音乐客户端。

iOS / iPadOS 15+ · 开源免费

## 下载

前往 [Releases](https://github.com/Dmslau/play/releases) 获取最新未签名 IPA，通过 AltStore 或 SideStore 安装。

## iOS 15 移植进度

当前代码已能在 iOS 15（含小米 10 + hakios iOS 15.6.1 运行环境）构建、安装并启动，联网使用时的主要闪退点已定位并修复，正在继续处理播放与交互问题。

### 已完成

- **去除 CoreImage 依赖**：新增纯 Swift 实现的 `QRCodeGenerator` 与 `SoftwareImage`（CPU 光栅化/模糊），替换登录二维码、封面背景、播放背景中的 `CIContext`/`CIFilter`/`CIImage` 用法，修复登录相关闪退。
- **修复 iOS 15 弹窗输入框不显示**：新增 `compatTextPrompt` 兼容层，iOS 15 使用原生 `UIAlertController` 文本输入框，替换从链接导入音源、GitHub 仓库导入、重命名歌单、聚合库新建歌单、新建歌单等 5 处入口。
- **修复账号凭证保存失败**：Keychain 不可用时回退到沙盒 `Credentials/` 文件存储，解决“账号操作失败 / 账号凭证保存失败”。
- **修复 Swift 运行时崩溃**：`PlatformMusicAPI.persist` 中 `uptimeNanoseconds` 减法下溢导致 `SIGTRAP` 的问题。
- **修复 TLS 配置**：修正多处 `URLSessionConfiguration` 的 TLS 枚举与变量名错误，统一显式配置 TLS 1.2/1.3。
- **修复编译问题**：`AggregateExplore` 的 `Key` 字典索引写法等。
- **默认音源**：首次启动自动导入 `https://gh-proxy.org/raw.githubusercontent.com/pdone/lx-music-source/main/feichangdao/latest.js`，支持定时更新，下载使用独立 TLS 会话。
- **修复歌词重叠**：修复 `RubyText` 在 iOS 15 下高度测量塌缩的问题。
- **修复一直加载不播放**：音频引擎/音频会话不可用时自动回退到软件时钟推进播放状态、进度与歌词；为播放格式探测增加超时；`AVAudioSession` 激活失败不再阻断引擎启动；第三方音源全部失败时不再静默卡在加载态，改为保留各音源失败原因并提示/切歌。

### 当前问题

- **歌单无法点击**：还需继续排查 iOS 15 下的列表点击/导航交互。
- **播放尚未真机验证**：目前只在小米 10 + hakios 环境验证到“不再闪退”，实际播放链路（含音频输出）尚未在 iOS 15 真机上完整验证。

### 构建（iOS）

```bash
xcodebuild -workspace ios/CodaIOS.xcworkspace -scheme CodaIOS \
  -configuration Debug -destination 'generic/platform=iOS' \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO build
```

Coda 以 [AGPL-3.0-or-later](LICENSE) 发布。