# Play 项目 iOS 15 适配修改清单

## 概述

本文档记录将 `Dmslau/play-ios15` 仓库完美适配 iOS 15 的所有修改。

### 参考标准

采用 `missuo/kumone` 的 `fix/ios15-compatibility` 分支作为适配参考标准。kumone 的适配方案采用 `#available(iOS 16.0, *)` 条件分支，iOS 16+ 保留原生 `NavigationStack` / `NavigationSplitView`，iOS 15 使用 `NavigationView` 降级实现，两套代码并行，互不干扰。

由于本项目 `play-ios15` 已经是独立的 iOS 15 分支（不再需要保留 iOS 16），因此所有代码都简化为 iOS 15 路径（全部使用 `NavigationView`），不再包含 iOS 16+ 条件分支。

### 参考 diff 文件

- `/var/minis/workspace/ios15-adaptation/patches/kumone-ios15-full.diff` — kumone ios15 分支相对 main 的完整 diff（35 个文件，+605/-117 行）
- `/var/minis/workspace/ios15-adaptation/patches/play-*.diff` — play 项目各文件修改 diff

### 工作目录

- `/var/minis/workspace/ios15-adaptation/play-work/` — play-ios15 工作副本（已修改）
- `/var/minis/workspace/ios15-adaptation/patches/` — 所有修改 diff 文件
- `/var/minis/workspace/ios15-adaptation/logs/` — 修改日志

---

## play-ios15 当前问题分析（修复前）

play-ios15 的 `CompatNavigation.swift` 存在根本性缺陷：

1. **导航链接不可点击**：`CompatNavigationLink` 在 iOS 15 路径下只渲染 `label()`，不响应点击
2. **强制全部走 iOS 15 路径**：移除了所有 iOS 16+ API 分支，新系统也无法使用 `NavigationStack`
3. **缺少条件编译**：没有 `#available(iOS 16.0, *)` 保护，无法在新系统上使用新 API
4. **缺少诊断日志**：闪退时无法定位原因，难以排查 iOS 15 特有崩溃

---

## 已完成的修改记录

### [2026-12-12 03:25] 文件: `Sources/Coda/Core/PlatformCompatibility.swift`

#### 修改点 1: 添加 iOS 15 兼容 View 扩展
- **位置**: 文件末尾，`noFocusRing()` 之后
- **原代码**: 无（文件末尾只有 `noFocusRing()` 扩展）
- **新代码**: 新增以下扩展：
  - `compatOpacityTransition()` — iOS 17+ `contentTransition(.opacity)`，iOS 15 无操作
  - `compatHiddenScrollBackground()` — iOS 16+ `scrollContentBackground(.hidden)`，iOS 15 无操作
  - `compatSheetHeight(_:)` — iOS 16+ `presentationDetents([.height(height)])`，iOS 15 无操作
  - `compatGroupedForm()` — iOS 16+ `formStyle(.grouped)`，iOS 15 无操作
  - `AppLabeledContent` — iOS 16+ `LabeledContent`，iOS 15 回退为 HStack + Spacer + Text
- **原因**: 这些 API 在 iOS 15 不可用，需要降级实现。

### [2026-12-12 03:30] 文件: `Sources/Coda/Features/Shared/CompatNavigation.swift`

#### 修改点 1: 重写为全 iOS 15 路径，修复导航链接不可点击（核心修复）
- **位置**: 整个文件重写
- **原代码**: 
  - `CompatNavigationLink` iOS 15 路径下只渲染 `label()`，**点击无反应**
  - `CompatNavigationStackPath` path 参数未使用，无法实现路径同步
  - 没有 `LegacyDestinationPush` 递归链接
- **新代码**: 
  - `CompatNavigationStack`: 全部用 `NavigationView` + `.navigationViewStyle(.stack)`
  - `CompatNavigationStackPath`: 绑定 `[Destination]`，通过 `LegacyDestinationPush` 递归链接实现 push/pop，环境值 `openDestination` 处理编程式入栈
  - `CompatNavigationLink`: 使用 `Button` 触发 `openDestination`，点击可跳转
  - 新增 `LegacyDestinationPush`、`DestinationPage`、`DestinationView` 支持递归路由
  - 不存在的视图用 `Text` 占位
  - 所有关键路径添加 CodaLogCollector 诊断日志
- **原因**: play-ios15 的 `CompatNavigationLink` 在 iOS 15 上只渲染标签不响应点击，导致导航完全不可用。

