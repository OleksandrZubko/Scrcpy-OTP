import Cocoa
import CoreGraphics
import Foundation

class DraggablePanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

class HudButton: NSButton {
    var onRightClick: ((NSEvent) -> Void)?
    override func rightMouseDown(with event: NSEvent) {
        onRightClick?(event)
    }
}

class SettingsWindowController: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    let window: NSWindow
    let onSaveCallback: () -> Void
    let runScript: ([String]) -> [String: Any]?

    var config: [String: Any] = [:]
    var accountNames: [String] = []
    var selectedName: String?

    let tableView = NSTableView()
    let activePopup = NSPopUpButton()
    let nameField = NSTextField()
    let hostField = NSTextField()
    let portField = NSTextField()
    let userField = NSTextField()
    let passField = NSSecureTextField()
    let senderField = NSTextField()
    let subjectField = NSTextField()
    let statusLabel = NSTextField(labelWithString: "")

    init(runScript: @escaping ([String]) -> [String: Any]?, onSave: @escaping () -> Void) {
        self.runScript = runScript
        self.onSaveCallback = onSave

        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 390),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "OTP Mailboxes Settings"
        window.center()
        window.isReleasedWhenClosed = false
        window.level = .floating

        super.init()
        buildUI()
        reloadFromDisk()
    }

    func buildUI() {
        let root = NSView(frame: window.contentView!.bounds)
        window.contentView = root

        // Left column: Account list
        let listLabel = NSTextField(labelWithString: "Mailboxes")
        listLabel.font = .boldSystemFont(ofSize: 13)
        listLabel.frame = NSRect(x: 16, y: 356, width: 170, height: 20)
        root.addSubview(listLabel)

        let scroll = NSScrollView(frame: NSRect(x: 16, y: 92, width: 175, height: 258))
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("name"))
        col.width = 160
        tableView.addTableColumn(col)
        tableView.headerView = nil
        tableView.dataSource = self
        tableView.delegate = self
        scroll.documentView = tableView
        root.addSubview(scroll)

        let addBtn = NSButton(title: "+ Add", target: self, action: #selector(onNewAccount))
        addBtn.bezelStyle = .rounded
        addBtn.frame = NSRect(x: 16, y: 56, width: 84, height: 28)
        root.addSubview(addBtn)

        let delBtn = NSButton(title: "Delete", target: self, action: #selector(onDeleteAccount))
        delBtn.bezelStyle = .rounded
        delBtn.frame = NSRect(x: 107, y: 56, width: 84, height: 28)
        root.addSubview(delBtn)

        // Active mode selector
        let modeLbl = NSTextField(labelWithString: "Watch mode:")
        modeLbl.font = .systemFont(ofSize: 11.5)
        modeLbl.frame = NSRect(x: 16, y: 24, width: 80, height: 20)
        root.addSubview(modeLbl)

        activePopup.frame = NSRect(x: 94, y: 20, width: 100, height: 26)
        activePopup.target = self
        activePopup.action = #selector(onActiveModeChanged)
        root.addSubview(activePopup)

        // Right column: Account details
        let rx: CGFloat = 210
        let lw: CGFloat = 95
        let fw: CGFloat = 235

        func addRow(_ label: String, _ field: NSTextField, y: CGFloat, placeholder: String = "") {
            let l = NSTextField(labelWithString: label)
            l.alignment = .right
            l.font = .systemFont(ofSize: 12)
            l.frame = NSRect(x: rx, y: y + 2, width: lw, height: 20)
            root.addSubview(l)

            field.frame = NSRect(x: rx + lw + 8, y: y, width: fw, height: 24)
            field.placeholderString = placeholder
            root.addSubview(field)
        }

        addRow("Account name:", nameField, y: 344, placeholder: "e.g. gmail, work")
        addRow("IMAP host:", hostField, y: 310, placeholder: "mail.adm.tools / imap.gmail.com")
        addRow("IMAP port:", portField, y: 276, placeholder: "993")
        addRow("Email / User:", userField, y: 242, placeholder: "user@domain.com")
        addRow("Password:", passField, y: 208, placeholder: "IMAP password / App password")

        // Quick preset buttons for host
        let p1 = NSButton(title: "adm.tools", target: self, action: #selector(presetAdm))
        p1.bezelStyle = .inline
        p1.font = .systemFont(ofSize: 11)
        p1.frame = NSRect(x: rx + lw + 8, y: 180, width: 72, height: 20)
        root.addSubview(p1)

        let p2 = NSButton(title: "Gmail", target: self, action: #selector(presetGmail))
        p2.bezelStyle = .inline
        p2.font = .systemFont(ofSize: 11)
        p2.frame = NSRect(x: rx + lw + 86, y: 180, width: 54, height: 20)
        root.addSubview(p2)

        let p3 = NSButton(title: "Outlook", target: self, action: #selector(presetOutlook))
        p3.bezelStyle = .inline
        p3.font = .systemFont(ofSize: 11)
        p3.frame = NSRect(x: rx + lw + 146, y: 180, width: 62, height: 20)
        root.addSubview(p3)

        // Divider + filter fields
        let sep = NSBox(frame: NSRect(x: rx, y: 166, width: lw + fw + 8, height: 1))
        sep.boxType = .separator
        root.addSubview(sep)

        addRow("Sender filter:", senderField, y: 132, placeholder: "noreply@gifted.fyi")
        addRow("Subject prefix:", subjectField, y: 98, placeholder: "Gifted Security Code:")

        statusLabel.frame = NSRect(x: rx, y: 60, width: lw + fw + 8, height: 26)
        statusLabel.font = .systemFont(ofSize: 11.5)
        statusLabel.textColor = .secondaryLabelColor
        root.addSubview(statusLabel)

        let testBtn = NSButton(title: "Test IMAP", target: self, action: #selector(onTest))
        testBtn.bezelStyle = .rounded
        testBtn.frame = NSRect(x: rx + 120, y: 18, width: 100, height: 30)
        root.addSubview(testBtn)

        let saveBtn = NSButton(title: "Save", target: self, action: #selector(onSave))
        saveBtn.bezelStyle = .rounded
        saveBtn.keyEquivalent = "\r"
        saveBtn.frame = NSRect(x: rx + 228, y: 18, width: 110, height: 30)
        root.addSubview(saveBtn)
    }

    func reloadFromDisk() {
        if let cfg = runScript(["--get-config"]) {
            config = cfg
        }
        let accounts = (config["accounts"] as? [String: Any]) ?? [:]
        accountNames = accounts.keys.sorted()
        senderField.stringValue = (config["sender_filter"] as? String) ?? "noreply@gifted.fyi"
        subjectField.stringValue = (config["subject_prefix"] as? String) ?? "Gifted Security Code:"

        rebuildActivePopup()
        tableView.reloadData()

        if let sel = selectedName, let idx = accountNames.firstIndex(of: sel) {
            tableView.selectRowIndexes(IndexSet(integer: idx), byExtendingSelection: false)
            loadAccountIntoForm(sel)
        } else if let first = accountNames.first {
            tableView.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
            loadAccountIntoForm(first)
        } else {
            clearForm()
        }
    }

    func rebuildActivePopup() {
        activePopup.removeAllItems()
        activePopup.addItem(withTitle: "Auto (all)")
        for name in accountNames {
            activePopup.addItem(withTitle: name)
        }
        let active = (config["active"] as? String) ?? "auto"
        if active == "auto" {
            activePopup.selectItem(at: 0)
        } else if let idx = accountNames.firstIndex(of: active) {
            activePopup.selectItem(at: idx + 1)
        }
    }

    func loadAccountIntoForm(_ name: String) {
        selectedName = name
        let accounts = (config["accounts"] as? [String: Any]) ?? [:]
        let acc = (accounts[name] as? [String: Any]) ?? [:]
        nameField.stringValue = name
        hostField.stringValue = (acc["imap_host"] as? String) ?? ""
        portField.stringValue = "\(acc["imap_port"] ?? 993)"
        userField.stringValue = (acc["username"] as? String) ?? ""
        passField.stringValue = (acc["password"] as? String) ?? ""
    }

    func clearForm() {
        selectedName = nil
        nameField.stringValue = ""
        hostField.stringValue = ""
        portField.stringValue = "993"
        userField.stringValue = ""
        passField.stringValue = ""
    }

    @objc func presetAdm() { hostField.stringValue = "mail.adm.tools"; portField.stringValue = "993" }
    @objc func presetGmail() { hostField.stringValue = "imap.gmail.com"; portField.stringValue = "993" }
    @objc func presetOutlook() { hostField.stringValue = "outlook.office365.com"; portField.stringValue = "993" }

    @objc func onNewAccount() {
        tableView.deselectAll(nil)
        clearForm()
        statusLabel.stringValue = "Fill in details and click Save."
        statusLabel.textColor = .secondaryLabelColor
        window.makeFirstResponder(nameField)
    }

    @objc func onDeleteAccount() {
        guard let sel = selectedName else { return }
        var accounts = (config["accounts"] as? [String: Any]) ?? [:]
        accounts.removeValue(forKey: sel)
        config["accounts"] = accounts
        if (config["active"] as? String) == sel {
            config["active"] = "auto"
        }
        persistConfig(message: "Deleted '\(sel)'.")
    }

    @objc func onActiveModeChanged() {
        let idx = activePopup.indexOfSelectedItem
        config["active"] = (idx <= 0) ? "auto" : accountNames[idx - 1]
        persistConfig(message: "Active mode updated.")
    }

    @objc func onTest() {
        let acc: [String: Any] = [
            "imap_host": hostField.stringValue.trimmingCharacters(in: .whitespaces),
            "imap_port": Int(portField.stringValue) ?? 993,
            "username": userField.stringValue.trimmingCharacters(in: .whitespaces),
            "password": passField.stringValue
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: acc),
              let jsonStr = String(data: data, encoding: .utf8) else { return }

        statusLabel.stringValue = "Testing IMAP connection..."
        statusLabel.textColor = .secondaryLabelColor
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let res = self?.runScript(["--test-imap-json", jsonStr])
            DispatchQueue.main.async {
                if (res?["ok"] as? Bool) == true {
                    let count = res?["messages"] as? Int ?? 0
                    self?.statusLabel.stringValue = "✓ Connected! (\(count) messages in INBOX)"
                    self?.statusLabel.textColor = NSColor.systemGreen
                } else {
                    let err = (res?["error"] as? String) ?? "Connection failed"
                    self?.statusLabel.stringValue = "✕ \(err)"
                    self?.statusLabel.textColor = NSColor.systemRed
                }
            }
        }
    }

    @objc func onSave() {
        let name = nameField.stringValue.trimmingCharacters(in: .whitespaces)
        let host = hostField.stringValue.trimmingCharacters(in: .whitespaces)
        let user = userField.stringValue.trimmingCharacters(in: .whitespaces)
        let pass = passField.stringValue
        let port = Int(portField.stringValue) ?? 993

        if name.isEmpty || host.isEmpty || user.isEmpty {
            statusLabel.stringValue = "✕ Name, IMAP host and Email are required."
            statusLabel.textColor = .systemRed
            return
        }

        var accounts = (config["accounts"] as? [String: Any]) ?? [:]
        if let old = selectedName, old != name {
            accounts.removeValue(forKey: old)
            if (config["active"] as? String) == old {
                config["active"] = name
            }
        }
        accounts[name] = [
            "imap_host": host,
            "imap_port": port,
            "username": user,
            "password": pass
        ]
        config["accounts"] = accounts
        config["sender_filter"] = senderField.stringValue.trimmingCharacters(in: .whitespaces)
        config["subject_prefix"] = subjectField.stringValue.trimmingCharacters(in: .whitespaces)
        selectedName = name
        persistConfig(message: "✓ Saved '\(name)'.")
    }

    func persistConfig(message: String) {
        guard let data = try? JSONSerialization.data(withJSONObject: config),
              let jsonStr = String(data: data, encoding: .utf8) else { return }
        _ = runScript(["--save-config-json", jsonStr])
        reloadFromDisk()
        statusLabel.stringValue = message
        statusLabel.textColor = .systemGreen
        onSaveCallback()
    }

    func show() {
        reloadFromDisk()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    // MARK: NSTableViewDataSource / Delegate
    func numberOfRows(in tableView: NSTableView) -> Int { accountNames.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let name = accountNames[row]
        let active = (config["active"] as? String) ?? "auto"
        let prefix = (active == name) ? "● " : (active == "auto" ? "◦ " : "  ")
        let tf = NSTextField(labelWithString: prefix + name)
        tf.font = .systemFont(ofSize: 12.5)
        return tf
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        let row = tableView.selectedRow
        if row >= 0 && row < accountNames.count {
            loadAccountIntoForm(accountNames[row])
        }
    }
}

class OtpHudController: NSObject {
    let panel: DraggablePanel
    let otpButton: HudButton
    let gearButton: NSButton
    let scriptPath: String
    let serial: String
    let watchPid: Int32
    var isBusy = false
    var isPolling = false
    let btnW: CGFloat = 148
    let btnH: CGFloat = 36

    var lastSeenKey: String?
    var pendingFreshCode: String?
    var settingsCtrl: SettingsWindowController?

    let idleBg = NSColor(calibratedRed: 0.14, green: 0.16, blue: 0.21, alpha: 0.94)
    let readyBg = NSColor(calibratedRed: 0.10, green: 0.58, blue: 0.30, alpha: 0.97)
    let okBg = NSColor(calibratedRed: 0.12, green: 0.50, blue: 0.78, alpha: 0.96)
    let errBg = NSColor(calibratedRed: 0.72, green: 0.16, blue: 0.22, alpha: 0.95)

    init(scriptPath: String, serial: String, watchPid: Int32) {
        self.scriptPath = scriptPath
        self.serial = serial
        self.watchPid = watchPid

        panel = DraggablePanel(
            contentRect: NSRect(x: 0, y: 0, width: btnW, height: btnH),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .floating
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isMovableByWindowBackground = false

        let container = NSView(frame: NSRect(x: 0, y: 0, width: btnW, height: btnH))
        container.wantsLayer = true
        container.layer?.cornerRadius = 18
        container.layer?.backgroundColor = idleBg.cgColor
        container.layer?.borderWidth = 1
        container.layer?.borderColor = NSColor(calibratedWhite: 1.0, alpha: 0.18).cgColor

        // Left part: OTP button
        otpButton = HudButton(frame: NSRect(x: 6, y: 2, width: btnW - 44, height: btnH - 4))
        otpButton.isBordered = false
        otpButton.bezelStyle = .regularSquare
        otpButton.toolTip = "Click: paste OTP | Turns green when a new OTP email arrives"
        container.addSubview(otpButton)

        // Thin vertical separator
        let sep = NSView(frame: NSRect(x: btnW - 36, y: 8, width: 1, height: btnH - 16))
        sep.wantsLayer = true
        sep.layer?.backgroundColor = NSColor(calibratedWhite: 1.0, alpha: 0.20).cgColor
        container.addSubview(sep)

        // Right part: Gear button (⚙)
        gearButton = NSButton(frame: NSRect(x: btnW - 34, y: 2, width: 30, height: btnH - 4))
        gearButton.isBordered = false
        gearButton.bezelStyle = .regularSquare
        gearButton.toolTip = "Mailbox accounts & settings"
        let gearAttrs: [NSAttributedString.Key: Any] = [
            .foregroundColor: NSColor(calibratedWhite: 0.90, alpha: 0.92),
            .font: NSFont.systemFont(ofSize: 15, weight: .medium)
        ]
        gearButton.attributedTitle = NSAttributedString(string: "⚙", attributes: gearAttrs)
        container.addSubview(gearButton)

        panel.contentView = container

        super.init()
        setTitle("⚡ OTP", color: .white)
        otpButton.target = self
        otpButton.action = #selector(onTap)
        otpButton.onRightClick = { [weak self] event in
            self?.showContextMenu(event: event)
        }
        gearButton.target = self
        gearButton.action = #selector(onOpenSettings)

        Timer.scheduledTimer(withTimeInterval: 0.15, repeats: true) { [weak self] _ in
            self?.syncWithScrcpy()
        }
        syncWithScrcpy()

        pollLatestOtp(isBaseline: true)
        Timer.scheduledTimer(withTimeInterval: 3.0, repeats: true) { [weak self] _ in
            self?.pollLatestOtp(isBaseline: false)
        }
    }

    @objc func onOpenSettings() {
        if settingsCtrl == nil {
            settingsCtrl = SettingsWindowController(
                runScript: { [weak self] args in self?.runScript(args) },
                onSave: { [weak self] in
                    self?.lastSeenKey = nil
                    self?.pendingFreshCode = nil
                    self?.pollLatestOtp(isBaseline: true)
                }
            )
        }
        settingsCtrl?.show()
    }

    func pollLatestOtp(isBaseline: Bool) {
        guard !isBusy && !isPolling else { return }
        if !isBaseline && !panel.isVisible { return }
        isPolling = true

        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self = self else { return }
            let obj = self.runScript(["--check-latest"])
            DispatchQueue.main.async {
                self.isPolling = false
                guard let obj = obj,
                      (obj["ok"] as? Bool) == true,
                      let key = obj["key"] as? String,
                      let code = obj["code"] as? String else {
                    return
                }
                if isBaseline || self.lastSeenKey == nil {
                    self.lastSeenKey = key
                    return
                }
                if key != self.lastSeenKey {
                    self.lastSeenKey = key
                    self.pendingFreshCode = code
                    if !self.isBusy {
                        self.setBg(self.readyBg)
                        self.setTitle("🟢 \(code)", color: .white)
                        NSSound(named: NSSound.Name("Pop"))?.play()
                    }
                }
            }
        }
    }

    func syncWithScrcpy() {
        if watchPid > 0 && kill(watchPid, 0) != 0 {
            NSApp.terminate(nil)
            return
        }

        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            panel.orderOut(nil)
            return
        }

        let myPid = ProcessInfo.processInfo.processIdentifier
        var scrcpyRect: CGRect?
        var scrcpyIdx = -1

        for (idx, win) in list.enumerated() {
            let pid = (win[kCGWindowOwnerPID as String] as? Int32) ?? 0
            let layer = (win[kCGWindowLayer as String] as? Int) ?? 0
            let alpha = (win[kCGWindowAlpha as String] as? Double) ?? 1.0
            if pid == watchPid && layer == 0 && alpha > 0.01 {
                if let boundsDict = win[kCGWindowBounds as String] as? [String: Any],
                   let rect = CGRect(dictionaryRepresentation: boundsDict as CFDictionary),
                   rect.width > 120 && rect.height > 120 {
                    scrcpyRect = rect
                    scrcpyIdx = idx
                    break
                }
            }
        }

        guard let sRect = scrcpyRect else {
            if panel.isVisible { panel.orderOut(nil) }
            return
        }

        let probeRect = CGRect(x: sRect.minX + 20, y: sRect.minY + 30, width: max(40, sRect.width - 40), height: 60)
        var covered = false
        for idx in 0..<scrcpyIdx {
            let win = list[idx]
            let pid = (win[kCGWindowOwnerPID as String] as? Int32) ?? 0
            let layer = (win[kCGWindowLayer as String] as? Int) ?? 0
            if pid == myPid || pid == watchPid || layer != 0 { continue }
            if let boundsDict = win[kCGWindowBounds as String] as? [String: Any],
               let otherRect = CGRect(dictionaryRepresentation: boundsDict as CFDictionary) {
                let inter = probeRect.intersection(otherRect)
                if !inter.isNull && (inter.width * inter.height) > (probeRect.width * probeRect.height * 0.6) {
                    covered = true
                    break
                }
            }
        }

        if covered {
            if panel.isVisible { panel.orderOut(nil) }
            return
        }

        let primaryH = NSScreen.screens.first?.frame.height ?? 900
        let cocoaTop = primaryH - sRect.minY

        let screenFrame = NSScreen.screens.first(where: { $0.frame.contains(NSPoint(x: sRect.midX, y: cocoaTop - 20)) })?.visibleFrame
            ?? NSScreen.main?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

        var targetX = sRect.maxX + 8
        if targetX + btnW > screenFrame.maxX {
            targetX = sRect.minX - btnW - 8
        }
        let targetY = cocoaTop - btnH - 28

        let newOrigin = NSPoint(x: round(targetX), y: round(targetY))
        if abs(panel.frame.origin.x - newOrigin.x) > 0.5 || abs(panel.frame.origin.y - newOrigin.y) > 0.5 {
            panel.setFrameOrigin(newOrigin)
        }
        if !panel.isVisible {
            panel.orderFrontRegardless()
        }
    }

    func setTitle(_ text: String, color: NSColor) {
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        let attrs: [NSAttributedString.Key: Any] = [
            .foregroundColor: color,
            .font: NSFont.systemFont(ofSize: 13, weight: .semibold),
            .paragraphStyle: style
        ]
        otpButton.attributedTitle = NSAttributedString(string: text, attributes: attrs)
    }

    func setBg(_ color: NSColor) {
        panel.contentView?.layer?.backgroundColor = color.cgColor
    }

    func runScript(_ extraArgs: [String]) -> [String: Any]? {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        proc.arguments = [scriptPath] + extraArgs
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:" + (env["PATH"] ?? "")
        proc.environment = env
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = pipe
        do {
            try proc.run()
            proc.waitUntilExit()
        } catch {
            return nil
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    func showContextMenu(event: NSEvent) {
        let menu = NSMenu(title: "Mailboxes")
        if let res = runScript(["--list-accounts"]),
           let accounts = res["accounts"] as? [String] {
            let active = res["active"] as? String ?? "auto"

            let autoItem = NSMenuItem(title: "Auto (all mailboxes)", action: #selector(onSelectAccount(_:)), keyEquivalent: "")
            autoItem.target = self
            autoItem.representedObject = "auto"
            autoItem.state = (active == "auto") ? .on : .off
            menu.addItem(autoItem)

            for acc in accounts {
                let item = NSMenuItem(title: acc, action: #selector(onSelectAccount(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = acc
                item.state = (acc == active) ? .on : .off
                menu.addItem(item)
            }
            menu.addItem(NSMenuItem.separator())
        }
        let settingsItem = NSMenuItem(title: "⚙ Settings...", action: #selector(onOpenSettings), keyEquivalent: "")
        settingsItem.target = self
        menu.addItem(settingsItem)

        let quitItem = NSMenuItem(title: "Hide button", action: #selector(onQuit), keyEquivalent: "")
        quitItem.target = self
        menu.addItem(quitItem)

        NSMenu.popUpContextMenu(menu, with: event, for: otpButton)
    }

    @objc func onSelectAccount(_ sender: NSMenuItem) {
        guard let acc = sender.representedObject as? String else { return }
        _ = runScript(["--set-active", acc])
        lastSeenKey = nil
        pendingFreshCode = nil
        pollLatestOtp(isBaseline: true)
        flash(text: "✉ \(acc.prefix(8))", bg: okBg)
    }

    @objc func onQuit() {
        NSApp.terminate(nil)
    }

    @objc func onTap() {
        guard !isBusy else { return }
        isBusy = true
        let cachedCode = pendingFreshCode
        pendingFreshCode = nil
        setTitle("⏳ ...", color: .white)

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            var args: [String] = []
            if !self.serial.isEmpty {
                args.append(contentsOf: ["--serial", self.serial])
            }
            if let code = cachedCode {
                args.append(contentsOf: ["--paste-code", code])
            }
            let obj = self.runScript(args)
            let ok = (obj?["ok"] as? Bool) ?? false
            let code = (obj?["code"] as? String) ?? ""
            if let key = obj?["key"] as? String {
                DispatchQueue.main.async { self.lastSeenKey = key }
            }

            DispatchQueue.main.async {
                if ok && !code.isEmpty {
                    self.flash(text: "✓ \(code)", bg: self.okBg)
                } else {
                    self.flash(text: "✕ No OTP", bg: self.errBg)
                }
            }
        }
    }

    func flash(text: String, bg: NSColor) {
        setBg(bg)
        setTitle(text, color: .white)
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
            guard let self = self else { return }
            self.isBusy = false
            if let fresh = self.pendingFreshCode {
                self.setBg(self.readyBg)
                self.setTitle("🟢 \(fresh)", color: .white)
            } else {
                self.setBg(self.idleBg)
                self.setTitle("⚡ OTP", color: .white)
            }
        }
    }
}

let args = CommandLine.arguments
var scriptPath = ""
var serial = ""
var watchPid: Int32 = 0
var i = 1
while i < args.count {
    switch args[i] {
    case "--script":
        if i + 1 < args.count { scriptPath = args[i + 1]; i += 1 }
    case "--serial":
        if i + 1 < args.count { serial = args[i + 1]; i += 1 }
    case "--watch-pid":
        if i + 1 < args.count { watchPid = Int32(args[i + 1]) ?? 0; i += 1 }
    default:
        break
    }
    i += 1
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let hud = OtpHudController(scriptPath: scriptPath, serial: serial, watchPid: watchPid)
_ = hud
app.run()
