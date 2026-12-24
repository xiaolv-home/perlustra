import AppKit
import SwiftUI
import PerlustraCore
import PerlustraObjC

struct LoadingState {
    var label: String
    var fraction: Double?
}

/// Per-window state: current file, active renderer, siblings and transient UI.
@MainActor
final class ViewerModel: ObservableObject, RenderHost, Identifiable {
    nonisolated var id: ObjectIdentifier { ObjectIdentifier(self) }
    let tab = TabSummary()
    @Published private(set) var file: FileContext? {
        didSet {
            tab.file = file
            if tab.dirty { tab.dirty = false }
        }
    }
    @Published private(set) var engine: String = ""
    @Published private(set) var loading: LoadingState?
    @Published var notice: Notice?
    @Published private(set) var siblings: [URL] = []
    @Published private(set) var siblingIndex: Int?
    @Published private(set) var infoSections: [InfoSection] = []
    @Published private(set) var statusText: String = ""
    @Published private(set) var controls: AnyView?
    private var controlsOwner: ObjectIdentifier?
    @Published private(set) var controlsPlacement: ControlsPlacement = .none
    @Published private(set) var failures: [String] = []
    @Published var isDropTargeted = false
    /// The window's sidebar folder (shared by its tabs; follows the file that opens).
    weak var browser: FolderBrowser?

    private(set) var renderer: Renderer?
    weak var stage: StageViewController?
    weak var windowController: ViewerWindowController?
    var sidebarHost: SidebarHost? { windowController }
    var window: NSWindow? { windowController?.window }
    /// True for the tab that is showing (only it may set the window's title).
    var isCurrent: Bool { windowController?.model === self }
    var isCurrentDocument: Bool { isCurrent }

    private var activeHost: RendererHost?
    private(set) var requestedURL: URL?
    private let rendererChain: (FileContext) -> [Renderer.Type]
    private let recordsRecentFiles: Bool
    private var loadTask: Task<Void, Never>?
    private var chain: [Renderer.Type] = []
    private var chainPosition = 0
    private var loadGeneration = 0
    /// Last successful load per renderer, for diagnostics (`--probe`).
    var onLoadFinished: ((String, [String]) -> Void)?

    init(recordsRecentFiles: Bool = true, rendererChain: @escaping (FileContext) -> [Renderer.Type] = RendererRegistry.chain(for:)) {
        self.recordsRecentFiles = recordsRecentFiles
        self.rendererChain = rendererChain
    }

    /// Only the active renderer may update this document or navigate away from it.
    private final class RendererHost: RenderHost {
        weak var model: ViewerModel?
        weak var renderer: Renderer?

        init(model: ViewerModel, renderer: Renderer) {
            self.model = model
            self.renderer = renderer
        }

        private var active: ViewerModel? {
            guard let model, let renderer, model.renderer === renderer, model.activeHost === self else { return nil }
            return model
        }

        var window: NSWindow? { active?.window }
        var isCurrentDocument: Bool { active?.isCurrent == true }
        var notice: Notice? {
            get { active?.notice }
            set { active?.notice = newValue }
        }

        func reportProgress(_ fraction: Double?, label: String?) { active?.reportProgress(fraction, label: label) }
        func requestFallback(from renderer: Renderer, reason: String) { active?.requestFallback(from: renderer, reason: reason) }
        func showNotice(_ text: String, style: NoticeStyle, action: NoticeAction?) {
            let guarded = action.map { action in
                NoticeAction(
                    title: action.title,
                    handler: { [weak self] in
                        guard self?.active != nil else { return }
                        action.handler()
                    })
            }
            active?.showNotice(text, style: style, action: guarded)
        }
        func rendererDidUpdate() { active?.rendererDidUpdate() }
        func open(_ url: URL) { active?.open(url) }
        func openInNewTab(_ url: URL) {
            guard let active else { ArchivePreviewCache.shared.discardUnclaimed(url); return }
            active.openInNewTab(url)
        }
    }

    // MARK: Opening

