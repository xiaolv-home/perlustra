import AppKit
import ImageIO
import PDFKit
import PerlustraCore
import SQLite3
import Testing
@testable import PerlustraApp

@MainActor
@Suite("预览器连续操作与生命周期", .serialized)
struct ViewerLifecycleTests {
    private func temporaryFolder() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<400 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(condition())
    }

    @Test("打开 A、切到 B、未完成又切到 C、主动降级、关闭加载中的文件")
    func overlappingLoads() async throws {
        let dir = try temporaryFolder()
        let urls = try ["a.txt", "b.txt", "c.txt", "d.txt"].map {
            let url = dir.appendingPathComponent($0)
            try Data($0.utf8).write(to: url)
            return url.standardizedFileURL
        }
        defer { try? FileManager.default.removeItem(at: dir) }
        DelayedPreview.instances = []
        defer {
            DelayedPreview.instances.forEach { $0.finish() }
            DelayedPreview.instances = []
        }
        let model = ViewerModel(recordsRecentFiles: false, rendererChain: { _ in [DelayedPreview.self, DelayedPreview.self] })
        defer { model.close() }

        model.open(urls[0])
        #expect(model.requestedURL == urls[0])
        #expect(!model.isReady)
        try await waitUntil { DelayedPreview.instances.count == 1 }
        let a = try #require(DelayedPreview.instances.first)
        a.finish()
        try await waitUntil { model.loading == nil }
        #expect(model.renderer === a)
        #expect(model.isReady)

        model.open(urls[1])
        #expect(!model.isReady)
        #expect(model.siblings.isEmpty)
        try await waitUntil { DelayedPreview.instances.count == 2 }
        let b = DelayedPreview.instances[1]
        model.open(urls[2])
        try await waitUntil { DelayedPreview.instances.count == 3 }
        let c = DelayedPreview.instances[2]
        #expect(a.cleanupCount == 0)
        #expect(b.cleanupCount == 0)
        b.host?.reportProgress(1, label: "过期进度")
        b.host?.showNotice("过期通知", style: .warning, action: nil)
        b.host?.open(urls[0])
        #expect(model.loading?.label != "过期进度")
        #expect(model.notice == nil)
        #expect(model.requestedURL == urls[2])
        c.finish()
        try await waitUntil { model.loading == nil }
        #expect(a.cleanupCount == 1)
        b.finish()
        try await waitUntil { b.cleanupCount == 1 }
        #expect(model.renderer === c)
        #expect(model.file?.url == urls[2])

        c.host?.requestFallback(from: c, reason: "测试降级")
        try await waitUntil { DelayedPreview.instances.count == 4 }
        let fallback = DelayedPreview.instances[3]
        #expect(c.cleanupCount == 1)
        fallback.finish()
        try await waitUntil { model.loading == nil }
        #expect(model.renderer === fallback)

        model.open(urls[3])
        try await waitUntil { DelayedPreview.instances.count == 5 }
        let d = DelayedPreview.instances[4]
        model.beginClosing()
        d.host?.showNotice("已关闭的通知", style: .warning, action: nil)
        #expect(model.notice == nil)
        model.close()
        d.finish()
        try await waitUntil { d.cleanupCount == 1 }
        #expect(fallback.cleanupCount == 1)
        #expect(model.file == nil)
        #expect(model.renderer == nil)
        #expect(DelayedPreview.instances.allSatisfy { $0.cleanupCount == 1 })
    }

    @Test("加载没结束就要求降级，原请求晚到也不能恢复旧预览")
    func fallbackDuringLoad() async throws {
        let dir = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("x.txt")
        try Data("x".utf8).write(to: url)
        DelayedPreview.instances = []
        defer {
            DelayedPreview.instances.forEach { $0.finish() }
            DelayedPreview.instances = []
        }
        let model = ViewerModel(recordsRecentFiles: false, rendererChain: { _ in [DelayedPreview.self, DelayedPreview.self] })
        defer { model.close() }
        model.open(url)
        try await waitUntil { DelayedPreview.instances.count == 1 }
        let first = DelayedPreview.instances[0]
        first.host?.requestFallback(from: first, reason: "晚到")
        try await waitUntil { DelayedPreview.instances.count == 2 }
        let fallback = DelayedPreview.instances[1]
        fallback.finish()
        try await waitUntil { model.loading == nil }
        first.finish()
        try await waitUntil { first.cleanupCount == 1 }
        #expect(model.renderer === fallback)
        #expect(model.failures.count == 1)
    }

    @Test("切换目录立刻清空旧文件，多次切换只保留最后目录")
    func folderSwitches() async throws {
        let root = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let a = root.appendingPathComponent("a", isDirectory: true)
        let b = root.appendingPathComponent("b", isDirectory: true)
        for dir in [a, b] {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try Data().write(to: dir.appendingPathComponent(dir.lastPathComponent + ".txt"))
        }
        let browser = FolderBrowser(remembersDirectory: false)
        browser.show(a)
        try await waitUntil { browser.items.map(\.name) == ["a.txt"] }
        browser.show(b)
        #expect(browser.items.isEmpty)
        #expect(!browser.canCreateFiles)
        browser.show(a)
        browser.show(b)
        try await waitUntil { browser.items.map(\.name) == ["b.txt"] }
        #expect(browser.dir == b.standardizedFileURL)
        #expect(browser.canCreateFiles)
    }

    @Test("同一压缩包预览被两个标签使用，关闭其一不删除文件")
    func sharedArchivePreview() throws {
        let dir = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let input = dir.appendingPathComponent("sample.txt")
        try Data("内容".utf8).write(to: input)
        let archive = dir.appendingPathComponent("sample.zip")
        _ = try ArchiveWriter.compress(items: [input], to: archive)
        let cache = ArchivePreviewCache.shared
        let preview = try cache.extractForPreview(archiveURL: archive, entryPath: "sample.txt")
        defer { cache.discardUnclaimed(preview) }
        cache.retain(preview)
        cache.retain(preview)
        cache.discardUnclaimed(preview)
        cache.release(preview)
        #expect(FileManager.default.fileExists(atPath: preview.path))
        #expect(cache.previewSource(for: preview)?.entryPath == "sample.txt")
        cache.release(preview)
        #expect(!FileManager.default.fileExists(atPath: preview.path))
        #expect(!cache.isPreviewFile(preview))
    }

    private func descendants(_ view: NSView) -> [NSView] {
        [view] + view.subviews.flatMap { descendants($0) }
    }

    @Test("SQLite 快速切表时清除旧数据，空表和非空表的列、行数最终一致")
    func sqliteSwitches() async throws {
        let dir = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("demo.sqlite")
        var raw: OpaquePointer?
        #expect(sqlite3_open(url.path, &raw) == SQLITE_OK)
        let handle = try #require(raw)
        let sql = """
            CREATE TABLE a (first_column INTEGER);
            INSERT INTO a VALUES (1),(2);
            CREATE TABLE b (empty_column TEXT);
            CREATE TABLE c (last_column TEXT);
            INSERT INTO c VALUES ('last');
            """
        let result = sqlite3_exec(handle, sql, nil, nil, nil)
        sqlite3_close(handle)
        #expect(result == SQLITE_OK)

        let host = PreviewTestHost()
        let renderer = SQLiteRenderer()
        let root = try await renderer.makeView(for: FileContext(url: url), host: host)
        defer { renderer.cleanup() }
        let tables = descendants(root).compactMap { $0 as? NSTableView }
        let list = try #require(tables.first { $0.tableColumns.first?.identifier.rawValue == "n" })
        let grid = try #require(tables.first { $0 !== list })
        try await waitUntil { grid.numberOfRows == 2 }
        list.selectRowIndexes(IndexSet(integer: 1), byExtendingSelection: false)
        #expect(grid.numberOfRows == 0)
        list.selectRowIndexes(IndexSet(integer: 2), byExtendingSelection: false)
        try await waitUntil { grid.numberOfRows == 1 }
        #expect(grid.tableColumns.map(\.title) == ["last_column"])
        list.selectRowIndexes(IndexSet(integer: 1), byExtendingSelection: false)
        try await waitUntil { grid.tableColumns.map(\.title) == ["empty_column"] }
        #expect(grid.numberOfRows == 0)
    }

    @Test("PDF 搜索快速更换查询、关闭搜索、重新搜索")
    func rapidPDFSearch() async throws {
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let url = repo.appendingPathComponent("fixtures/docs/outline.pdf")
        let host = PreviewTestHost()
        let renderer = PDFRenderer()
        let root = try await renderer.makeView(for: FileContext(url: url), host: host)
        defer { renderer.cleanup() }
        renderer.showSearch()
        let field = try #require(descendants(root).compactMap { $0 as? NSSearchField }.first)
        func query(_ value: String) {
            field.stringValue = value
            _ = field.sendAction(field.action, to: field.target)
        }
        query("keyword")
        query("neverfound123")
        query("keyword")
        renderer.hideSearch()
        try await Task.sleep(for: .milliseconds(150))
        #expect(renderer.searchStatus.isEmpty)
        #expect(renderer.pdfView.highlightedSelections?.isEmpty != false)
        renderer.showSearch()
        query("keyword")
        try await waitUntil { renderer.searchStatus != "搜索中…" }
        #expect(renderer.searchStatus == "1 / 12")
        renderer.nextMatch()
        #expect(renderer.searchStatus == "2 / 12")
        query("neverfound123")
        try await waitUntil { renderer.searchStatus == "无结果" }
        renderer.prevMatch()
        #expect(renderer.searchStatus == "无结果")
    }

    @Test("大文本未索引完成时搜索等待正确行号，关闭搜索不跳回旧结果")
    func largeTextSearch() async throws {
        let idx = LineIndex(data: Data("first\nsecond\nneedle\nlast".utf8))
        let view = LargeTextView(index: idx)
        defer { view.stop() }
        view.showSearch()
        let field = try #require(descendants(view).compactMap { $0 as? NSSearchField }.first)
        field.stringValue = "needle"
        _ = field.sendAction(field.action, to: field.target)
        try await Task.sleep(for: .milliseconds(60))
        #expect(view.tableView.selectedRow == -1)
        idx.build()
        view.reload()
        try await waitUntil { view.tableView.selectedRow == 2 }
        field.stringValue = "last"
        _ = field.sendAction(field.action, to: field.target)
        view.hideSearch()
        try await Task.sleep(for: .milliseconds(100))
        #expect(view.tableView.selectedRow != 3)
    }

    @Test("多页图像快速翻页和旋转，最终显示最新页及角度")
    func imageSwitches() async throws {
        let dir = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("pages.tiff")
        let dest = try #require(CGImageDestinationCreateWithURL(url as CFURL, "public.tiff" as CFString, 3, nil))
        for size in [(30, 20), (60, 40), (90, 50)] {
            let context = try #require(
                CGContext(
                    data: nil, width: size.0, height: size.1, bitsPerComponent: 8,
                    bytesPerRow: size.0 * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
            let image = try #require(context.makeImage())
            CGImageDestinationAddImage(dest, image, nil)
        }
        #expect(CGImageDestinationFinalize(dest))
        let host = PreviewTestHost()
        let renderer = ImageRenderer()
        _ = try await renderer.makeView(for: FileContext(url: url), host: host)
        defer { renderer.cleanup() }
        #expect(renderer.pageCount == 3)
        renderer.showPage(1)
        renderer.rotate(1)
        renderer.showPage(2)
        renderer.rotate(1)
        renderer.rotate(-1)
        try await waitUntil { renderer.statusText.hasPrefix("50 × 90 px") }
        #expect(renderer.statusText.contains("第 3/3 页"))
        #expect(renderer.infoSections.flatMap(\.items).contains { $0.label == "尺寸" && $0.value == "90 × 50 像素" })
        renderer.showPage(-1)
        renderer.showPage(3)
        #expect(renderer.page == 2)
    }
}

@MainActor
private final class DelayedPreview: Renderer {
    static let engineName = "Delayed"
    static var instances: [DelayedPreview] = []
    static func canHandle(_ file: FileContext) -> Bool { true }
    var host: RenderHost?
    var cleanupCount = 0
    private var continuation: CheckedContinuation<NSView, Error>?

    required init() {}
    func makeView(for file: FileContext, host: RenderHost) async throws -> NSView {
        self.host = host
        return try await withCheckedThrowingContinuation {
            continuation = $0
            Self.instances.append(self)
        }
    }

    func finish() {
        continuation?.resume(returning: NSView())
        continuation = nil
    }

    func cleanup() { cleanupCount += 1 }
}

@MainActor
private final class PreviewTestHost: RenderHost {
    let window: NSWindow? = nil
    var notice: Notice?
    func reportProgress(_ fraction: Double?, label: String?) {}
    func requestFallback(from renderer: Renderer, reason: String) {}
    func rendererDidUpdate() {}
    func showNotice(_ text: String, style: NoticeStyle, action: NoticeAction?) { notice = Notice(text: text, style: style, action: action) }
    func open(_ url: URL) {}
    func openInNewTab(_ url: URL) {}
}
