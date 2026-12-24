import AppKit
import PerlustraCore
import SwiftUI

/// Geometry for the home page, measured in points of the available stage (after sidebars).
/// Keep ordinary windows comfortable and make extra room useful on large displays.
struct HomeLayout {
    let width: CGFloat
    let height: CGFloat

    var margin: CGFloat {
        let minimum = min(40, max(20, width * 0.04))
        return min(width / 4, max(minimum, min(width * 0.08, (width - 1120) / 2), (width - 2000) / 2))
    }
    var contentWidth: CGFloat { max(0, width - margin * 2) }
    var scale: CGFloat { min(1.32, max(1, 1 + (contentWidth - 1120) / 2200)) }
    var compactHeader: Bool { contentWidth < 520 * scale }
    var titleSize: CGFloat {
        let base = min(84, max(60, 60 + (width - 620) * 0.12))
        return min(base, max(34, contentWidth / 3.8)) * scale
    }
    var titleEnd: CGFloat { margin + max(342 * scale, titleSize * 372 / 84) }
    var showsArtwork: Bool { width >= titleEnd + 200 * scale }

    var heroHeight: CGFloat {
        let minimum = (contentWidth < 330 ? 292 : 265) * scale
        return min(max(height * 0.4, minimum), 400 * scale)
    }

    var cardGap: CGFloat { 18 * scale }
    var columns: Int { max(1, Int((contentWidth + cardGap) / (166 * scale + cardGap))) }
    var cardWidth: CGFloat { max(0, (contentWidth - CGFloat(columns - 1) * cardGap) / CGFloat(columns)) }
    var cardHeight: CGFloat { cardWidth * 0.75 + 44 * scale }
    var rows: Int {
        let reserved = (compactHeader ? 116 : 86) * scale
        return max(1, Int(max(0, height - heroHeight - reserved + cardGap) / (cardHeight + cardGap)))
    }
    var formatColumns: Int { max(1, min(4, Int((contentWidth + cardGap) / (200 * scale + cardGap)))) }
}

/// The start page: fine engraved lines under a loupe, the two things you came to do, and a contact sheet
/// of what you had open.
struct HomeView: View {
    @ObservedObject var model: ViewerModel
    @State private var recents: [RecentFile] = []
    @State private var folders: [URL] = []
    @State private var query = ""
    @State private var showsAll = false
    @State private var shown = false