    /// Asks to save pending edits; `done(true)` when it is fine to leave the file
    /// (saved or discarded), `done(false)` when the user cancelled or saving failed.
    func confirmLeaving(_ done: @escaping (Bool) -> Void) {
        guard let r = renderer, r.hasUnsavedChanges, let name = file?.name else { done(true); return }
        let alert = NSAlert()
        alert.messageText = "要保存对「\(name)」的修改吗？"
        alert.informativeText = "如果不保存，你的修改将会丢失。"
        alert.addButton(withTitle: "保存")
        alert.addButton(withTitle: "取消")
        alert.addButton(withTitle: "不保存")
        alert.buttons[2].hasDestructiveAction = true
        let handle: (NSApplication.ModalResponse) -> Void = { resp in
            switch resp {
            case .alertFirstButtonReturn: r.saveChanges { ok in done(ok) }
            case .alertThirdButtonReturn: done(true)
            default: done(false)
            }
        }
        if let w = window { alert.beginSheetModal(for: w, completionHandler: handle) } else { handle(alert.runModal()) }
    }

    func open(_ url: URL) {
        if renderer?.hasUnsavedChanges == true {
            confirmLeaving { [weak self] ok in if ok { self?.openNow(url) } }
            return
        }
        openNow(url)
    }

    private func openNow(_ url: URL) {
        let url = url.standardizedFileURL
        let previousURL = requestedURL
        if previousURL != url {
            ArchivePreviewCache.shared.retain(url)
            requestedURL = url
        }
        siblings = []
        siblingIndex = nil
        loadGeneration += 1
        let gen = loadGeneration
        loadTask?.cancel()
        // Keep the current file on screen until the new one is ready (no blank flash).
        activeHost = nil
        if let r = renderer {
            r.willBeReplaced()
            if let installedView {
                retireOutgoing()
                if let previousURL { ArchivePreviewCache.shared.retain(previousURL) }
                outgoing = (r, installedView, previousURL)
            }
            // An in-flight makeView owns its cleanup until it returns.
            renderer = nil
            installedView = nil
        }
        if let previousURL, previousURL != url {
            ArchivePreviewCache.shared.release(previousURL)
        }
        notice = nil
        failures = []
        loading = LoadingState(label: "正在识别格式…", fraction: nil)
        if isCurrent {
            window?.title = url.lastPathComponent
            window?.representedURL = url
        }
        let isArchivePreview = ArchivePreviewCache.shared.isPreviewFile(url)
        if !isArchivePreview {
            browser?.reveal(url)
            if recordsRecentFiles && !AppEnvironment.isScripted {
                NSDocumentController.shared.noteNewRecentDocumentURL(url)
                RecentFiles.add(url)
            }
        }

        loadTask = Task { [weak self] in
            let ctx = await Task.detached(priority: .userInitiated) { FileContext(url: url) }.value
            guard let self, gen == self.loadGeneration, !Task.isCancelled else { return }
            self.file = ctx
            self.chain = self.rendererChain(ctx)
            self.chainPosition = 0
            self.refreshSiblings(for: url)
            await self.runChain(gen: gen)
        }
    }

    private func runChain(gen: Int) async {
        guard let file else { return }
        while chainPosition < chain.count {
            guard gen == loadGeneration, !Task.isCancelled else { return }
            let type = chain[chainPosition]
            let r = type.init()
            renderer = r
            let host = RendererHost(model: self, renderer: r)
            activeHost = host
            engine = type.engineName
            loading = LoadingState(label: "正在载入…", fraction: loading?.fraction)
            ArchivePreviewCache.shared.retain(file.url)
            defer { ArchivePreviewCache.shared.release(file.url) }
            do {
                debugLog("try \(type.engineName)")
                let view = try await r.makeView(for: file, host: host)
                debugLog("made \(type.engineName)")
                guard gen == loadGeneration, !Task.isCancelled, renderer === r else {
                    if renderer === r {
                        activeHost = nil
                        renderer = nil
                    }
                    retire(r, view: view)
                    return
                }
                install(view, renderer: r)
                return
            } catch {
                let current = gen == loadGeneration && !Task.isCancelled && renderer === r
                if renderer === r {
                    activeHost = nil
                    renderer = nil
                }
                r.cleanup()
                guard current else { return }
                if case RenderError.cancelled = error {
                    loading = nil
                    retireOutgoing()
                    stage?.showFailure(file: file, reasons: ["已取消载入"])
                    return
                }
                let msg = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                failures.append("\(type.engineName)：\(msg)")
                Log.write("\(type.engineName) failed on \(file.name): \(msg)")
                chainPosition += 1
            }
        }
        // Nothing could render it (HexRenderer only fails on unreadable files).
        retireOutgoing()
        loading = nil
        renderer = nil
        engine = "—"
        // Strip internal engine names before showing reasons on screen (CONTRIBUTING.md).
        let userReasons = failures.map { line in
            line.split(separator: "：", maxSplits: 1).count == 2
                ? String(line.split(separator: "：", maxSplits: 1)[1])
                : line
        }
        stage?.showFailure(file: file, reasons: userReasons)
        onLoadFinished?("none", failures)
    }