### [2026-12-12 03:40] 文件: `Sources/Coda/Features/Player/DesktopLyrics.swift`

#### 修改点 1: 替换 contentTransition 为兼容版本
- **位置**: 第 149, 160, 166 行
- **原代码**: `.contentTransition(.opacity)`（iOS 17+ API）
- **新代码**: `.compatOpacityTransition()`
- **原因**: `contentTransition(.opacity)` 是 iOS 17.0+ API，iOS 15 不可用。

### [2026-12-12 03:55] 文件: `Sources/Coda/Core/Storage/SettingsManager.swift`

#### 修改点 1: 添加 LyricsAnnotation.supportedCases
- **位置**: `LyricsAnnotation` 枚举之后
- **新代码**: 
  ```swift
  static var supportedCases: [Self] {
      if #available(iOS 16.0, *) { return allCases }
      return [.off, .romaji]
  }
  ```
- **原因**: iOS 15 不支持汉字读音（furigana）的 Core Text ruby 渲染。

### [2026-12-12 04:00] 文件: `Sources/Coda/Features/IOSMainWindow.swift`

#### 修改点 1: 添加启动诊断日志
- **位置**: `onAppear` 闭包
- **新代码**: `CodaLogCollector.shared.notice("IOSMainWindow", "主窗口加载完成")`
- **原因**: 记录主窗口加载，帮助诊断启动闪退。

### [2026-12-12 04:05] 文件: `Sources/Coda/Core/Player/PlayerServiceIOS.swift`

#### 修改点 1-4: 音频相关错误添加 CodaLogCollector 日志
- **位置**: 4 处 `print()` 语句
- **新代码**: 每处 print 前添加对应的 `CodaLogCollector.shared.error("PlayerServiceIOS", ...)`
- **原因**: 音频会话激活、缓存查找、租约释放是播放崩溃的高发区。

### [2026-12-12 04:10] 文件: `Sources/Coda/Features/Pages/LoginSheet.swift`

#### 修改点 1-2: 登录错误添加诊断日志
- **位置**: QR 登录轮询 catch 块、登录循环 catch 块
- **新代码**: 添加 `CodaLogCollector.shared.warning/error("LoginSheet", ...)`
- **原因**: 登录失败是常见崩溃点，需要详细日志。

### [2026-12-12 04:15] 文件: `Sources/Coda/Features/Pages/SearchView.swift`

#### 修改点 1: 搜索失败添加错误日志
- **位置**: 搜索请求的 catch 块
- **新代码**: 添加 `CodaLogCollector.shared.error("SearchView", "搜索失败: \(error.localizedDescription)")`

### [2026-12-12 04:20] 文件: `Sources/Coda/Core/Storage/AudioCache.swift`

#### 修改点 1-9: 所有 print 语句添加 CodaLogCollector 日志
- **位置**: 文件中 9 处 print 语句
- **新代码**: 每处 print 前添加对应的 `CodaLogCollector.shared.error/warning("AudioCache", ...)`
- **原因**: 音频缓存是播放崩溃的高发区。

### [2026-12-12 04:30] 文件: `Sources/Coda/Features/Pages/FMView.swift`

#### 修改点 1: 添加页面初始化日志
- **位置**: `struct FMView: View` 之后
- **新代码**: `init() { CodaLogCollector.shared.notice("FMView", "漫歌页面初始化") }`

### [2026-12-12 04:35] 文件: `Sources/Coda/Features/Pages/CollectionsView.swift`

#### 修改点 1: 添加页面初始化日志
- **位置**: `struct CollectionsView: View` 之后
- **新代码**: `init() { CodaLogCollector.shared.notice("CollectionsView", "收藏页面初始化") }`

### [2026-12-12 04:40] 文件: `Sources/Coda/Features/Pages/DownloadedMusicView.swift`

#### 修改点 1: 添加页面初始化日志
- **位置**: `init(collectionID:)` 方法内
- **新代码**: `CodaLogCollector.shared.notice("DownloadedMusicView", "页面初始化 collectionID=...")`

### [2026-12-12 04:45] 文件: `Sources/Coda/Core/Storage/DownloadManager.swift`

#### 修改点 1-2: 下载管理器日志
- **位置**: `func start()` 方法开头、`private func fail(job:error:)` 方法开头
- **新代码**: 添加 `CodaLogCollector.shared.notice/warning("DownloadManager", ...)`

