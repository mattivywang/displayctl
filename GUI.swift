import Foundation
import AppKit

private final class GUIWindowController: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    private var window: NSWindow!
    private var displayPopup: NSPopUpButton!
    private var refreshButton: NSButton!
    private var currentLabel: NSTextField!
    private var segmented: NSSegmentedControl!
    private var tableView: NSTableView!
    private var showAllCheckbox: NSButton!
    private var applyButton: NSButton!
    private var quitButton: NSButton!
    private var statusLabel: NSTextField!

    private var displays: [DisplayInfo] = []
    private var displayIndex = 0
    private var section = 0
    private var modeRows: [ModeInfo] = []
    private var connection: CADisplayConnection?
    private var linkRows: [CADisplayModeEntry] = []
    private var showAllLink = false
    private var profileRows: [ProfileEntry] = []

    private var currentDisplay: DisplayInfo? {
        guard displayIndex >= 0, displayIndex < displays.count else { return nil }
        return displays[displayIndex]
    }

    override init() {
        super.init()
        buildWindow()
        reloadDisplays()
    }

    // MARK: - Window

    private func buildWindow() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 920, height: 600),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "displayctl — 显示控制"
        window.minSize = NSSize(width: 760, height: 460)
        window.isReleasedWhenClosed = false
        self.window = window

        displayPopup = NSPopUpButton(frame: .zero, pullsDown: false)
        displayPopup.target = self
        displayPopup.action = #selector(displayChanged)

        refreshButton = NSButton(title: "刷新", target: self, action: #selector(refreshAll))

        currentLabel = NSTextField(labelWithString: "")
        currentLabel.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        currentLabel.textColor = .secondaryLabelColor
        currentLabel.lineBreakMode = .byTruncatingTail

        segmented = NSSegmentedControl(
            labels: ["模式", "连接色彩", "ICC"],
            trackingMode: .selectOne,
            target: self,
            action: #selector(sectionChanged)
        )
        segmented.selectedSegment = 0

        tableView = NSTableView()
        tableView.usesAlternatingRowBackgroundColors = true
        tableView.allowsMultipleSelection = false
        tableView.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        tableView.dataSource = self
        tableView.delegate = self
        tableView.target = self
        tableView.doubleAction = #selector(doubleClicked)

        let scroll = NSScrollView()
        scroll.documentView = tableView
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder

        showAllCheckbox = NSButton(checkboxWithTitle: "显示全部连接模式", target: self, action: #selector(toggleAll))
        showAllCheckbox.state = .off
        showAllCheckbox.isHidden = true

        applyButton = NSButton(title: "应用", target: self, action: #selector(applyButtonClicked))
        applyButton.bezelStyle = .rounded
        applyButton.keyEquivalent = "\r"

        quitButton = NSButton(title: "退出", target: self, action: #selector(quitApp))
        quitButton.bezelStyle = .rounded

        statusLabel = NSTextField(labelWithString: "就绪")
        statusLabel.font = .systemFont(ofSize: 12)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.lineBreakMode = .byTruncatingTail

        let content = NSView()
        window.contentView = content

        let views: [NSView] = [displayPopup, refreshButton, currentLabel, segmented, scroll, showAllCheckbox, statusLabel, applyButton, quitButton]
        for view in views {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
        }

        NSLayoutConstraint.activate([
            displayPopup.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 12),
            displayPopup.topAnchor.constraint(equalTo: content.topAnchor, constant: 12),
            displayPopup.widthAnchor.constraint(greaterThanOrEqualToConstant: 300),

            refreshButton.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -12),
            refreshButton.centerYAnchor.constraint(equalTo: displayPopup.centerYAnchor),

            currentLabel.leadingAnchor.constraint(equalTo: displayPopup.leadingAnchor),
            currentLabel.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -12),
            currentLabel.topAnchor.constraint(equalTo: displayPopup.bottomAnchor, constant: 6),

            segmented.leadingAnchor.constraint(equalTo: displayPopup.leadingAnchor),
            segmented.topAnchor.constraint(equalTo: currentLabel.bottomAnchor, constant: 8),

            scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 12),
            scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -12),
            scroll.topAnchor.constraint(equalTo: segmented.bottomAnchor, constant: 8),
            scroll.bottomAnchor.constraint(equalTo: statusLabel.topAnchor, constant: -8),

            showAllCheckbox.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 12),
            showAllCheckbox.centerYAnchor.constraint(equalTo: applyButton.centerYAnchor),

            statusLabel.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 12),
            statusLabel.trailingAnchor.constraint(equalTo: applyButton.leadingAnchor, constant: -12),
            statusLabel.bottomAnchor.constraint(equalTo: showAllCheckbox.topAnchor, constant: -10),

            applyButton.trailingAnchor.constraint(equalTo: quitButton.leadingAnchor, constant: -8),
            applyButton.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -12),
            applyButton.widthAnchor.constraint(equalToConstant: 96),

            quitButton.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -12),
            quitButton.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -12),
            quitButton.widthAnchor.constraint(equalToConstant: 72)
        ])
    }

    func showWindow() {
        window.center()
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(tableView)
        NSApp.activate(ignoringOtherApps: true)
    }

    // MARK: - Data

    private func reloadDisplays() {
        let previous = currentDisplay?.id
        let fresh = loadDisplays()
        if fresh.isEmpty {
            displays = []
            displayPopup.removeAllItems()
            currentLabel.stringValue = "未发现在线显示器"
            modeRows = []
            linkRows = []
            profileRows = []
            tableView.reloadData()
            setStatus("错误: 未发现在线显示器", error: true)
            return
        }
        displays = fresh
        if let previous = previous, let i = displays.firstIndex(where: { $0.id == previous }) {
            displayIndex = i
        } else {
            let externals = displays.indices.filter { !displays[$0].isBuiltin }
            displayIndex = externals.count == 1 ? externals[0] : min(displayIndex, displays.count - 1)
        }
        displayPopup.removeAllItems()
        for (i, d) in displays.enumerated() {
            let hz = d.current.map { String(format: " %.0fHz", $0.refresh) } ?? ""
            let kind = d.isBuiltin ? "builtin" : "external"
            displayPopup.addItem(withTitle: "\(i + 1): \(d.name) (\(kind))\(hz)")
        }
        displayPopup.selectItem(at: displayIndex)
        reloadDisplay()
    }

    private func reloadDisplay() {
        guard let d = currentDisplay else { return }
        currentLabel.stringValue = "current: " + (d.current.map(modeString) ?? "?")
        modeRows = d.modes
        connection = try? loadCADisplayConnection(for: d)
        if let c = connection {
            linkRows = filteredCADisplayModes(c, all: showAllLink)
        } else {
            linkRows = []
        }
        profileRows = profiles(for: d)
        configureColumns()
        tableView.reloadData()
        selectCurrentRow()
    }

    private func configureColumns() {
        for column in tableView.tableColumns {
            tableView.removeTableColumn(column)
        }
        func add(_ id: String, _ title: String, _ width: CGFloat) {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
            column.title = title
            column.width = width
            column.minWidth = 44
            tableView.addTableColumn(column)
        }
        switch section {
        case 0:
            add("logical", "LOGICAL", 120)
            add("pixels", "PIXELS", 120)
            add("type", "TYPE", 70)
            add("hz", "HZ", 70)
            add("enc", "ENC", 64)
            add("mode", "MODE", 80)
        case 1:
            add("id", "MODE", 160)
            add("res", "RES", 100)
            add("hz", "HZ", 64)
            add("depth", "DEPTH", 60)
            add("enc", "ENC", 60)
            add("format", "FORMAT", 380)
        default:
            add("profile", "PROFILE", 820)
        }
    }

    private func selectCurrentRow() {
        tableView.deselectAll(nil)
        var target: Int?
        switch section {
        case 0:
            if let current = currentDisplay?.current?.ioModeID,
               let i = modeRows.firstIndex(where: { $0.ioModeID == current }) {
                target = i
            }
        case 1:
            if let current = connection?.currentID,
               let i = linkRows.firstIndex(where: { $0.id == current }) {
                target = i
            }
        default:
            if let i = profileRows.firstIndex(where: { $0.active }) {
                target = i
            }
        }
        if let row = target {
            tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            tableView.scrollRowToVisible(row)
        }
    }

    // MARK: - Table

    func numberOfRows(in tableView: NSTableView) -> Int {
        switch section {
        case 0: return modeRows.count
        case 1: return linkRows.count
        default: return profileRows.count + 1
        }
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let identifier = NSUserInterfaceItemIdentifier("cell")
        var field = tableView.makeView(withIdentifier: identifier, owner: self) as? NSTextField
        if field == nil {
            let created = NSTextField(labelWithString: "")
            created.identifier = identifier
            created.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
            created.lineBreakMode = .byTruncatingTail
            field = created
        }
        field?.stringValue = cellText(row: row, column: tableColumn?.identifier.rawValue ?? "")
        return field
    }

    private func cellText(row: Int, column: String) -> String {
        switch section {
        case 0:
            guard row < modeRows.count else { return "" }
            let m = modeRows[row]
            let isCurrent = m.ioModeID == currentDisplay?.current?.ioModeID
            switch column {
            case "logical": return (isCurrent ? "* " : "  ") + "\(m.width)x\(m.height)"
            case "pixels": return "\(m.pixelWidth)x\(m.pixelHeight)"
            case "type": return m.isHiDPI ? "HiDPI" : "LoDPI"
            case "hz": return m.refresh > 0 ? String(format: "%.2f", m.refresh) : "?"
            case "enc": return encodingShort(m.encoding)
            case "mode": return "\(m.ioModeID)"
            default: return ""
            }
        case 1:
            guard row < linkRows.count else { return "" }
            let m = linkRows[row]
            let isCurrent = m.id == connection?.currentID
            switch column {
            case "id": return (isCurrent ? "* " : "  ") + "\(m.id)"
            case "res": return "\(m.width)x\(m.height)"
            case "hz": return String(format: "%.2f", m.refresh)
            case "depth": return "\(m.depth)"
            case "enc": return m.isYCbCr ? "YCbCr" : "RGB"
            case "format": return m.description
            default: return ""
            }
        default:
            if row >= profileRows.count { return "(重置为出厂 profile)" }
            let p = profileRows[row]
            var s = ""
            if p.active { s += "[active] " }
            if p.custom { s += "[custom] " }
            s += p.id
            if let d = p.modeDescription, !d.isEmpty { s += " (\(d))" }
            s += "  \(p.url.path)"
            return s
        }
    }

    // MARK: - Actions

    @objc private func displayChanged() {
        let index = displayPopup.indexOfSelectedItem
        guard index >= 0, index < displays.count else { return }
        displayIndex = index
        reloadDisplay()
        setStatus("显示器: \(currentDisplay?.name ?? "?")")
    }

    @objc private func refreshAll() {
        reloadDisplays()
        setStatus("已刷新")
    }

    @objc private func sectionChanged() {
        section = max(0, segmented.selectedSegment)
        showAllCheckbox.isHidden = section != 1
        reloadDisplays()
        if currentDisplay != nil {
            setStatus(["模式", "连接色彩", "ICC"][min(section, 2)])
        }
    }

    @objc private func toggleAll() {
        showAllLink = showAllCheckbox.state == .on
        reloadDisplays()
        if currentDisplay != nil {
            setStatus(showAllLink ? "显示全部连接模式" : "仅显示当前分辨率/刷新率的连接模式")
        }
    }

    @objc private func doubleClicked() {
        applySelected()
    }

    @objc private func applyButtonClicked() {
        applySelected()
    }

    private func applySelected() {
        guard let d = currentDisplay else { return }
        let row = tableView.selectedRow
        guard row >= 0 else {
            setStatus("先在列表里选择一项", error: true)
            return
        }
        switch section {
        case 0:
            guard row < modeRows.count else { return }
            let m = modeRows[row]
            if d.current?.ioModeID == m.ioModeID {
                setStatus("已是当前模式: \(modeString(m))")
                return
            }
            showApplying("应用中: \(modeString(m))")
            do {
                let now = try applyDisplayMode(d, m)
                reloadDisplays()
                if currentDisplay != nil {
                    setStatus("已应用: " + (now.map(modeString) ?? modeString(m)))
                }
            } catch {
                setStatus("错误: \(error)", error: true)
            }
        case 1:
            guard let c = connection, row < linkRows.count else {
                setStatus("错误: 连接模式不可用", error: true)
                return
            }
            let target = linkRows[row]
            if target.id == c.currentID {
                setStatus("已是当前连接模式")
                return
            }
            showApplying("应用中: \(target.description)")
            do {
                let desc = try applyConnectionMode(c, target: target)
                reloadDisplays()
                guard currentDisplay != nil else { return }
                var message = "已应用连接模式: \(desc)"
                if let ctx = try? IOAVContext(display: d), let snapshot = try? ctx.snapshot() {
                    message += "  \(snapshot.summary)"
                }
                setStatus(message)
            } catch {
                setStatus("错误: \(error)", error: true)
            }
        default:
            do {
                if row >= profileRows.count {
                    showApplying("应用中: 重置为出厂 profile")
                    try setDisplayProfile(d, url: nil)
                    reloadDisplays()
                    guard currentDisplay != nil else { return }
                    setStatus("已重置为出厂 profile")
                } else {
                    let p = profileRows[row]
                    showApplying("应用中: \(p.url.lastPathComponent)")
                    try setDisplayProfile(d, url: p.url)
                    reloadDisplays()
                    guard currentDisplay != nil else { return }
                    setStatus("已应用 profile: \(p.id)")
                }
            } catch {
                setStatus("错误: \(error)", error: true)
            }
        }
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }

    private func showApplying(_ text: String) {
        setStatus(text)
        statusLabel.displayIfNeeded()
        window.contentView?.displayIfNeeded()
    }

    private func setStatus(_ text: String, error: Bool = false) {
        statusLabel.stringValue = text
        statusLabel.textColor = error ? .systemRed : .secondaryLabelColor
    }
}

private final class GUIAppDelegate: NSObject, NSApplicationDelegate {
    private var controller: GUIWindowController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let c = GUIWindowController()
        controller = c
        c.showWindow()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}

func cmdGUI(_ args: ArraySlice<String>) throws {
    guard args.isEmpty else { throw ToolError.message("gui takes no options; see --help") }
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let delegate = GUIAppDelegate()
    app.delegate = delegate
    app.run()
}
