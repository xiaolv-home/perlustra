import AppKit
import SwiftUI
import PerlustraCore

extension NSToolbarItem.Identifier {
    static let perlustraTitle = NSToolbarItem.Identifier("perlustra.title")
    static let perlustraNav = NSToolbarItem.Identifier("perlustra.nav")
    static let perlustraShare = NSToolbarItem.Identifier("perlustra.share")
    static let perlustraMore = NSToolbarItem.Identifier("perlustra.more")
    static let perlustraInfo = NSToolbarItem.Identifier("perlustra.info")
    static let perlustraAI = NSToolbarItem.Identifier("perlustra.ai")
}

@MainActor
/// Gives each tab that keeps a history ⌘Z to itself; the rest share the window's. AppKit consults
/// neither the delegate's `windowWillReturnUndoManager` nor an overridden `undoManager` for its own
/// undo action, so the window answers the menu's actions itself.
final class ViewerWindow: NSWindow {
    var ownUndoManager: () -> UndoManager? = { nil }
    override var undoManager: UndoManager? { ownUndoManager() ?? super.undoManager }

    @objc func undo(_ sender: Any?) { undoManager?.undo() }
    @objc func redo(_ sender: Any?) { undoManager?.redo() }

    override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        switch item.action {
        case #selector(undo(_:)): return validate(item, title: "撤销", name: undoManager?.undoActionName, enabled: undoManager?.canUndo)
        case #selector(redo(_:)): return validate(item, title: "重做", name: undoManager?.redoActionName, enabled: undoManager?.canRedo)
        default: return super.validateUserInterfaceItem(item)
        }
    }

    private func validate(_ item: NSValidatedUserInterfaceItem, title: String, name: String?, enabled: Bool?) -> Bool {
        (item as? NSMenuItem)?.title = enabled == true && name?.isEmpty == false ? "\(title) \(name ?? "")" : title
        return enabled == true
    }
}

final class ViewerWindowController: NSWindowController, NSWindowDelegate, NSToolbarDelegate, NSSharingServicePickerToolbarItemDelegate {
    /// The open documents (tabs); `model` is the one showing.
    let tabs: TabList
    var model: ViewerModel { tabs.current }
    var stage: StageViewController { stages[ObjectIdentifier(model)]! }
    /// The sidebar's folder, shared by all tabs (never rebuilt when switching).
    let browser = FolderBrowser()
    private var stages: [ObjectIdentifier: StageViewController] = [:]
    private let stageHost = NSViewController()
    private weak var displayedStage: NSView?
    private let split = NSSplitViewController()
    private var sidebarItem: NSSplitViewItem!
    private weak var tabStripContainer: TabStripContainer?
    #if DEBUG
        var debugTabStripView: NSView? { tabStripContainer }
    #endif
    private var inspectorItem: NSSplitViewItem!
    private var aiItem: NSSplitViewItem!
    /// The AI conversation in this window (it works on whichever tab is showing).
    let ai = AISession()
    var onClose: ((ViewerWindowController) -> Void)?