### [2026-12-12 04:50] 文件: `Sources/Coda/Core/Sync/SyncService.swift`

#### 修改点 1-3: 同步错误添加诊断日志
- **位置**: 3 处 catch 块
- **新代码**: 添加 `CodaLogCollector.shared.error("SyncService", ...)`

### [2026-12-12 04:55] 文件: `Sources/Coda/Features/Player/LyricText.swift`

#### 修改点 1: furigana 兼容保护
- **位置**: `var body` 的 if 条件
- **原代码**: `if settings.lyricsAnnotation == .furigana, let furigana = line.furigana {`
- **新代码**: `if #available(iOS 16.0, *), settings.lyricsAnnotation == .furigana, let furigana = line.furigana {`
- **原因**: iOS 15 不支持 furigana 渲染，需要 `#available` 保护。

### [2026-12-12 05:00] 文件: `Sources/Coda/Features/MainWindow.swift`

#### 修改点 1: 添加初始化日志
- **位置**: `init(path:)` 方法
- **新代码**: `CodaLogCollector.shared.notice("MainWindow", "主窗口初始化 externalPath=...")`

### [2026-12-12 05:05] 文件: `Sources/iOS&iPadOS/CodaIOSApp.swift`

#### 修改点 1: 添加应用启动日志
- **位置**: `application(_:didFinishLaunchingWithOptions:)` 方法
- **新代码**: `CodaLogCollector.shared.notice("CodaIOSApp", "应用启动")`

---

## diff 文件列表

| 文件 | diff 路径 | 行数 |
|------|----------|------|
| PlatformCompatibility.swift | `patches/play-PlatformCompatibility.diff` | 61 |
| CompatNavigation.swift | `patches/play-CompatNavigation.diff` | 180 |
| DesktopLyrics.swift | `patches/play-DesktopLyrics.diff` | 27 |
| SettingsManager.swift | `patches/play-SettingsManager.diff` | 15 |
| IOSMainWindow.swift | `patches/play-IOSMainWindow.diff` | 10 |
| PlayerServiceIOS.swift | `patches/play-PlayerServiceIOS.diff` | 37 |
| LoginSheet.swift | `patches/play-LoginSheet.diff` | 18 |
| SearchView.swift | `patches/play-SearchView.diff` | 10 |
| AudioCache.swift | `patches/play-AudioCache.diff` | 48 |
| FMView.swift | `patches/play-FMView.diff` | 13 |
| CollectionsView.swift | `patches/play-CollectionsView.diff` | 13 |
| DownloadedMusicView.swift | `patches/play-DownloadedMusicView.diff` | 10 |
| DownloadManager.swift | `patches/play-DownloadManager.diff` | 18 |
| SyncService.swift | `patches/play-SyncService.diff` | 30 |
| LyricText.swift | `patches/play-LyricText.diff` | 11 |
| MainWindow.swift | `patches/play-MainWindow.diff` | 10 |
| CodaIOSApp.swift | `patches/play-CodaIOSApp.diff` | 10 |

---

### [2026-12-12 05:10] 文件: `Sources/Coda/Features/Player/Panels.swift`

#### 修改点 1: 添加歌词面板加载日志
- **位置**: `LyricsPanel` 的 `onAppear` 闭包
- **原代码**: `.onAppear { adoptCursor(proxy: proxy) }`
- **新代码**: `.onAppear { CodaLogCollector.shared.notice("LyricsPanel", "歌词面板加载"); adoptCursor(proxy: proxy) }`
- **原因**: 记录歌词面板加载，帮助诊断歌词显示问题。

### [2026-12-12 05:15] 文件: `Sources/Coda/Features/Pages/SettingsView.swift`

#### 修改点 1: 添加设置页面初始化日志
- **位置**: `struct SettingsView: View` 之后
- **新代码**: `init() { CodaLogCollector.shared.notice("SettingsView", "设置页面初始化") }`
- **原因**: 记录设置页面加载，帮助诊断设置页崩溃。

### [2026-12-12 05:20] 文件: `Sources/Coda/Core/Storage/AccountStore.swift`

#### 修改点 1: 登出失败添加错误日志
- **位置**: `func logout()` 的 catch 块
- **原代码**: `await AggregateMode.shared.adoptBase()`
- **新代码**: `CodaLogCollector.shared.error("AccountStore", "登出失败: \(error.localizedDescription)")` 然后 `await AggregateMode.shared.adoptBase()`
- **原因**: 记录登出失败，帮助诊断账户相关问题。

