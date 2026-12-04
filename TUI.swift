import Foundation
import Darwin

private enum TUISection: Int, CaseIterable {
    case modes, link, profile

    var title: String {
        switch self {
        case .modes: return "模式"
        case .link: return "连接色彩"
        case .profile: return "ICC"
        }
    }
}

private enum TUIKey {
    case up, down, left, right, tab, enter, quit, toggleAll, refresh, unknown
}

private var gSavedTermios: termios?
private var gRawModeInstalled = false

private func tuiWrite(_ s: String) {
    FileHandle.standardOutput.write(s.data(using: .utf8)!)
}

private func exitFromSignal() -> Never {
    if gRawModeInstalled, let saved = gSavedTermios {
        var copy = saved
        tcsetattr(STDIN_FILENO, TCSAFLUSH, &copy)
    }
    let seq = "\u{1B}[?25h\u{1B}[?1049l"
    seq.withCString { _ = write(STDOUT_FILENO, $0, strlen($0)) }
    _exit(1)
}

private func installTUISignalHandlers() {
    for sig in [SIGTERM, SIGHUP, SIGINT] {
        signal(sig) { _ in exitFromSignal() }
    }
}

private func enterTUIRawMode() throws {
    guard isatty(STDIN_FILENO) != 0 else {
        throw ToolError.message("ui requires an interactive terminal (stdin is not a tty)")
    }
    var t = termios()
    guard tcgetattr(STDIN_FILENO, &t) == 0 else { throw ToolError.message("tcgetattr failed") }
    gSavedTermios = t
    t.c_lflag &= ~tcflag_t(ICANON | ECHO | ISIG)
    t.c_iflag &= ~tcflag_t(IXON | ICRNL)
    t.c_cc.16 = 1 // VMIN
    t.c_cc.17 = 0 // VTIME
    guard tcsetattr(STDIN_FILENO, TCSAFLUSH, &t) == 0 else { throw ToolError.message("tcsetattr failed") }
    gRawModeInstalled = true
    installTUISignalHandlers()
    tuiWrite("\u{1B}[?1049h\u{1B}[?25l")
}

private func leaveTUIRawMode() {
    tuiWrite("\u{1B}[?25h\u{1B}[?1049l")
    if gRawModeInstalled, let saved = gSavedTermios {
        var copy = saved
        tcsetattr(STDIN_FILENO, TCSAFLUSH, &copy)
    }
    gRawModeInstalled = false
}

private func readTUIKey() -> TUIKey {
    var b: UInt8 = 0
    let n = read(STDIN_FILENO, &b, 1)
    if n <= 0 { return .quit }
    switch b {
    case 0x03, 0x04: return .quit
    case 0x0D, 0x0A: return .enter
    case 0x09: return .tab
    case 0x1B:
        var seq = [UInt8](repeating: 0, count: 2)
        var pfd = pollfd(fd: STDIN_FILENO, events: Int16(POLLIN), revents: 0)
        guard poll(&pfd, 1, 40) > 0 else { return .unknown }
        let n2 = seq.withUnsafeMutableBytes { read(STDIN_FILENO, $0.baseAddress, 2) }
        if n2 == 2, seq[0] == 0x5B {
            switch seq[1] {
            case 0x41: return .up
            case 0x42: return .down
            case 0x43: return .right
            case 0x44: return .left
            default: return .unknown
            }
        }
        return .unknown
    case 0x6B: return .up
    case 0x6A: return .down
    case 0x68: return .left
    case 0x6C: return .right
    case 0x61: return .toggleAll
    case 0x72: return .refresh
    case 0x71: return .quit
    default: return .unknown
    }
}

private func terminalSize() -> (rows: Int, cols: Int) {
    var ws = winsize()
    if ioctl(STDOUT_FILENO, UInt(TIOCGWINSZ), &ws) == 0, ws.ws_row > 0, ws.ws_col > 0 {
        return (Int(ws.ws_row), Int(ws.ws_col))
    }
    return (24, 80)
}

private func tuiClip(_ s: String, _ width: Int) -> String {
    guard width > 0 else { return "" }
    return s.count <= width ? s : String(s.prefix(width))
}

private func boldText(_ s: String) -> String { "\u{1B}[1m\(s)\u{1B}[0m" }
private func dimText(_ s: String) -> String { "\u{1B}[2m\(s)\u{1B}[0m" }
private func reverseText(_ s: String) -> String { "\u{1B}[7m\(s)\u{1B}[0m" }
private func redText(_ s: String) -> String { "\u{1B}[31m\(s)\u{1B}[0m" }