    /// The view the current renderer installed (taken apart when the renderer goes away).
    private var installedView: NSView?
    var isReady: Bool { renderer != nil && installedView != nil }
    /// The previous file's renderer, still on screen until the next one is ready.
    private var outgoing: (renderer: Renderer, view: NSView, url: URL?)?

    private func retireOutgoing() {
        guard let o = outgoing else { return }
        outgoing = nil
        retire(o.renderer, view: o.view)
        if let url = o.url { ArchivePreviewCache.shared.release(url) }
    }

    /// Ends a renderer: its own cleanup, then its view tree is taken apart. Renderers own views
    /// that embed SwiftUI views observing the renderer (formula bar, sidebars…); those are
    /// reference cycles, and without this a closed file — with all its data — stays in memory.
    private func retire(_ r: Renderer, view: NSView?) {
        r.cleanup()
        if let view {
            var reason: NSString?
            if !LPTry({ view.dismantleTree() }, &reason) { Log.write("dismantle failed: \(reason ?? "?")") }
        }
        if installedView === view { installedView = nil }
    }

    private func install(_ view: NSView, renderer r: Renderer) {
        loading = nil
        installedView = view
        var reason: NSString?
        let previous = outgoing.map { ObjectIdentifier($0.renderer) }
        let ok = LPTry(
            {
                if let stage = self.stage {
                    stage.install(
                        view, presentation: r.presentation,
                        replaced: { [weak self] in
                            guard let self, let previous,
                                self.outgoing.map({ ObjectIdentifier($0.renderer) }) == previous
                            else { return }
                            self.retireOutgoing()
                        })
                } else {
                    self.retireOutgoing()
                }
            }, &reason)
        if !ok {
            // AppKit raised while laying out the renderer: treat it as a renderer failure.
            requestFallback(from: r, reason: "界面异常：\(reason ?? "未知")")
            return
        }
        if isCurrent { window?.makeFirstResponder(r.initialFirstResponder ?? view) }
        rendererDidUpdate()
        // Showing a file another way is routine and says so in 简介; a banner only when what is
        // on screen is raw content of a damaged file, so the gibberish has an explanation.
        if !failures.isEmpty, notice == nil, fallbackNote(shownBy: r).showsRawContent {
            showNotice(fallbackNote(shownBy: r).message, style: .info, action: nil)
        }
        onLoadFinished?(type(of: r).engineName, failures)
    }

    /// How the file came to be shown this way (in 简介 rather than as a banner).
    private func openingNotes(_ r: Renderer) -> [InfoSection] {
        var items: [InfoItem] = []
        if let f = file, let src = ArchivePreviewCache.shared.previewSource(for: f.url) {
            items.append(InfoItem("压缩包预览", "来自「\(src.archiveName)」中的 \(src.entryPath)，关闭标签后自动清理"))
        }
        if !failures.isEmpty { items.append(InfoItem("显示方式", fallbackNote(shownBy: r).message)) }
        if let f = file, f.format.extensionMismatch {
            items.append(InfoItem("扩展名", ".\(f.ext.isEmpty ? "（无）" : f.ext) 与实际内容不符，按「\(f.format.label)」打开"))
        }
        return items.isEmpty ? [] : [InfoSection("打开方式", items)]
    }

    /// How the file came to be shown this way.
    private func fallbackNote(shownBy r: Renderer) -> FallbackNote {
        // "PDFKit：PDF 无法解析（…）" → "PDF 无法解析（…）"
        let reason = (failures.last ?? "").split(separator: "：", maxSplits: 1).last.map(String.init) ?? ""
        return r.fallbackNote(for: file, reason: reason)
    }

    private func teardownRenderer() {
        retireOutgoing()
        activeHost = nil
        if let r = renderer {
            r.willBeReplaced()
            if let installedView { retire(r, view: installedView) }
        }
        renderer = nil
        stage?.clear()
        controls = nil
        controlsPlacement = .none
        infoSections = []
        statusText = ""
        engine = ""
    }

    /// Invalidate callbacks as soon as a tab is removed, even if its view is dismantled later.
    func beginClosing() {
        loadGeneration += 1
        loadTask?.cancel()
        activeHost = nil
    }

