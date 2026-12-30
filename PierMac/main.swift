import AppKit

final class MacAppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var mainWindow: NSWindow?
    private var splitVC: MacMainSplitViewController?
    private let fontSubmenu = NSMenu(title: "界面字体")
    private let widthSubmenu = NSMenu(title: "会话宽度")

    func applicationDidFinishLaunching(_ notification: Notification) {
        MacTheme.applyAppearance(NodeStore.shared.appearanceMode)
        buildMenuBar()

        let split = MacMainSplitViewController()
        self.splitVC = split

        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1320, height: 840),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        win.title = "Pier"
        win.titleVisibility = .hidden
        win.titlebarAppearsTransparent = true
        win.backgroundColor = MacTheme.sidebarFill
        win.minSize = NSSize(width: 480, height: 420)
        win.contentViewController = split
        win.setContentSize(NSSize(width: 1240, height: 820))
        win.setFrameAutosaveName("PierMacMainWindowV5")
        if !win.setFrameUsingName("PierMacMainWindowV5") {
            win.center()
        }
        win.makeKeyAndOrderFront(nil)
        self.mainWindow = win

        Task {
            let authed = await MacLocalBootstrapAuth.bootstrapIfPossible(force: false)
            if !authed && NodeStore.shared.activeToken == nil {
                await MainActor.run { [weak self] in
                    self?.splitVC?.presentSettingsSheet()
                }
            }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            mainWindow?.makeKeyAndOrderFront(nil)
        }
        return true
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard let url = urls.first else { return }
        if url.host?.lowercased() == "preview",
           let comps = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            if let sid = comps.queryItems?.first(where: { $0.name == "session" })?.value, !sid.isEmpty {
                splitVC?.sidebarVC.selectSessionById(sid)
            }
            if let pathVal = comps.queryItems?.first(where: { $0.name == "path" })?.value, !pathVal.isEmpty {
                let frag = comps.queryItems?.first(where: { $0.name == "fragment" })?.value ?? url.fragment ?? ""
                NotificationCenter.default.post(
                    name: .pierOpenFileLinkRequested,
                    object: nil,
                    userInfo: ["url": pathVal, "path": pathVal, "fragment": frag]
                )
            }
            return
        }
        let full = url.absoluteString
        guard let range = full.range(of: "invite=") else { return }
        let tail = String(full[range.upperBound...])
        let invite = tail.components(separatedBy: "&").first ?? tail
        Task {
            if let token = try? await PierAPIClient.shared.redeemInvite(invite) {
                await MainActor.run {
                    NodeStore.shared.setToken(token)
                }
            }
        }
    }

    // MARK: - Native Menu Bar (Full Edit Commands + Keyboard Shortcuts)

    private func buildMenuBar() {
        let mainMenu = NSMenu()

        // 1. App Menu
        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)
        let appMenu = NSMenu()
        appMenuItem.submenu = appMenu
        appMenu.addItem(withTitle: "关于 Pier", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        let prefsItem = NSMenuItem(title: "设置…", action: #selector(menuOpenSettings), keyEquivalent: ",")
        prefsItem.target = self
        appMenu.addItem(prefsItem)
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "隐藏 Pier", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let hideOthers = NSMenuItem(title: "隐藏其他", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(hideOthers)
        appMenu.addItem(withTitle: "全部显示", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "退出 Pier", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        // 2. File Menu
        let fileMenuItem = NSMenuItem()
        mainMenu.addItem(fileMenuItem)
        let fileMenu = NSMenu(title: "文件")
        fileMenuItem.submenu = fileMenu
        let newSess = NSMenuItem(title: "新建会话…", action: #selector(menuNewSession), keyEquivalent: "n")
        newSess.target = self
        fileMenu.addItem(newSess)
        fileMenu.addItem(withTitle: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")

        // 3. Edit Menu (Crucial so ⌘C / ⌘V / ⌘X / ⌘A / ⌘Z work natively in every NSTextView & NSTextField!)
        let editMenuItem = NSMenuItem()
        mainMenu.addItem(editMenuItem)
        let editMenu = NSMenu(title: "编辑")
        editMenuItem.submenu = editMenu
        editMenu.addItem(withTitle: "撤销", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = NSMenuItem(title: "重做", action: Selector(("redo:")), keyEquivalent: "Z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(redo)
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "复制", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")

        // 4. View Menu
        let viewMenuItem = NSMenuItem()
        mainMenu.addItem(viewMenuItem)
        let viewMenu = NSMenu(title: "视图")
        viewMenuItem.submenu = viewMenu
        let refreshItem = NSMenuItem(title: "刷新会话", action: #selector(menuRefresh), keyEquivalent: "r")
        refreshItem.target = self
        viewMenu.addItem(refreshItem)
        let findItem = NSMenuItem(title: "搜索会话…", action: #selector(menuFocusSearch), keyEquivalent: "f")
        findItem.target = self
        viewMenu.addItem(findItem)
        let pinItem = NSMenuItem(title: "置顶 / 取消置顶当前会话", action: #selector(menuTogglePin), keyEquivalent: "p")
        pinItem.keyEquivalentModifierMask = [.command, .shift]
        pinItem.target = self
        viewMenu.addItem(pinItem)
        let agyItem = NSMenuItem(title: "切换 Agy 面板", action: #selector(menuToggleAgy), keyEquivalent: "]")
        agyItem.keyEquivalentModifierMask = [.command, .shift]
        agyItem.target = self
        viewMenu.addItem(agyItem)

        viewMenu.addItem(.separator())
        let zoomInItem = NSMenuItem(title: "增大字号", action: #selector(menuZoomIn), keyEquivalent: "=")
        zoomInItem.target = self
        viewMenu.addItem(zoomInItem)
        let zoomOutItem = NSMenuItem(title: "减小字号", action: #selector(menuZoomOut), keyEquivalent: "-")
        zoomOutItem.target = self
        viewMenu.addItem(zoomOutItem)
        let zoomResetItem = NSMenuItem(title: "默认字号", action: #selector(menuZoomReset), keyEquivalent: "0")
        zoomResetItem.target = self
        viewMenu.addItem(zoomResetItem)

        fontSubmenu.delegate = self
        let fontParentItem = NSMenuItem(title: "界面字体", action: nil, keyEquivalent: "")
        fontParentItem.submenu = fontSubmenu
        viewMenu.addItem(fontParentItem)

        widthSubmenu.delegate = self
        let widthParentItem = NSMenuItem(title: "会话宽度", action: nil, keyEquivalent: "")
        widthParentItem.submenu = widthSubmenu
        viewMenu.addItem(widthParentItem)

        // 5. Window Menu
        let windowMenuItem = NSMenuItem()
        mainMenu.addItem(windowMenuItem)
        let windowMenu = NSMenu(title: "窗口")
        windowMenuItem.submenu = windowMenu
        windowMenu.addItem(withTitle: "最小化", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenu.addItem(withTitle: "缩放", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")

        NSApp.mainMenu = mainMenu
        NSApp.windowsMenu = windowMenu
    }

    @objc private func menuOpenSettings() { splitVC?.presentSettingsSheet() }
    @objc private func menuNewSession() { splitVC?.presentNewSessionSheet() }
    @objc private func menuRefresh() { splitVC?.refreshAll() }
    @objc private func menuFocusSearch() { splitVC?.focusSearch() }
    @objc private func menuTogglePin() { splitVC?.togglePinCurrentSession() }
    @objc private func menuToggleAgy() { splitVC?.toggleAgyPanel() }
    @objc private func menuZoomIn() { MacTypography.stepZoom(delta: 0.5) }
    @objc private func menuZoomOut() { MacTypography.stepZoom(delta: -0.5) }
    @objc private func menuZoomReset() { MacTypography.resetTypography(keepFamily: true) }

    func menuNeedsUpdate(_ menu: NSMenu) {
        if menu === widthSubmenu {
            menu.removeAllItems()
            for preset in MacChatWidthPreset.allCases {
                let item = NSMenuItem(title: preset.displayName, action: #selector(menuSelectWidthPreset(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = preset.rawValue
                item.state = (MacTheme.widthPreset == preset) ? .on : .off
                menu.addItem(item)
            }
            return
        }
        guard menu === fontSubmenu else { return }
        menu.removeAllItems()
        let cur = MacTypography.customFontFamily

        let sysItem = NSMenuItem(title: "系统默认 (SF Pro / 苹方)", action: #selector(menuSelectFontFamily(_:)), keyEquivalent: "")
        sysItem.target = self
        sysItem.representedObject = ""
        sysItem.state = cur.isEmpty ? .on : .off
        menu.addItem(sysItem)

        let groups = MacTypography.curatedAndAllFontFamilies()
        if !groups.recommended.isEmpty {
            menu.addItem(.separator())
            for fam in groups.recommended {
                let fi = NSMenuItem(title: fam, action: #selector(menuSelectFontFamily(_:)), keyEquivalent: "")
                fi.target = self
                fi.representedObject = fam
                fi.state = (cur == fam) ? .on : .off
                menu.addItem(fi)
            }
        }
        menu.addItem(.separator())
        let moreItem = NSMenuItem(title: "更多字体与字号设置…", action: #selector(menuOpenSettings), keyEquivalent: "")
        moreItem.target = self
        menu.addItem(moreItem)
    }

    @objc private func menuSelectFontFamily(_ sender: NSMenuItem) {
        let fam = (sender.representedObject as? String) ?? ""
        MacTypography.customFontFamily = fam
    }

    @objc private func menuSelectWidthPreset(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let preset = MacChatWidthPreset(rawValue: raw) else { return }
        MacTheme.widthPreset = preset
    }
}

let app = NSApplication.shared
let delegate = MacAppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