private final class TUI {
    private var displays: [DisplayInfo]
    private var displayIndex = 0
    private var section: TUISection = .modes
    private var cursors: [Int: Int] = [:]
    private var modeRows: [ModeInfo] = []
    private var connection: CADisplayConnection?
    private var linkRows: [CADisplayModeEntry] = []
    private var showAllLink = false
    private var profileRows: [ProfileEntry] = []
    private var status = "就绪"

    init() throws {
        let list = loadDisplays()
        guard !list.isEmpty else { throw ToolError.message("no online displays found") }
        displays = list
        let externals = list.indices.filter { !list[$0].isBuiltin }
        displayIndex = externals.count == 1 ? externals[0] : 0
        reloadData()
    }

    private var currentDisplay: DisplayInfo { displays[displayIndex] }

    private var currentCursor: Int {
        get { cursors[section.rawValue] ?? 0 }
        set { cursors[section.rawValue] = newValue }
    }

    private var rowCount: Int {
        switch section {
        case .modes: return modeRows.count
        case .link: return linkRows.count
        case .profile: return profileRows.count + 1
        }
    }

    private func reloadData() {
        let fresh = loadDisplays()
        if fresh.isEmpty {
            status = "错误: 未发现在线显示器"
            return
        }
        displays = fresh
        if displayIndex >= displays.count { displayIndex = 0 }
        let d = displays[displayIndex]
        modeRows = d.modes
        connection = try? loadCADisplayConnection(for: d)
        if let c = connection {
            linkRows = filteredCADisplayModes(c, all: showAllLink)
        } else {
            linkRows = []
        }
        profileRows = profiles(for: d)
        clampCursor()
    }

    private func clampCursor() {
        let count = rowCount
        if count == 0 {
            currentCursor = 0
        } else if currentCursor >= count {
            currentCursor = count - 1
        } else if currentCursor < 0 {
            currentCursor = 0
        }
    }

    private func bodyLines() -> [String] {
        switch section {
        case .modes:
            return modeRows.map { m in
                let mark = m.ioModeID == currentDisplay.current?.ioModeID ? "*" : " "
                return mark + " " + pad("\(m.width)x\(m.height)", 13)
                    + pad("\(m.pixelWidth)x\(m.pixelHeight)", 13)
                    + pad(m.isHiDPI ? "HiDPI" : "LoDPI", 7)
                    + pad(m.refresh > 0 ? String(format: "%.2f", m.refresh) : "?", 8)
                    + pad(encodingShort(m.encoding), 7)
                    + "\(m.ioModeID)"
            }
        case .link:
            return linkRows.map { m in
                let mark = m.id == connection?.currentID ? "*" : " "
                return mark + " " + pad("\(m.id)", 20)
                    + pad("\(m.width)x\(m.height)", 13)
                    + pad(String(format: "%.2f", m.refresh), 8)
                    + pad("\(m.depth)", 6)
                    + pad(m.isYCbCr ? "YCbCr" : "RGB", 7)
                    + m.description
            }
        case .profile:
            var lines = profileRows.map { p -> String in
                var s = "  "
                if p.active { s += "[active] " }
                if p.custom { s += "[custom] " }
                s += p.id
                if let d = p.modeDescription, !d.isEmpty { s += " (\(d))" }
                s += "  \(p.url.path)"
                return s
            }
            lines.append("  (重置为出厂 profile)")
            return lines
        }
    }

    private func sectionHeaderLine() -> String {
        switch section {
        case .modes:
            return "  " + pad("LOGICAL", 13) + pad("PIXELS", 13) + pad("TYPE", 7) + pad("HZ", 8) + pad("ENC", 7) + "MODE"
        case .link:
            return "  " + pad("MODE", 20) + pad("RES", 13) + pad("HZ", 8) + pad("DEPTH", 6) + pad("ENC", 7) + "FORMAT"
        case .profile:
            return "  PROFILE"
        }
    }