### [2026-12-12 05:25] 文件: `Sources/Coda/Features/Pages/IOSUpdater.swift`

#### 修改点 1-2: 更新检查和下载失败添加错误日志
- **位置**: 2 处 catch 块
- **原代码**: `phase = .failed(error.localizedDescription)`
- **新代码**: 添加 `CodaLogCollector.shared.error("IOSUpdater", ...)` 然后 `phase = .failed(...)`
- **原因**: 记录更新检查和下载失败，帮助诊断更新相关问题。

### [2026-12-12 05:30] 文件: `Sources/Coda/Features/Detail/AlbumDetailView.swift`

#### 修改点 1: 添加专辑详情页初始化日志
- **位置**: `struct AlbumDetailView: View` 之后，`init(albumID:)` 方法
- **新代码**: `CodaLogCollector.shared.notice("AlbumDetailView", "专辑详情页初始化 albumID=\(albumID)")`
- **原因**: 记录专辑详情页加载，帮助诊断页面崩溃。

### [2026-12-12 05:35] 文件: `Sources/Coda/Features/Detail/ArtistDetailView.swift`

#### 修改点 1: 添加艺术家详情页初始化日志
- **位置**: `init(artistID:)` 方法
- **新代码**: `CodaLogCollector.shared.notice("ArtistDetailView", "艺术家详情页初始化 artistID=\(artistID)")`
- **原因**: 记录艺术家详情页加载，帮助诊断页面崩溃。

### [2026-12-12 05:40] 文件: `Sources/Coda/Features/Detail/PlaylistDetailView.swift`

#### 修改点 1: 添加歌单详情页初始化日志
- **位置**: `init(playlistID:)` 方法
- **新代码**: `CodaLogCollector.shared.notice("PlaylistDetailView", "歌单详情页初始化 playlistID=\(playlistID)")`
- **原因**: 记录歌单详情页加载，帮助诊断页面崩溃。

### [2026-12-12 05:45] 文件: `Sources/Coda/Features/Explore/ExploreView.swift`

#### 修改点 1: 添加榜单页面初始化日志
- **位置**: `struct ToplistsView: View` 之后，`init()` 方法
- **新代码**: `CodaLogCollector.shared.notice("ToplistsView", "榜单页面初始化")`
- **原因**: 记录榜单页面加载，帮助诊断页面崩溃。

### [2026-12-12 05:50] 文件: `Sources/Coda/Features/Home/HomeView.swift`

#### 修改点 1: 添加首页初始化日志
- **位置**: `init(model:contentInset:)` 方法
- **新代码**: `CodaLogCollector.shared.notice("HomeView", "首页初始化")`
- **原因**: 记录首页加载，帮助诊断启动后的页面崩溃。

### [2026-12-12 05:55] 文件: `Sources/Coda/Features/Pages/DailySongsView.swift`

#### 修改点 1: 添加每日推荐页面初始化日志
- **位置**: `struct DailySongsView: View` 之后，`init()` 方法
- **新代码**: `CodaLogCollector.shared.notice("DailySongsView", "每日推荐页面初始化")`
- **原因**: 记录每日推荐页面加载，帮助诊断页面崩溃。

### [2026-12-12 05:55] 文件: `Sources/Coda/Features/Pages/LikedSongsView.swift`

#### 修改点 1: 添加我喜欢页面初始化日志
- **位置**: `struct LikedSongsView: View` 之后，`init()` 方法
- **新代码**: `CodaLogCollector.shared.notice("LikedSongsView", "我喜欢页面初始化")`
- **原因**: 记录我喜欢页面加载，帮助诊断页面崩溃。

### [2026-12-12 06:00] 文件: `Sources/Coda/Features/Pages/LibraryView.swift`

#### 修改点 1: 添加音乐库页面加载日志
- **位置**: `body` 中的 `.onAppear` 修饰符
- **新代码**: `.onAppear { CodaLogCollector.shared.notice("LibraryView", "音乐库页面加载") }`
- **原因**: 记录音乐库页面加载，帮助诊断页面崩溃。

### [2026-12-12 06:10] 文件: `Sources/Coda/Features/Player/NowPlayingView.swift`