    var body: some View {
        GeometryReader { geo in
            let layout = HomeLayout(width: geo.size.width, height: geo.size.height)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    hero(layout: layout)
                        .frame(maxWidth: .infinity, minHeight: layout.heroHeight, maxHeight: layout.heroHeight, alignment: .leading)
                        .background {
                            if layout.showsArtwork {
                                GuillocheCanvas(isDropTargeted: model.isDropTargeted, titleEnd: layout.titleEnd)
                            }
                        }
                    below(layout: layout)
                        .frame(width: layout.contentWidth, alignment: .leading)
                        .padding(.horizontal, layout.margin)
                        .padding(.bottom, 26 * layout.scale)
                        .reveal(shown, 3)
                }
                .frame(minHeight: geo.size.height, alignment: .top)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicators(.hidden)
        }
        .task { await reload() }
        .onReceive(NotificationCenter.default.publisher(for: RecentFiles.didChange)) { _ in
            Task { await reload() }
        }
        .onAppear { shown = true }
    }

    private func reload() async {
        let listed = RecentFiles.listed()
        let found = await Task.detached(priority: .userInitiated) { RecentFiles.details(of: listed) }.value
        recents = found
        folders = AppEnvironment.isScripted ? [] : Array(FolderBrowser.recentFolders.prefix(5))
    }

    // MARK: Hero

    private func hero(layout: HomeLayout) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Perlustra")
                .font(.system(size: layout.titleSize, weight: .regular, design: .serif))
                .tracking(-layout.titleSize / 30)
                .lineLimit(1).minimumScaleFactor(0.5)
                .reveal(shown, 0)
            Text("一个窗口，看清每一种文件。")
                .font(.system(size: 15 * layout.scale))
                .foregroundStyle(.secondary)
                .padding(.top, 4)
                .reveal(shown, 1)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10 * layout.scale) { heroButtons(scale: layout.scale) }
                VStack(alignment: .leading, spacing: 8) { heroButtons(scale: layout.scale) }
            }
            .padding(.top, 26 * layout.scale)
            .reveal(shown, 2)
            Text(model.isDropTargeted ? "松开以打开" : "也可以把文件拖到窗口里")
                .font(.system(size: 11.5 * layout.scale))
                .foregroundStyle(model.isDropTargeted ? Theme.ember : Color.secondary.opacity(0.8))
                .animation(.easeOut(duration: 0.15), value: model.isDropTargeted)
                .padding(.top, 12 * layout.scale)
                .reveal(shown, 2)
        }
        .padding(.horizontal, layout.margin)
    }

    @ViewBuilder
    private func heroButtons(scale: CGFloat) -> some View {
        HomeButton(title: "打开文件", key: "⌘O", isPrimary: true, scale: scale) {
            NSApp.sendAction(#selector(AppActions.showOpenPanel(_:)), to: nil, from: nil)
        }
        HomeButton(title: "新建文稿", key: "⌘N", isPrimary: false, scale: scale) {
            NSApp.sendAction(#selector(AppDelegate.newMarkdownDocument(_:)), to: AppDelegate.shared, from: nil)
        }
        HomeButton(title: "模版库", key: "", isPrimary: false, scale: scale) {
            NSApp.sendAction(#selector(AppDelegate.showTemplates(_:)), to: AppDelegate.shared, from: nil)
        }
    }

    // MARK: Below the fold

    @ViewBuilder
    private func below(layout: HomeLayout) -> some View {
        if recents.isEmpty {
            formats(layout: layout).padding(.top, 8)
        } else {
            let matches = RecentFiles.matching(recents, query: query)
            let limit = (showsAll || !query.isEmpty) ? matches.count : layout.columns * layout.rows
            VStack(alignment: .leading, spacing: 14 * layout.scale) {
                header(total: matches.count, showing: min(limit, matches.count), layout: layout)
                if matches.isEmpty {
                    Text("没有找到「\(query)」").font(.system(size: 12 * layout.scale)).foregroundStyle(.secondary).frame(height: 60)
                } else {
                    LazyVGrid(
                        columns: Array(repeating: GridItem(.flexible(minimum: 0), spacing: layout.cardGap, alignment: .top), count: layout.columns),
                        alignment: .leading, spacing: layout.cardGap
                    ) {
                        ForEach(matches.prefix(limit)) { file in
                            RecentCard(file: file, model: model, scale: layout.scale)
                        }
                    }
                }
                if !folders.isEmpty && query.isEmpty { folderLine(scale: layout.scale) }
            }
        }
    }

    private func header(total: Int, showing: Int, layout: HomeLayout) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12 * layout.scale) {
                SectionLabel(text: "最近打开", scale: layout.scale)
                if total > showing || showsAll {
                    Button(showsAll ? "收起" : "全部 \(total) 个") { showsAll.toggle() }
                        .buttonStyle(.plain).font(.system(size: 11 * layout.scale)).foregroundStyle(Theme.ember)
                }
                Spacer(minLength: 0)
                if recents.count > 6 && !layout.compactHeader {
                    RecentSearchField(query: $query, scale: layout.scale)
                }
                Button("清除") { RecentFiles.clear() }
                    .buttonStyle(.plain).font(.system(size: 11 * layout.scale)).foregroundStyle(.secondary)
            }
            .frame(minHeight: 22 * layout.scale)
            if recents.count > 6 && layout.compactHeader {
                RecentSearchField(query: $query, scale: layout.scale)
            }
        }
    }

    private func folderLine(scale: CGFloat) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: 14 * scale) {
                SectionLabel(text: "文件夹", scale: scale)
                ForEach(folders, id: \.self) { folder in
                    FolderLink(folder: folder, scale: scale) {
                        guard let controller = model.windowController else { return }
                        controller.browser.show(folder)
                        if !controller.isSidebarVisible { controller.toggleFileSidebar(nil) }
                    }
                }
            }
            .fixedSize(horizontal: true, vertical: false)
        }
        .scrollIndicators(.hidden)
        .padding(.top, 4 * scale)
    }

    /// For a first launch, when there is nothing to go back to: what the app can open.
    private func formats(layout: HomeLayout) -> some View {
        let kinds: [(FormatCategory, String)] = [
            (.document, "PDF · Office · iWork"), (.image, "照片 · RAW · HDR"), (.media, "视频 · 音频"), (.code, "文本 · 代码 · Markdown"),
            (.data, "表格 · JSON · Plist"), (.archive, "压缩包 · 文件夹"), (.font, "TTF · OTF · WOFF"), (.web, "HTML · SVG"),
        ]
        return LazyVGrid(
            columns: Array(repeating: GridItem(.flexible(minimum: 0), spacing: layout.cardGap, alignment: .leading), count: layout.formatColumns),
            alignment: .leading, spacing: 10 * layout.scale
        ) {
            ForEach(kinds, id: \.0) { kind, detail in
                HStack(spacing: 9 * layout.scale) {
                    Rectangle().fill(Theme.tint(kind)).frame(width: 9 * layout.scale, height: 9 * layout.scale)
                    Text(Theme.categoryName(kind)).font(.system(size: 12 * layout.scale, weight: .semibold))
                    Text(detail).font(.system(size: 11.5 * layout.scale)).foregroundStyle(.secondary).lineLimit(1)
                }
            }
        }
    }
}

private extension View {
    /// One-time staggered entrance: fade and settle 6pt upward.
    func reveal(_ shown: Bool, _ step: Int) -> some View {
        self.opacity(shown ? 1 : 0)
            .offset(y: shown ? 0 : 6)
            .animation(.easeOut(duration: 0.42).delay(Double(step) * 0.06), value: shown)
    }
}

private struct HomeButton: View {
    let title: String
    let key: String
    let isPrimary: Bool
    let scale: CGFloat
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9 * scale) {
                Text(title).font(.system(size: 13 * scale, weight: .semibold))
                if !key.isEmpty {
                    Text(key).font(.system(size: 10.5 * scale, weight: .medium, design: .rounded))
                        .opacity(isPrimary ? 0.78 : 0.55)
                }
            }
            .foregroundStyle(isPrimary ? Color.white : Color.primary)
            .fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, 15 * scale).frame(height: 34 * scale)
            .background(
                RoundedRectangle(cornerRadius: 6 * scale, style: .continuous)
                    .fill(isPrimary ? Theme.ember.opacity(hover ? 0.88 : 1) : Color.primary.opacity(hover ? 0.11 : 0.065))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

private struct FolderLink: View {
    let folder: URL
    let scale: CGFloat
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5 * scale) {
                Image(systemName: "folder").font(.system(size: 10 * scale))
                Text(folder.lastPathComponent).font(.system(size: 11.5 * scale)).lineLimit(1)
            }
            .foregroundStyle(hover ? Theme.ember : .secondary)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(folder.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
    }
}
