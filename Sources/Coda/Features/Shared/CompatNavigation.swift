#if os(iOS)
import SwiftUI

// MARK: - iOS 15 专用导航组件（全部走 NavigationView 降级路径）

/// iOS 15 专用导航栈：全部使用 `NavigationView`，不再区分 iOS 16+。
struct CompatNavigationStack<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        NavigationView { content() }
            .navigationViewStyle(.stack)
    }
}

/// iOS 15 专用带路径的导航栈：通过 `LegacyDestinationPush` 递归链接
/// 实现与 `Binding<[Destination]>` 的双向同步。系统返回/左滑会截断路径，
/// 标签重选和编程式路由保持同步。
struct CompatNavigationStackPath<Content: View>: View {
    @Binding var path: [Destination]
    let content: () -> Content

    init(path: Binding<[Destination]>, @ViewBuilder content: @escaping () -> Content) {
        self._path = path
        self.content = content
    }

    var body: some View {
        NavigationView {
            content()
                .background(LegacyDestinationPush(path: $path, depth: 0))
        }
        .navigationViewStyle(.stack)
        .environment(\.openDestination, { destination in
            CodaLogCollector.shared.notice("CompatNavigationStackPath", "入栈: \(destination)")
            path.appendIfNotCurrent(destination)
        })
    }
}

/// 每个可见页面拥有指向下一页的链接。系统返回/左滑会截断共享路径，
/// 因此标签重选和编程式路由保持同步。
private struct LegacyDestinationPush: View {
    @Binding var path: [Destination]
    let depth: Int

    private var isActive: Binding<Bool> {
        Binding(get: { path.count > depth }, set: { active in
            if !active, path.count > depth {
                let removed = Array(path[depth...])
                CodaLogCollector.shared.notice("LegacyDestinationPush", "返回/左滑截断路径，移除 \(removed.count) 个页面: \(removed)")
                path.removeSubrange(depth...)
            }
        })
    }

    var body: some View {
        NavigationLink(isActive: isActive) {
            if path.indices.contains(depth) {
                // 类型擦除限制递归 SwiftUI 泛型类型。
                AnyView(DestinationPage(destination: path[depth])
                    .background(LegacyDestinationPush(path: $path, depth: depth + 1)))
            }
        } label: {
            EmptyView()
        }
        .hidden()
        .accessibilityHidden(true)
    }
}

/// iOS 15 路径上为给定目的地渲染的页面。
private struct DestinationPage: View {
    let destination: Destination

    var body: some View {
        DestinationView(destination: destination)
    }
}

/// iOS 15 上为给定目的地渲染视图。
private struct DestinationView: View {
    let destination: Destination

    var body: some View {
        switch destination {
        case .sidebar(let item):
            SidebarDestinationView(item: item)
        case .downloaded:
            DownloadedMusicView()
        case .downloadTasks:
            DownloadTasksView()
        case .openSourceLicenses:
            OpenSourceLicensesView()
        case .playlist(let id):
            PlaylistDetailView(playlistID: id)
        case .radarPlaylist(let id):
            PlaylistDetailView(playlistID: id, recommendationContext: nil)
        case .album(let id):
            AlbumDetailView(albumID: id)
        case .artist(let id):
            ArtistDetailView(artistID: id)
        case .artistSection(let id, let section):
            ArtistSectionView(artistID: id, section: section)
        case .daily:
            DailySongsView()
        case .toplists:
            ToplistsView()
        case .providerToplists(let provider):
            ProviderToplistsView(provider: provider)
        case .newAlbums:
            Text("新专辑").font(.headline).padding()
        case .recommendedArtists:
            Text("推荐艺术家").font(.headline).padding()
        case .recents:
            RecentsView()
        case .playRanking:
            Text("播放排行").font(.headline).padding()
        case .collections:
            CollectionsView()
        case .librarySection(let section):
            LibrarySectionView(section: section)
        case .cloud:
            CloudView()
        case .search(let query):
            SearchView(query: query)
        case .searchKind(let route):
            SearchKindView(route: route)
        case .qqBrowse(let kind):
            QQMusicBrowseView(kind: kind)
        case .exploreCategory(let category):
            ExploreCategoryView(category: category)
        case .aggregate(let page):
            AggregatePageView(page: page)
        case .platformPlaylists(let provider):
            PlatformPlaylistsView(provider: provider)
        }
    }
}

/// iOS 15 兼容导航链接：`NavigationLink.init(value:label:)` 是 iOS 16.0+ 的 API。
/// 在 iOS 15 上使用 `Button` 触发环境值 `openDestination`，由
/// `CompatNavigationStackPath` 处理路径入栈，实现可点击跳转。
struct CompatNavigationLink<Value: Hashable, Label: View>: View {
    let value: Value
    @ViewBuilder let label: () -> Label
    @Environment(\.openDestination) private var openDestination

    var body: some View {
        Button {
            if let destination = value as? Destination {
                CodaLogCollector.shared.notice("CompatNavigationLink", "导航跳转: \(destination)")
                openDestination(destination)
            } else {
                CodaLogCollector.shared.warning("CompatNavigationLink", "无法将值转换为 Destination: \(value)")
            }
        } label: {
            label()
        }
        .buttonStyle(.plain)
    }
}

#endif