    func close() {
        beginClosing()
        let closingURL = requestedURL
        requestedURL = nil
        siblings = []
        siblingIndex = nil
        teardownRenderer()
        file = nil
        loading = nil
        notice = nil
        if let closingURL { ArchivePreviewCache.shared.release(closingURL) }
    }

    func cancelLoading() {
        retireOutgoing()
        loadGeneration += 1
        loadTask?.cancel()
        teardownRenderer()
        loading = nil
        if let f = file, f.url == requestedURL {
            stage?.showFailure(file: f, reasons: ["已取消载入"])
        } else {
            if let requestedURL { ArchivePreviewCache.shared.release(requestedURL) }
            requestedURL = nil
            file = nil
            if isCurrent {
                window?.title = "Perlustra"
                window?.representedURL = nil
            }
            stage?.showEmpty()
        }
    }

    // MARK: RenderHost

    func reportProgress(_ fraction: Double?, label: String?) {
        if let label { loading = LoadingState(label: label, fraction: fraction) } else { loading = nil }
    }

    func requestFallback(from r: Renderer, reason: String) {
        guard r === renderer else { return }
        failures.append("\(type(of: r).engineName)：\(reason)")
        loadTask?.cancel()
        activeHost = nil
        r.willBeReplaced()
        if let installedView { retire(r, view: installedView) }
        renderer = nil
        retireOutgoing()
        stage?.clear()
        chainPosition += 1
        let gen = loadGeneration
        loadTask = Task { [weak self] in await self?.runChain(gen: gen) }
    }

    func showNotice(_ text: String, style: NoticeStyle, action: NoticeAction?) {
        notice = Notice(text: text, style: style, action: action)
    }

    func rendererDidUpdate() {
        guard let r = renderer else { return }
        let dirty = r.hasUnsavedChanges
        if tab.dirty != dirty { tab.dirty = dirty }
        if isCurrent, let w = window, w.isDocumentEdited != dirty { w.isDocumentEdited = dirty }
        // Everything showing a model redraws at each assignment, so only real changes are made.
        let sections = r.infoSections + openingNotes(r)
        if !InfoSection.sameContent(infoSections, sections) { infoSections = sections }
        let status = r.statusText
        if statusText != status { statusText = status }
        // A renderer's controls watch it themselves; the view only needs replacing when they come
        // or go, or belong to another renderer.
        let owner = ObjectIdentifier(r)
        let newControls = r.controls
        if controlsOwner != owner || (controls == nil) != (newControls == nil) {
            controls = newControls
            controlsOwner = owner
        }
        let placement = controls == nil ? ControlsPlacement.none : r.controlsPlacement
        if controlsPlacement != placement { controlsPlacement = placement }
        let name = type(of: r).engineName
        if engine != name { engine = name }
    }

    // MARK: Siblings

    func refreshSiblings(for url: URL) {
        let dir = url.deletingLastPathComponent()
        let showHidden = AppSettings.shared.showHiddenSiblings
        let current = loadGeneration
        Task { [weak self, weak browser] in
            let list: [URL]
            if let files = await browser?.files(in: dir, showHidden: showHidden), files.contains(url) {
                list = files
            } else {
                guard self?.loadGeneration == current else { return }
                list = await Task.detached(priority: .utility) {
                    ViewerModel.listSiblings(in: dir, showHidden: showHidden)
                }.value
            }
            guard let self, current == self.loadGeneration, self.file?.url == url else { return }
            self.siblings = list
            self.siblingIndex = list.firstIndex(of: url)
        }
    }

    nonisolated static func listSiblings(in dir: URL, showHidden: Bool) -> [URL] {
        FolderBrowser.list(dir, showHidden: showHidden).compactMap { $0.isFolder ? nil : $0.url }
    }

    /// Opens a file in a tab of its own (or switches to it when already open).
    func openInNewTab(_ url: URL) {
        sidebarHost?.openInTab(url)
    }

    func navigate(_ delta: Int) {
        guard let cur = siblingIndex, !siblings.isEmpty else { return }
        let next = cur + delta
        guard next >= 0, next < siblings.count else { NSSound.beep(); return }
        open(siblings[next])
    }

    var canGoBack: Bool { (siblingIndex ?? 0) > 0 }
    var canGoForward: Bool { (siblingIndex ?? Int.max) < siblings.count - 1 }

    // MARK: Commands

    func perform(_ c: ViewerCommand) {
        guard installedView != nil else { return }
        renderer?.perform(c)
    }
    func supports(_ c: ViewerCommand) -> Bool {
        installedView != nil && renderer?.supports(c) == true
    }
}