    func render() {
        let (rows, cols) = terminalSize()
        if cols < 72 || rows < 10 {
            tuiWrite("\u{1B}[H\u{1B}[J终端太小：需要至少 72x10（当前 \(cols)x\(rows)），放大后按 r 刷新，q 退出")
            return
        }
        let width = max(1, cols - 1)

        var head: [String] = []
        head.append(boldText("displayctl ui") + dimText("  ↑↓ 选择  ←→ 切屏  Tab 面板  Enter 应用  q 退出"))
        var tabs: [String] = []
        for (i, d) in displays.enumerated() {
            let hz = d.current.map { String(format: " %.0fHz", $0.refresh) } ?? ""
            let label = " \(i + 1):" + tuiClip(d.name, 16) + hz + " "
            tabs.append(i == displayIndex ? reverseText(label) : label)
        }
        head.append(tabs.joined(separator: " "))
        head.append(dimText("current: " + (currentDisplay.current.map(modeString) ?? "?")))
        var stabs: [String] = []
        for s in TUISection.allCases {
            let label = " \(s.title) "
            stabs.append(s == section ? reverseText(label) : label)
        }
        var sectionLine = stabs.joined(separator: " ")
        if section == .link {
            sectionLine += dimText(showAllLink ? "  [全部] a 切换" : "  [当前模式] a 全部")
        }
        head.append(sectionLine)
        head.append(dimText(sectionHeaderLine()))

        var frame = "\u{1B}[H"
        for line in head { frame += "\u{1B}[K" + line + "\n" }

        let lines = bodyLines()
        let bodyHeight = max(1, rows - 6)
        var start = 0
        if lines.count > bodyHeight {
            start = min(max(0, currentCursor - bodyHeight + 1), lines.count - bodyHeight)
        }
        let end = min(start + bodyHeight, lines.count)
        for idx in start..<end {
            var line = tuiClip(lines[idx], width)
            if idx == currentCursor { line = reverseText(pad(line, width)) }
            frame += "\u{1B}[K" + line + "\n"
        }
        for _ in (end - start)..<bodyHeight {
            frame += "\u{1B}[K\n"
        }

        let statusText = tuiClip(status, width)
        frame += "\u{1B}[K" + (status.hasPrefix("错误") ? redText(statusText) : dimText(statusText)) + "\u{1B}[J"
        tuiWrite(frame)
    }

    private func moveCursor(_ delta: Int) {
        let count = rowCount
        guard count > 0 else { return }
        currentCursor = (currentCursor + delta + count) % count
    }

    private func switchDisplay(_ delta: Int) {
        guard displays.count > 1 else { status = "只有一台显示器"; return }
        displayIndex = (displayIndex + delta + displays.count) % displays.count
        reloadData()
        status = "显示器: \(currentDisplay.name)"
    }

    private func nextSection() {
        let all = TUISection.allCases
        section = all[(section.rawValue + 1) % all.count]
        reloadData()
        status = "面板: \(section.title)"
    }

    private func toggleAllLink() {
        guard section == .link else {
            status = "a 仅在「连接色彩」面板有效"
            return
        }
        showAllLink.toggle()
        reloadData()
        status = showAllLink ? "显示全部连接模式" : "仅显示当前分辨率/刷新率的连接模式"
    }

    private func applySelected() {
        let d = currentDisplay
        switch section {
        case .modes:
            guard currentCursor < modeRows.count else { return }
            let m = modeRows[currentCursor]
            if d.current?.ioModeID == m.ioModeID {
                status = "已是当前模式: \(modeString(m))"
                return
            }
            status = "应用中: \(modeString(m))"
            render()
            do {
                let now = try applyDisplayMode(d, m)
                reloadData()
                status = "已应用: " + (now.map(modeString) ?? modeString(m))
            } catch {
                status = "错误: \(error)"
            }
        case .link:
            guard let c = connection, currentCursor < linkRows.count else {
                status = "错误: 连接模式不可用"
                return
            }
            let target = linkRows[currentCursor]
            if target.id == c.currentID {
                status = "已是当前连接模式"
                return
            }
            status = "应用中: \(target.description)"
            render()
            do {
                let desc = try applyConnectionMode(c, target: target)
                reloadData()
                status = "已应用连接模式: \(desc)"
                if let ctx = try? IOAVContext(display: d), let snap = try? ctx.snapshot() {
                    status += "  \(snap.summary)"
                }
            } catch {
                status = "错误: \(error)"
            }
        case .profile:
            do {
                if currentCursor >= profileRows.count {
                    status = "应用中: 重置为出厂 profile"
                    render()
                    try setDisplayProfile(d, url: nil)
                    reloadData()
                    status = "已重置为出厂 profile"
                } else {
                    let p = profileRows[currentCursor]
                    status = "应用中: \(p.url.lastPathComponent)"
                    render()
                    try setDisplayProfile(d, url: p.url)
                    reloadData()
                    status = "已应用 profile: \(p.id)"
                }
            } catch {
                status = "错误: \(error)"
            }
        }
    }

    func run() {
        while true {
            render()
            switch readTUIKey() {
            case .quit:
                return
            case .up: moveCursor(-1)
            case .down: moveCursor(1)
            case .left: switchDisplay(-1)
            case .right: switchDisplay(1)
            case .tab: nextSection()
            case .enter: applySelected()
            case .toggleAll: toggleAllLink()
            case .refresh:
                reloadData()
                status = "已刷新"
            case .unknown:
                break
            }
        }
    }
}

func cmdTUI(_ args: ArraySlice<String>) throws {
    guard args.isEmpty else { throw ToolError.message("ui takes no options; see --help") }
    let tui = try TUI()
    try enterTUIRawMode()
    defer { leaveTUIRawMode() }
    tui.run()
}