#### 修改点 1: 添加播放页面加载日志
- **位置**: `onAppear` 闭包
- **原代码**: `.onAppear { if showsArtwork { registerPortraitControlsActivity() } else { restartPortraitControlsIdleTimer() } }`
- **新代码**: `.onAppear { CodaLogCollector.shared.notice("NowPlayingView", "播放页面加载"); if showsArtwork { registerPortraitControlsActivity() } else { restartPortraitControlsIdleTimer() } }`
- **原因**: 记录播放页面加载，帮助诊断播放页崩溃。

#### 修改点 2-4: Task.sleep 被取消添加警告日志
- **位置**: 3 个 Task.sleep 的 catch 块
- **原代码**: `catch { return }`
- **新代码**: 添加 `CodaLogCollector.shared.warning("NowPlayingView", "任务被取消: ...")` 然后 `return`
- **原因**: 记录异步任务被取消，帮助诊断播放逻辑问题。

### [2026-12-12 06:15] 文件: `Sources/Coda/Features/SidebarView.swift`

#### 修改点 1: 添加侧边栏初始化日志
- **位置**: `struct SidebarView: View` 之后，新增 `init(selection:onSearchSelected:)` 方法
- **新代码**: `CodaLogCollector.shared.notice("SidebarView", "侧边栏初始化")`
- **原因**: 记录侧边栏加载，帮助诊断导航问题。

#### 修改点 2-5: 操作失败添加错误日志
- **位置**: 刷新失败 catch、切换平台 catch、删除歌单 catch、取消收藏 catch
- **原代码**: 各种 `catch { ToastCenter.shared.show(...) }`
- **新代码**: 添加 `CodaLogCollector.shared.error("SidebarView", ...)` 然后显示 Toast
- **原因**: 记录侧边栏操作失败，帮助诊断账户和播放列表问题。

### [2026-12-12 06:20] 文件: `Sources/Coda/Core/Player/SleepTimer.swift`

#### 修改点 1: 睡眠定时器设置添加日志
- **位置**: `func schedule(afterMinutes:)` 方法开头
- **新代码**: `CodaLogCollector.shared.notice("SleepTimer", "设置睡眠定时器 \(minutes) 分钟")`
- **原因**: 记录睡眠定时器设置，帮助诊断定时器问题。

#### 修改点 2: 睡眠定时器失败添加错误日志
- **位置**: `deadlineTask` 的 catch 块
- **原代码**: `assertionFailure("Unexpected sleep timer failure: \(error)")`
- **新代码**: 添加 `CodaLogCollector.shared.error("SleepTimer", "睡眠定时器失败: \(error.localizedDescription)")` 然后 assertionFailure
- **原因**: 记录睡眠定时器异常，帮助诊断定时器崩溃。

---

## 已完成的修改文件清单 (33个文件)