    init(autosave: Bool) {
        let window = ViewerWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1080, height: 720),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false)
        window.minSize = NSSize(width: 560, height: 380)
        window.titleVisibility = .hidden
        window.toolbarStyle = .unified
        // Tabs are Perlustra's own (TabStrip): switching only swaps the content view.
        window.tabbingMode = .disallowed
        window.isReleasedWhenClosed = false
        window.collectionBehavior.insert(.fullScreenPrimary)
        window.backgroundColor = Theme.stage
        // The bar over the tabs is the table too, not a tint of whatever is behind the window.
        window.titlebarAppearsTransparent = true
        let first = ViewerModel()
        tabs = TabList(first: first)
        super.init(window: window)
        tabs.updateScreen(window.screen)
        stageHost.view = NSView()
        ai.workspace = self
        adopt(first)
        show(first)

        let sidebarVC = NSHostingController(rootView: SidebarView(tabs: tabs, browser: browser))
        sidebarVC.sizingOptions = []
        sidebarItem = NSSplitViewItem(sidebarWithViewController: sidebarVC)
        sidebarItem.minimumThickness = 200
        sidebarItem.maximumThickness = 360
        sidebarItem.canCollapse = true
        sidebarItem.isCollapsed = !AppSettings.shared.showSidebar

        let stageItem = NSSplitViewItem(viewController: stageHost)
        stageItem.minimumThickness = 360

        let inspectorVC = NSHostingController(rootView: CurrentInspector(tabs: tabs))
        inspectorVC.sizingOptions = []
        inspectorItem = NSSplitViewItem(inspectorWithViewController: inspectorVC)
        inspectorItem.minimumThickness = 250
        inspectorItem.maximumThickness = 380
        inspectorItem.canCollapse = true
        inspectorItem.isCollapsed = true

        let aiVC = NSHostingController(rootView: AIPanel(session: ai, tabs: tabs))
        aiVC.sizingOptions = []
        aiItem = NSSplitViewItem(inspectorWithViewController: aiVC)
        aiItem.minimumThickness = 320
        aiItem.maximumThickness = 640
        aiItem.preferredThicknessFraction = 0.32
        aiItem.canCollapse = true
        aiItem.isCollapsed = AppEnvironment.isScripted || !UserDefaults.standard.bool(forKey: "aiPanelOpen")

        split.addSplitViewItem(sidebarItem)
        split.addSplitViewItem(stageItem)
        split.addSplitViewItem(inspectorItem)
        split.addSplitViewItem(aiItem)
        if !AppEnvironment.isScripted { split.splitView.autosaveName = "PerlustraSplit" }
        window.contentViewController = split
        window.setContentSize(NSSize(width: 1080, height: 720))

        let toolbar = NSToolbar(identifier: "PerlustraToolbar")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = false
        window.toolbar = toolbar
        window.delegate = self
        window.ownUndoManager = { [weak self] in self?.model.renderer?.documentUndoManager }

        if autosave && !AppEnvironment.isScripted {
            windowFrameAutosaveName = "PerlustraMainWindow"
            if !window.setFrameUsingName("PerlustraMainWindow") { window.center() }
        } else {
            window.center()
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    func open(_ url: URL) {
        model.open(url)
        showWindow(nil)
    }

    // MARK: Tabs

    private func adopt(_ m: ViewerModel, home: Bool = true) {
        m.windowController = self
        m.browser = browser
        let s = StageViewController(model: m, startsOnHome: home)
        m.stage = s
        stages[ObjectIdentifier(m)] = s
        stageHost.addChild(s)
    }

    /// Switch only the two affected views, keeping other tabs at their last layout.
    private func show(_ m: ViewerModel) {
        guard let s = stages[ObjectIdentifier(m)] else { return }
        // Every open document stays in the window and only its visibility changes: taking a view
        // out and putting it back makes its whole subtree lay itself out again.
        // Hidden ones don't follow the window's size either, or resizing would cost more with every
        // open tab; the one being shown catches up here.
        if s.view.superview !== stageHost.view { stageHost.view.addSubview(s.view) }
        if s.view.frame != stageHost.view.bounds { s.view.frame = stageHost.view.bounds }
        s.view.autoresizingMask = [.width, .height]
        if displayedStage !== s.view {
            displayedStage?.autoresizingMask = []
            displayedStage?.isHidden = true
            // Pin a hidden stage to its current appearance. Otherwise a theme switch
            // invalidates every offscreen grid, WebKit page and hosting view at once.
            if let old = displayedStage { old.appearance = old.effectiveAppearance }
            s.view.appearance = nil
            s.view.isHidden = false
            displayedStage = s.view
        }
        tabs.select(m)
        window?.title = m.requestedURL?.lastPathComponent ?? "Perlustra"
        window?.representedURL = m.requestedURL
        window?.isDocumentEdited = m.renderer?.hasUnsavedChanges == true
        if let fr = m.renderer?.initialFirstResponder { window?.makeFirstResponder(fr) }
        m.rendererDidUpdate()
    }

    func select(_ m: ViewerModel) {
        guard m !== model, tabs.docs.contains(where: { $0 === m }) else { return }
        show(m)
    }

    /// A new tab beside the current one: empty (home page) or opening `url`.
    @discardableResult
    func addTab(_ url: URL?) -> ViewerModel {
        let m = ViewerModel()
        adopt(m, home: url == nil)
        tabs.insert(m, after: model)
        show(m)
        if let url { m.open(url) }
        return m
    }

    /// Closes a tab (asking first if it has unsaved edits). Closing the last one leaves the
    /// window on its home page.
    func closeTab(_ m: ViewerModel) {
        guard tabs.docs.contains(where: { $0 === m }) else { return }
        if m.renderer?.hasUnsavedChanges == true {
            if m !== model { show(m) }
            m.confirmLeaving { [weak self] ok in if ok { self?.finishClosing(m) } }
            return
        }
        finishClosing(m)
    }

    private func finishClosing(_ m: ViewerModel) {
        guard tabs.docs.contains(where: { $0 === m }) else { return }
        if tabs.docs.count == 1 {
            // The last tab: back to the home page rather than an empty window.
            m.close()
            stages[ObjectIdentifier(m)]?.showEmpty()
            show(m)
            return
        }
        // The tab goes first and the clearing up (web views, players) once it has gone, so closing
        // never waits for it. Sound stops right away.
        let next = m === model ? tabs.neighbour(of: m) : nil
        let stage = stages.removeValue(forKey: ObjectIdentifier(m))
        m.renderer?.willBeReplaced()
        m.beginClosing()
        tabs.remove(m)
        if let next { show(next) }
        stage?.view.removeFromSuperview()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            m.close()
            stage?.removeFromParent()
        }
    }

    func document(for url: URL) -> ViewerModel? {
        tabs.docs.first { $0.requestedURL == url.standardizedFileURL }
    }

    var allDocuments: [ViewerModel] { tabs.docs }
    var isSidebarVisible: Bool { !sidebarItem.isCollapsed }

    /// ⌘T and the + in the tab strip: a new tab on the home page.
    @objc override func newWindowForTab(_ sender: Any?) { addTab(nil) }
    /// ⌘W: closes the tab; on an empty home page it closes the window.
    @objc func closeTabAction(_ sender: Any?) {
        if tabs.docs.count == 1 && model.requestedURL == nil { window?.performClose(sender) } else { closeTab(model) }
    }
    @objc func nextTab(_ sender: Any?) { cycleTab(1) }
    @objc func previousTab(_ sender: Any?) { cycleTab(-1) }
    func cycleTab(_ d: Int) {
        guard tabs.docs.count > 1, let i = tabs.docs.firstIndex(where: { $0 === model }) else { return }
        show(tabs.docs[(i + d + tabs.docs.count) % tabs.docs.count])
    }

    // MARK: Window delegate

    private var confirmingWindowClose = false

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard !confirmingWindowClose else { return false }
        let pending = tabs.docs.filter { $0.renderer?.hasUnsavedChanges == true }
        guard !pending.isEmpty else { return true }
        confirmingWindowClose = true

        func confirm(_ remaining: ArraySlice<ViewerModel>) {
            guard let doc = remaining.first else {
                confirmingWindowClose = false
                sender.close()
                return
            }
            show(doc)
            doc.confirmLeaving { ok in
                if ok { confirm(remaining.dropFirst()) } else { self.confirmingWindowClose = false }
            }
        }

        confirm(pending[...])
        return false
    }

    func windowWillClose(_ notification: Notification) {
        ai.stop()
        for d in tabs.docs { d.close() }
        onClose?(self)
    }

    func windowDidChangeScreen(_ notification: Notification) {
        tabs.updateScreen(window?.screen)
        updateStripWidth()
    }

    func windowDidChangeBackingProperties(_ notification: Notification) {
        tabs.updateScreen(window?.screen)
    }

    func windowDidResize(_ notification: Notification) { updateStripWidth() }

    func updateStripWidth() { updateStripWidth(sidebarCollapsed: sidebarItem?.isCollapsed ?? true) }

    /// Worked out for where the sidebar is going, so the strip doesn't wait for it to arrive.
    private func updateStripWidth(sidebarCollapsed: Bool) {
        guard let w = window, let sidebarItem else { return }
        let sidebar = sidebarCollapsed ? 0 : max(sidebarItem.minimumThickness, sidebarItem.viewController.view.frame.width)
        // What the toolbar needs besides the tabs: the buttons on the right, and with the sidebar
        // closed also the window controls and the sidebar button on the left.
        let width = max(200, w.frame.width - sidebar - (sidebarCollapsed ? 470 : 350))
        if tabs.availableWidth != width { tabs.availableWidth = width }
        tabStripContainer?.setWidth(width)
    }

    // MARK: Toolbar

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [
            .toggleSidebar, .sidebarTrackingSeparator, .perlustraTitle, .flexibleSpace, .perlustraNav, .perlustraShare, .perlustraMore,
            .inspectorTrackingSeparator, .perlustraInfo,
            .perlustraAI,
        ]
    }
    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar) + [.space]
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        switch id {
        case .perlustraTitle:
            let item = NSToolbarItem(itemIdentifier: id)
            let container = TabStripContainer(
                strip: TabStrip(
                    tabs: tabs,
                    select: { [weak self] m in self?.select(m) },
                    close: { [weak self] m in self?.closeTab(m) },
                    newTab: { [weak self] in self?.addTab(nil) }))
            tabStripContainer = container
            updateStripWidth()
            item.view = container
            item.visibilityPriority = .high
            item.label = "标签页"
            return item
        case .perlustraNav:
            let group = NSToolbarItemGroup(
                itemIdentifier: id,
                images: [
                    NSImage(systemSymbolName: "chevron.left", accessibilityDescription: "上一个")!,
                    NSImage(systemSymbolName: "chevron.right", accessibilityDescription: "下一个")!,
                ], selectionMode: .momentary, labels: ["上一个", "下一个"], target: self, action: #selector(navGroup(_:)))
            group.label = "浏览"
            group.subitems[0].toolTip = "上一个文件（←）"
            group.subitems[1].toolTip = "下一个文件（→）"
            return group
        case .perlustraShare:
            let item = NSSharingServicePickerToolbarItem(itemIdentifier: id)
            item.delegate = self
            item.label = "分享"
            item.toolTip = "分享"
            return item
        case .perlustraMore:
            let item = NSMenuToolbarItem(itemIdentifier: id)
            item.image = NSImage(systemSymbolName: "ellipsis.circle", accessibilityDescription: "更多")
            item.label = "更多"
            item.toolTip = "更多操作"
            item.showsIndicator = false
            let m = NSMenu()
            m.addItem(withTitle: "在 Finder 中显示", action: #selector(revealInFinder(_:)), keyEquivalent: "")
            m.addItem(withTitle: "用默认应用打开", action: #selector(openWithDefaultApp(_:)), keyEquivalent: "")
            m.addItem(withTitle: "拷贝路径", action: #selector(copyPath(_:)), keyEquivalent: "")
            m.addItem(.separator())
            m.addItem(withTitle: "显示文件夹侧栏", action: #selector(NSSplitViewController.toggleSidebar(_:)), keyEquivalent: "")
            m.addItem(withTitle: "显示简介", action: #selector(toggleInfoPanel(_:)), keyEquivalent: "")
            item.menu = m
            return item
        case .perlustraInfo:
            let item = NSToolbarItem(itemIdentifier: id)
            item.image = NSImage(systemSymbolName: "info.circle", accessibilityDescription: "简介")
            item.label = "简介"
            item.toolTip = "文件信息（⌘I）"
            item.action = #selector(toggleInfoPanel(_:))
            item.target = self
            return item
        case .perlustraAI:
            let item = NSToolbarItem(itemIdentifier: id)
            item.image = NSImage(systemSymbolName: "sparkles", accessibilityDescription: "AI 助手")
            item.label = "AI"
            item.toolTip = "AI 助手（⌘J）"
            item.action = #selector(toggleAIPanel(_:))
            item.target = self
            return item
        default:
            return nil
        }
    }

    func items(for pickerToolbarItem: NSSharingServicePickerToolbarItem) -> [Any] {
        model.file.map { [$0.url] } ?? []
    }

    @objc func navGroup(_ sender: NSToolbarItemGroup) {
        model.navigate(sender.selectedIndex == 0 ? -1 : 1)
    }

    // MARK: Actions (responder chain targets from the main menu)

    @objc func revealInFinder(_ sender: Any?) {
        guard let u = model.file?.url else { return }
        NSWorkspace.shared.activateFileViewerSelecting([u])
    }
    @objc func openWithDefaultApp(_ sender: Any?) {
        guard let u = model.file?.url else { return }
        NSWorkspace.shared.open(u)
    }
    @objc func copyPath(_ sender: Any?) {
        guard let u = model.file?.url else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(u.path, forType: .string)
        model.showNotice("已拷贝路径", style: .success, action: nil)
        let id = model.notice?.id
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { [weak self] in
            if self?.model.notice?.id == id { self?.model.notice = nil }
        }
    }
    @objc func toggleInfoPanel(_ sender: Any?) {
        inspectorItem.animator().isCollapsed.toggle()
    }
    @objc func toggleAIPanel(_ sender: Any?) {
        setAIPanel(open: aiItem.isCollapsed)
    }

    func setAIPanel(open: Bool) {
        guard aiItem.isCollapsed == open else { return }
        aiItem.animator().isCollapsed = !open
        if !AppEnvironment.isScripted { UserDefaults.standard.set(open, forKey: "aiPanelOpen") }
    }

    var isAIPanelOpen: Bool { !aiItem.isCollapsed }

    @objc func toggleFileSidebar(_ sender: Any?) {
        let collapsing = !sidebarItem.isCollapsed
        updateStripWidth(sidebarCollapsed: collapsing)
        sidebarItem.animator().isCollapsed = collapsing
    }
    @objc func previousFile(_ sender: Any?) { model.navigate(-1) }
    @objc func nextFile(_ sender: Any?) { model.navigate(1) }
    @objc func closeFile(_ sender: Any?) { closeTabAction(sender) }

    @objc func perlustraFormat(_ sender: NSMenuItem) {
        guard let target = model.renderer as? FormatCommandHandling, let command = sender.representedObject as? String else { return }
        target.performFormatCommand(command)
    }

    @objc func perlustraZoomIn(_ sender: Any?) { model.perform(.zoomIn) }
    @objc func perlustraZoomOut(_ sender: Any?) { model.perform(.zoomOut) }
    @objc func perlustraActualSize(_ sender: Any?) { model.perform(.actualSize) }
    @objc func perlustraZoomToFit(_ sender: Any?) { model.perform(.zoomToFit) }
    @objc func perlustraFind(_ sender: Any?) { model.perform(.find) }
    @objc func perlustraFindReplace(_ sender: Any?) { (model.renderer as? FormatCommandHandling)?.showReplace() }
    @objc func perlustraFindNext(_ sender: Any?) { model.perform(.findNext) }
    @objc func perlustraFindPrevious(_ sender: Any?) { model.perform(.findPrevious) }
    @objc func perlustraRotateLeft(_ sender: Any?) { model.perform(.rotateLeft) }
    @objc func perlustraRotateRight(_ sender: Any?) { model.perform(.rotateRight) }
    @objc func perlustraToggleSource(_ sender: Any?) { model.perform(.toggleSource) }
    @objc func perlustraToggleWrap(_ sender: Any?) { model.perform(.toggleWrap) }
    @objc func perlustraPlayPause(_ sender: Any?) { model.perform(.playPause) }
    @objc func perlustraSlideshow(_ sender: Any?) { model.perform(.slideshow) }
    @objc func perlustraSave(_ sender: Any?) { model.perform(.save) }
    @objc func perlustraSaveAs(_ sender: Any?) { model.perform(.saveAs) }
    @objc func perlustraExportCSV(_ sender: Any?) { model.perform(.exportCSV) }
    @objc func perlustraExportXLSX(_ sender: Any?) { model.perform(.exportXLSX) }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        let hasFile = model.file != nil
        switch item.action {
        case #selector(revealInFinder(_:)), #selector(openWithDefaultApp(_:)), #selector(copyPath(_:)):
            return hasFile
        case #selector(previousFile(_:)): return model.canGoBack
        case #selector(nextFile(_:)): return model.canGoForward
        case #selector(toggleInfoPanel(_:)):
            item.title = inspectorItem.isCollapsed ? "显示简介" : "隐藏简介"
            return true
        case #selector(perlustraFormat(_:)):
            guard let target = model.renderer as? FormatCommandHandling else { return false }
            if let command = item.representedObject as? String { item.state = target.isFormatCommandOn(command) ? .on : .off }
            return true
        case #selector(perlustraFindReplace(_:)): return model.renderer is FormatCommandHandling
        case #selector(toggleAIPanel(_:)):
            item.title = aiItem.isCollapsed ? "显示 AI 助手" : "隐藏 AI 助手"
            return true
        case #selector(toggleFileSidebar(_:)):
            item.title = sidebarItem.isCollapsed ? "显示文件夹侧栏" : "隐藏文件夹侧栏"
            return true
        case #selector(perlustraZoomIn(_:)): return model.supports(.zoomIn)
        case #selector(perlustraZoomOut(_:)): return model.supports(.zoomOut)
        case #selector(perlustraActualSize(_:)): return model.supports(.actualSize)
        case #selector(perlustraZoomToFit(_:)): return model.supports(.zoomToFit)
        case #selector(perlustraFind(_:)): return model.supports(.find)
        case #selector(perlustraFindNext(_:)): return model.supports(.findNext)
        case #selector(perlustraFindPrevious(_:)): return model.supports(.findPrevious)
        case #selector(perlustraRotateLeft(_:)): return model.supports(.rotateLeft)
        case #selector(perlustraRotateRight(_:)): return model.supports(.rotateRight)
        case #selector(perlustraToggleSource(_:)): return model.supports(.toggleSource)
        case #selector(perlustraToggleWrap(_:)): return model.supports(.toggleWrap)
        case #selector(perlustraPlayPause(_:)): return model.supports(.playPause)
        case #selector(perlustraSlideshow(_:)): return model.supports(.slideshow)
        case #selector(perlustraSave(_:)): return model.supports(.save)
        case #selector(perlustraSaveAs(_:)): return model.supports(.saveAs)
        case #selector(perlustraExportCSV(_:)): return model.supports(.exportCSV)
        case #selector(perlustraExportXLSX(_:)): return model.supports(.exportXLSX)
        default: return true
        }
    }
}

extension ViewerModel: AIDocument {}

extension ViewerWindowController: AIWorkspace {
    var aiDocument: AIDocument? { model.isReady ? model : nil }
    var aiBrowsingFolder: URL? { browser.dir }
    func aiOpen(_ url: URL) {
        if let existing = document(for: url) { select(existing) } else { addTab(url) }
    }
}
