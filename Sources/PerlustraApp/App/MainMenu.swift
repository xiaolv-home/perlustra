import AppKit

/// Builds the Chinese main menu. Viewer actions travel the responder chain to the
/// key ViewerWindowController; app-level actions target the delegate.
@MainActor
enum MainMenu {
    static func build(delegate: AppDelegate) -> NSMenu {
        let main = NSMenu()

        // App
        let app = submenu(main, "Perlustra")
        add(app, "关于 Perlustra", #selector(AppDelegate.showAbout(_:)), target: delegate)
        app.addItem(.separator())
        add(app, "设置…", #selector(AppDelegate.showSettings(_:)), ",", target: delegate)
        app.addItem(.separator())
        let services = NSMenu()
        let si = app.addItem(withTitle: "服务", action: nil, keyEquivalent: "")
        si.submenu = services
        NSApp.servicesMenu = services
        app.addItem(.separator())
        add(app, "隐藏 Perlustra", #selector(NSApplication.hide(_:)), "h")
        add(app, "隐藏其他", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option])
        add(app, "全部显示", #selector(NSApplication.unhideAllApplications(_:)))
        app.addItem(.separator())
        add(app, "退出 Perlustra", #selector(NSApplication.terminate(_:)), "q")

        // File
        let file = submenu(main, "文件")
        add(file, "打开…", #selector(AppDelegate.showOpenPanel(_:)), "o", target: delegate)
        let recentItem = file.addItem(withTitle: "打开最近使用", action: nil, keyEquivalent: "")
        let recent = NSMenu(title: "打开最近使用")
        recent.identifier = NSUserInterfaceItemIdentifier("recent")
        recent.delegate = delegate
        recentItem.submenu = recent
        add(file, "新建 Markdown 文档", #selector(AppDelegate.newMarkdownDocument(_:)), "n", target: delegate)
        add(file, "从模版新建…", #selector(AppDelegate.showTemplates(_:)), "n", [.command, .option], target: delegate)
        add(file, "新建窗口", #selector(AppDelegate.newViewerWindow(_:)), "n", [.command, .shift], target: delegate)
        add(file, "新建标签页", #selector(NSResponder.newWindowForTab(_:)), "t")
        file.addItem(.separator())
        add(file, "关闭标签页", #selector(ViewerWindowController.closeTabAction(_:)), "w")
        add(file, "关闭窗口", #selector(NSWindow.performClose(_:)), "w", [.command, .shift])
        add(file, "保存", #selector(ViewerWindowController.perlustraSave(_:)), "s")
        add(file, "另存为…", #selector(ViewerWindowController.perlustraSaveAs(_:)), "s", [.command, .shift])
        add(file, "导出当前视图为 CSV…", #selector(ViewerWindowController.perlustraExportCSV(_:)))
        add(file, "导出当前视图为 Excel…", #selector(ViewerWindowController.perlustraExportXLSX(_:)))
        file.addItem(.separator())
        add(file, "在 Finder 中显示", #selector(ViewerWindowController.revealInFinder(_:)), "r", [.command, .shift])
        add(file, "用默认应用打开", #selector(ViewerWindowController.openWithDefaultApp(_:)), "o", [.command, .shift])
        add(file, "拷贝路径", #selector(ViewerWindowController.copyPath(_:)), "c", [.command, .option])
        add(file, "显示简介", #selector(ViewerWindowController.toggleInfoPanel(_:)), "i")

        // Edit
        let edit = submenu(main, "编辑")
        add(edit, "撤销", Selector(("undo:")), "z")
        add(edit, "重做", Selector(("redo:")), "z", [.command, .shift])
        edit.addItem(.separator())
        add(edit, "剪切", #selector(NSText.cut(_:)), "x")
        add(edit, "拷贝", #selector(NSText.copy(_:)), "c")
        add(edit, "粘贴", #selector(NSText.paste(_:)), "v")
        add(edit, "删除", #selector(NSText.delete(_:)))
        add(edit, "全选", #selector(NSText.selectAll(_:)), "a")
        edit.addItem(.separator())
        add(edit, "查找…", #selector(ViewerWindowController.perlustraFind(_:)), "f")
        add(edit, "查找并替换…", #selector(ViewerWindowController.perlustraFindReplace(_:)), "f", [.command, .option])
        add(edit, "查找下一个", #selector(ViewerWindowController.perlustraFindNext(_:)), "g")
        add(edit, "查找上一个", #selector(ViewerWindowController.perlustraFindPrevious(_:)), "g", [.command, .shift])

        // View
        let view = submenu(main, "显示")
        add(view, "放大", #selector(ViewerWindowController.perlustraZoomIn(_:)), "=")
        add(view, "缩小", #selector(ViewerWindowController.perlustraZoomOut(_:)), "-")
        add(view, "实际大小", #selector(ViewerWindowController.perlustraActualSize(_:)), "0")
        add(view, "适应窗口", #selector(ViewerWindowController.perlustraZoomToFit(_:)), "9")
        view.addItem(.separator())
        add(view, "向左旋转", #selector(ViewerWindowController.perlustraRotateLeft(_:)), "l")
        add(view, "向右旋转", #selector(ViewerWindowController.perlustraRotateRight(_:)), "r")
        view.addItem(.separator())
        add(view, "切换源码 / 渲染", #selector(ViewerWindowController.perlustraToggleSource(_:)), "u")
        add(view, "自动换行", #selector(ViewerWindowController.perlustraToggleWrap(_:)), "l", [.command, .option])
        add(view, "播放 / 暂停", #selector(ViewerWindowController.perlustraPlayPause(_:)), "p", [.command, .shift])
        add(view, "全屏放映", #selector(ViewerWindowController.perlustraSlideshow(_:)), "p", [.command, .option])
        view.addItem(.separator())
        add(view, "显示文件夹侧栏", #selector(ViewerWindowController.toggleFileSidebar(_:)), "s", [.command, .control])
        add(view, "显示 AI 助手", #selector(ViewerWindowController.toggleAIPanel(_:)), "j")
        add(view, "进入全屏幕", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control])
        view.addItem(.separator())
        let looksItem = view.addItem(withTitle: "外观", action: nil, keyEquivalent: "")
        let looks = NSMenu(title: "外观")
        looks.identifier = NSUserInterfaceItemIdentifier("appearance")
        looks.delegate = delegate
        looksItem.submenu = looks

        // Format (Typora's commands and shortcuts, for the Markdown writer)
        let fmt = submenu(main, "格式")
        for i in 1...6 { format(fmt, "标题 \(i)", "h\(i)", "\(i)") }
        format(fmt, "正文（⌘0）", "paragraph")
        fmt.addItem(.separator())
        format(fmt, "加粗", "bold", "b")
        format(fmt, "斜体（⌘I）", "italic")
        format(fmt, "下划线（⌘U）", "underline")
        format(fmt, "删除线", "strike", "`", [.control, .shift])
        format(fmt, "高亮", "highlight", "h", [.command, .shift])
        format(fmt, "行内代码", "inlineCode", "`", [.control])
        format(fmt, "链接", "link", "k")
        format(fmt, "图片", "image", "i", [.command, .control])
        fmt.addItem(.separator())
        format(fmt, "代码块", "codeBlock", "c", [.command, .option])
        format(fmt, "公式块", "mathBlock", "b", [.command, .option])
        format(fmt, "引用", "quote", "q", [.command, .option])
        format(fmt, "有序列表", "orderedList", "o", [.command, .option])
        format(fmt, "无序列表", "bulletList", "u", [.command, .option])
        format(fmt, "任务列表", "taskList", "x", [.command, .option])
        format(fmt, "插入表格…", "table", "t", [.command, .option])
        format(fmt, "分割线", "rule", "-", [.command, .option])
        format(fmt, "增加缩进", "indent", "]")
        format(fmt, "减少缩进", "outdent", "[")
        format(fmt, "清除格式（⌘\\）", "clearFormat")
        format(fmt, "上移段落", "moveUp", String(UnicodeScalar(NSUpArrowFunctionKey)!), [.command, .control])
        format(fmt, "下移段落", "moveDown", String(UnicodeScalar(NSDownArrowFunctionKey)!), [.command, .control])
        fmt.addItem(.separator())
        format(fmt, "大纲", "outline", "1", [.command, .control])
        format(fmt, "文档 / 源码（⌘/）", "source")
        format(fmt, "专注模式", "focus", String(UnicodeScalar(NSF8FunctionKey)!), [])
        format(fmt, "打字机模式", "typewriter", String(UnicodeScalar(NSF9FunctionKey)!), [])

        // Go
        let go = submenu(main, "前往")
        add(go, "下一个标签页", #selector(ViewerWindowController.nextTab(_:)), "]", [.command, .shift])
        add(go, "上一个标签页", #selector(ViewerWindowController.previousTab(_:)), "[", [.command, .shift])
        go.addItem(.separator())
        add(go, "上一个文件", #selector(ViewerWindowController.previousFile(_:)), "[")
        add(go, "下一个文件", #selector(ViewerWindowController.nextFile(_:)), "]")

        // Window
        let win = submenu(main, "窗口")
        add(win, "最小化", #selector(NSWindow.performMiniaturize(_:)), "m")
        add(win, "缩放", #selector(NSWindow.performZoom(_:)))
        win.addItem(.separator())
        add(win, "前置全部窗口", #selector(NSApplication.arrangeInFront(_:)))
        NSApp.windowsMenu = win

        // Help
        let help = submenu(main, "帮助")
        add(help, "键盘快捷键", #selector(AppDelegate.showShortcuts(_:)), "/", target: delegate)
        NSApp.helpMenu = help
        return main
    }

    @discardableResult
    private static func submenu(_ main: NSMenu, _ title: String) -> NSMenu {
        let item = main.addItem(withTitle: title, action: nil, keyEquivalent: "")
        let m = NSMenu(title: title)
        item.submenu = m
        return m
    }

    /// A 格式 item: the command name rides along; it is enabled only for Markdown, so its keys
    /// fall through to other menus elsewhere (⌘[ / ⌘] still switch files there).
    private static func format(
        _ menu: NSMenu, _ title: String, _ command: String, _ key: String = "",
        _ mods: NSEvent.ModifierFlags = [.command]
    ) {
        let item = add(menu, title, #selector(ViewerWindowController.perlustraFormat(_:)), key, mods)
        item.representedObject = command
    }

    @discardableResult
    private static func add(
        _ menu: NSMenu, _ title: String, _ action: Selector, _ key: String = "",
        _ mods: NSEvent.ModifierFlags = [.command], target: AnyObject? = nil
    ) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = key.isEmpty ? [] : mods
        item.target = target
        menu.addItem(item)
        return item
    }
}