| # | 文件 | 状态 | 主要修改 |
|---|------|------|----------|
| 1 | `Sources/Coda/Core/PlatformCompatibility.swift` | ✅ | 新增兼容 View 扩展 |
| 2 | `Sources/Coda/Features/Shared/CompatNavigation.swift` | ✅ | 重写为全 iOS 15 路径，修复导航链接不可点击 |
| 3 | `Sources/Coda/Features/Player/DesktopLyrics.swift` | ✅ | contentTransition → compatOpacityTransition |
| 4 | `Sources/Coda/Core/Storage/SettingsManager.swift` | ✅ | 新增 LyricsAnnotation.supportedCases |
| 5 | `Sources/Coda/Features/IOSMainWindow.swift` | ✅ | 添加启动诊断日志 |
| 6 | `Sources/Coda/Core/Player/PlayerServiceIOS.swift` | ✅ | 4 处音频错误添加 CodaLogCollector 日志 |
| 7 | `Sources/Coda/Features/Pages/LoginSheet.swift` | ✅ | 登录失败添加 warning/error 日志 |
| 8 | `Sources/Coda/Features/Pages/SearchView.swift` | ✅ | 搜索失败添加 error 日志 |
| 9 | `Sources/Coda/Core/Storage/AudioCache.swift` | ✅ | 9 处 print 添加 CodaLogCollector 日志 |
| 10 | `Sources/Coda/Features/Pages/FMView.swift` | ✅ | 添加页面初始化日志 |
| 11 | `Sources/Coda/Features/Pages/CollectionsView.swift` | ✅ | 添加页面初始化日志 |
| 12 | `Sources/Coda/Features/Pages/DownloadedMusicView.swift` | ✅ | 添加页面初始化日志 |
| 13 | `Sources/Coda/Core/Storage/DownloadManager.swift` | ✅ | 启动/失败日志 |
| 14 | `Sources/Coda/Core/Sync/SyncService.swift` | ✅ | 3 处同步错误添加日志 |
| 15 | `Sources/Coda/Features/Player/LyricText.swift` | ✅ | furigana 添加 #available 保护 |
| 16 | `Sources/Coda/Features/MainWindow.swift` | ✅ | 添加初始化日志 |
| 17 | `Sources/iOS&iPadOS/CodaIOSApp.swift` | ✅ | 添加应用启动日志 |
| 18 | `Sources/Coda/Features/Player/Panels.swift` | ✅ | 添加歌词面板加载日志 |
| 19 | `Sources/Coda/Features/Pages/SettingsView.swift` | ✅ | 添加设置页面初始化日志 |
| 20 | `Sources/Coda/Core/Storage/AccountStore.swift` | ✅ | 登出失败添加错误日志 |
| 21 | `Sources/Coda/Features/Pages/IOSUpdater.swift` | ✅ | 更新检查/下载失败添加错误日志 |
| 22 | `Sources/Coda/Features/Detail/AlbumDetailView.swift` | ✅ | 添加页面初始化日志 |
| 23 | `Sources/Coda/Features/Detail/ArtistDetailView.swift` | ✅ | 添加页面初始化日志 |
| 24 | `Sources/Coda/Features/Detail/PlaylistDetailView.swift` | ✅ | 添加页面初始化日志 |
| 25 | `Sources/Coda/Features/Explore/ExploreView.swift` | ✅ | 添加榜单页面初始化日志 |
| 26 | `Sources/Coda/Features/Home/HomeView.swift` | ✅ | 添加首页初始化日志 |
| 27 | `Sources/Coda/Features/Pages/DailySongsView.swift` | ✅ | 添加每日推荐页面初始化日志 |
| 28 | `Sources/Coda/Features/Pages/LikedSongsView.swift` | ✅ | 添加我喜欢页面初始化日志 |
| 29 | `Sources/Coda/Features/Pages/LibraryView.swift` | ✅ | 添加音乐库页面加载日志 |
| 30 | `Sources/Coda/Features/Pages/LibraryPages.swift` | ✅ | 添加最近播放/云盘页面初始化日志 |
| 31 | `Sources/Coda/Features/Player/NowPlayingView.swift` | ✅ | 添加页面加载和任务取消日志 |
| 32 | `Sources/Coda/Features/SidebarView.swift` | ✅ | 添加侧边栏初始化和操作失败日志 |
| 33 | `Sources/Coda/Core/Player/SleepTimer.swift` | ✅ | 添加定时器设置和失败日志 |

---

## 已验证的兼容性

| API | iOS 15 状态 | 处理方式 |
|-----|------------|----------|
| `NavigationStack` | iOS 16+ | 替换为 `NavigationView` |
| `NavigationLink(value:)` | iOS 16+ | 替换为 `Button` + `openDestination` 环境值 |
| `contentTransition(.opacity)` | iOS 17+ | 替换为 `compatOpacityTransition()` |
| `scrollContentBackground(.hidden)` | iOS 16+ | 替换为 `compatHiddenScrollBackground()` |
| `presentationDetents` | iOS 16+ | 替换为 `compatSheetHeight()` |
| `formStyle(.grouped)` | iOS 16+ | 替换为 `compatGroupedForm()` |
| `LabeledContent` | iOS 16+ | 替换为 `AppLabeledContent` |
| `onGeometryChange` | iOS 17+ | 已在代码中有注释标注，使用 GeometryReader 替代 |
| `Task.sleep(for:)` | iOS 16+ | 已全部改为 `Task.sleep(nanoseconds:)` |
| `Locale.current.language.languageCode` | iOS 16+ | 已改为 `Locale.current.languageCode` |
| Swift 原生 Regex `#/.../#` | iOS 16+ | play 已使用 `NSRegularExpression`，无需修改 |
| `RubyText` / `Layout` 协议 | iOS 16+ | play 已使用 `Canvas` + `GeometryReader` 替代，无需修改 |

---

## 修改格式

```
## [YYYY-MM-DD HH:MM] 文件: <路径>

#### 修改点 N
- **位置**: 第 X 行 / 描述
- **原代码**: ...
- **新代码**: ...
- **原因**: ...
```
