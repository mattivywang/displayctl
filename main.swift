import Foundation
import AppKit
import CoreGraphics
import ColorSync

// MARK: - Model

struct ModeInfo {
    let mode: CGDisplayMode
    let width: Int
    let height: Int
    let pixelWidth: Int
    let pixelHeight: Int
    let refresh: Double
    let encoding: String
    let ioModeID: Int32
    let flags: UInt32
    var isHiDPI: Bool { pixelWidth > width || pixelHeight > height }
}

struct DisplayInfo {
    let id: CGDirectDisplayID
    let uuid: CFUUID
    let uuidString: String
    let name: String
    let isBuiltin: Bool
    let isMain: Bool
    let current: ModeInfo?
    let modes: [ModeInfo]
}

enum ToolError: Error, CustomStringConvertible {
    case message(String)
    var description: String {
        switch self { case .message(let m): return m }
    }
}

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(("displayctl: " + message + "\n").data(using: .utf8)!)
    exit(1)
}

// MARK: - Display enumeration

func modeInfo(_ m: CGDisplayMode) -> ModeInfo {
    let enc: String = (m.pixelEncoding as String?) ?? "?"
    return ModeInfo(
        mode: m,
        width: m.width,
        height: m.height,
        pixelWidth: m.pixelWidth,
        pixelHeight: m.pixelHeight,
        refresh: m.refreshRate,
        encoding: enc,
        ioModeID: m.ioDisplayModeID,
        flags: m.ioFlags
    )
}

func loadDisplays() -> [DisplayInfo] {
    var result: [DisplayInfo] = []
    let opts = [kCGDisplayShowDuplicateLowResolutionModes: kCFBooleanTrue] as CFDictionary
    for screen in NSScreen.screens {
        let key = NSDeviceDescriptionKey("NSScreenNumber")
        guard let num = screen.deviceDescription[key] as? NSNumber else { continue }
        let id = CGDirectDisplayID(num.uint32Value)
        guard let cfUUID = CGDisplayCreateUUIDFromDisplayID(id) else { continue }
        let uuid = cfUUID.takeRetainedValue()
        let uuidString = CFUUIDCreateString(nil, uuid) as String
        let current = CGDisplayCopyDisplayMode(id).map(modeInfo)
        var modes: [ModeInfo] = []
        if let arr = CGDisplayCopyAllDisplayModes(id, opts) as? [CGDisplayMode] {
            var seen = Set<Int32>()
            for m in arr {
                let info = modeInfo(m)
                if seen.insert(info.ioModeID).inserted {
                    modes.append(info)
                }
            }
        }
        modes.sort {
            if $0.width != $1.width { return $0.width < $1.width }
            if $0.height != $1.height { return $0.height < $1.height }
            if $0.isHiDPI != $1.isHiDPI { return $0.isHiDPI && !$1.isHiDPI }
            if $0.refresh != $1.refresh { return $0.refresh > $1.refresh }
            return $0.ioModeID < $1.ioModeID
        }
        result.append(DisplayInfo(
            id: id,
            uuid: uuid,
            uuidString: uuidString,
            name: screen.localizedName,
            isBuiltin: CGDisplayIsBuiltin(id) != 0,
            isMain: CGDisplayIsMain(id) != 0,
            current: current,
            modes: modes
        ))
    }
    return result.sorted { $0.id < $1.id }
}

func modeString(_ m: ModeInfo) -> String {
    let hidpi = m.isHiDPI ? "HiDPI" : "LoDPI"
    let hz = m.refresh > 0 ? String(format: "%.2fHz", m.refresh) : "?Hz"
    return String(format: "%dx%d %@ %@ %@ mode=%d", m.width, m.height, hidpi, hz, encodingShort(m.encoding), m.ioModeID)
}

func encodingShort(_ enc: String) -> String {
    let r = enc.filter { $0 == "R" }.count
    if r > 0 { return "\(r)-bit" }
    return enc
}

func pad(_ s: String, _ width: Int) -> String {
    s.count >= width ? s : s + String(repeating: " ", count: width - s.count)
}

func printDisplay(_ d: DisplayInfo, index: Int) {
    let tags = [d.isBuiltin ? "builtin" : "external", d.isMain ? "main" : nil].compactMap { $0 }.joined(separator: ",")
    print("[\(index)] \(d.name)  id=\(d.id)  uuid=\(d.uuidString)  \(tags)")
    if let c = d.current {
        print("    current: \(modeString(c))")
    }
}

// MARK: - Selection

func selectDisplay(_ displays: [DisplayInfo], selector: String?) throws -> DisplayInfo {
    if displays.isEmpty { throw ToolError.message("no online displays found") }
    guard let selector = selector, !selector.isEmpty else {
        let external = displays.filter { !$0.isBuiltin }
        if external.count == 1 { return external[0] }
        if external.isEmpty { throw ToolError.message("no external display found; use --display <name|id|uuid>") }
        throw ToolError.message("multiple external displays; use --display <name|id|uuid>:\n" + displays.enumerated().map { "  [\($0.offset + 1)] \($0.element.name) id=\($0.element.id)" }.joined(separator: "\n"))
    }
    if selector.hasPrefix("id="), let id = UInt32(selector.dropFirst(3)) {
        if let d = displays.first(where: { $0.id == id }) { return d }
    }
    if selector.hasPrefix("uuid=") {
        let u = String(selector.dropFirst(5)).uppercased()
        if let d = displays.first(where: { $0.uuidString.uppercased() == u }) { return d }
    }
    if let idx = Int(selector), idx >= 1, idx <= displays.count {
        return displays[idx - 1]
    }
    if let d = displays.first(where: { $0.name.caseInsensitiveCompare(selector) == .orderedSame }) { return d }
    let matches = displays.filter { $0.name.range(of: selector, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
    if matches.count == 1 { return matches[0] }
    if matches.count > 1 {
        throw ToolError.message("ambiguous display '\(selector)': " + matches.map { "\($0.name) id=\($0.id)" }.joined(separator: ", "))
    }
    throw ToolError.message("display '\(selector)' not found; names: " + displays.map { $0.name }.joined(separator: ", "))
}

func parseResolution(_ s: String) throws -> (Int, Int) {
    let parts = s.lowercased().split(separator: "x")
    guard parts.count == 2, let w = Int(parts[0]), let h = Int(parts[1]), w > 0, h > 0 else {
        throw ToolError.message("invalid resolution '\(s)'; expected WIDTHxHEIGHT, e.g. 2560x1440")
    }
    return (w, h)
}

func selectMode(for display: DisplayInfo, res: (Int, Int)?, hz: Double?, hidpi: Bool?, modeID: Int32?) throws -> ModeInfo {
    if let modeID = modeID {
        if let m = display.modes.first(where: { $0.ioModeID == modeID }) { return m }
        throw ToolError.message("mode id \(modeID) not found on \(display.name)")
    }
    let current = display.current
    let desiredHidpi = hidpi ?? current?.isHiDPI ?? true
    let desiredHZ = hz ?? current?.refresh
    let desiredRes = res ?? current.map { ($0.width, $0.height) }
    var candidates = display.modes.filter { m in
        if let r = desiredRes, (m.width != r.0 || m.height != r.1) { return false }
        if m.isHiDPI != desiredHidpi { return false }
        return true
    }
    if candidates.isEmpty {
        throw ToolError.message("no \(desiredHidpi ? "HiDPI" : "LoDPI") mode for \(desiredRes.map { "\($0.0)x\($0.1)" } ?? "current resolution") on \(display.name); use `displayctl modes` to inspect")
    }
    if let hz = desiredHZ {
        let exact = candidates.filter { abs($0.refresh - hz) < 0.01 }
        if !exact.isEmpty { candidates = exact }
        else {
            let near = candidates.sorted { abs($0.refresh - hz) < abs($1.refresh - hz) }
            throw ToolError.message("no \(String(format: "%.2f", hz))Hz mode; closest: " + near.prefix(5).map { modeString($0) }.joined(separator: " | "))
        }
    } else {
        candidates.sort { $0.refresh > $1.refresh }
    }
    // Prefer the current refresh if no explicit hz was requested.
    if hz == nil, let cur = current {
        if let same = candidates.first(where: { abs($0.refresh - cur.refresh) < 0.01 }) { return same }
    }
    candidates.sort { a, b in
        if a.refresh != b.refresh { return a.refresh > b.refresh }
        return a.ioModeID < b.ioModeID
    }
    return candidates[0]
}

// Sleep lets WindowServer settle before readback; a mismatch means the write
// silently failed and must not be reported as success.
@discardableResult
func applyDisplayMode(_ display: DisplayInfo, _ mode: ModeInfo) throws -> ModeInfo? {
    let err = CGDisplaySetDisplayMode(display.id, mode.mode, nil)
    guard err == .success else { throw ToolError.message("CGDisplaySetDisplayMode failed: \(err.rawValue)") }
    Thread.sleep(forTimeInterval: 0.4)
    let now = CGDisplayCopyDisplayMode(display.id).map(modeInfo)
    if let now = now, now.ioModeID != mode.ioModeID {
        throw ToolError.message("mode applied but current mode differs (wanted \(mode.ioModeID), got \(now.ioModeID))")
    }
    return now
}

// MARK: - ColorSync

func csKey(_ key: Unmanaged<CFString>?) -> String? {
    guard let key = key else { return nil }
    return key.takeUnretainedValue() as String
}

func colorSyncInfo(for display: DisplayInfo) -> NSDictionary? {
    guard let classRef = kColorSyncDisplayDeviceClass else { return nil }
    let cls = classRef.takeUnretainedValue()
    guard let infoRef = ColorSyncDeviceCopyDeviceInfo(cls, display.uuid) else { return nil }
    return infoRef.takeRetainedValue() as NSDictionary
}

struct ProfileEntry {
    let id: String
    let modeDescription: String?
    let url: URL
    let custom: Bool
    let active: Bool
}

func urlFrom(_ value: Any?) -> URL? {
    if let s = value as? String { return URL(string: s) }
    if let u = value as? URL { return u }
    if let u = value as? NSURL { return u as URL }
    if let s = value as? NSString { return URL(string: s as String) }
    return nil
}

func profiles(for display: DisplayInfo) -> [ProfileEntry] {
    guard let info = colorSyncInfo(for: display) else { return [] }
    let factoryKey = csKey(kColorSyncFactoryProfiles) ?? "FactoryProfiles"
    let customKey = csKey(kColorSyncCustomProfiles) ?? "CustomProfiles"
    let urlKey = csKey(kColorSyncDeviceProfileURL) ?? "DeviceProfileURL"
    let modeKey = csKey(kColorSyncDeviceModeDescription) ?? "DeviceModeDescription"
    let defaultKey = csKey(kColorSyncDeviceDefaultProfileID) ?? "DeviceDefaultProfileID"

    var factory: [(id: String, desc: String?, url: URL)] = []
    var defaultID: String?
    if let dict = info.object(forKey: factoryKey) as? NSDictionary {
        for (key, value) in dict {
            let id = key as? String ?? String(describing: key)
            if id == defaultKey {
                defaultID = value as? String
                continue
            }
            if let d = value as? NSDictionary, let url = urlFrom(d.object(forKey: urlKey)) {
                factory.append((id, d.object(forKey: modeKey) as? String, url))
            }
        }
    }
    var custom: [(id: String, url: URL)] = []
    if let dict = info.object(forKey: customKey) as? NSDictionary {
        for (key, value) in dict {
            let id = key as? String ?? String(describing: key)
            if let url = urlFrom(value) { custom.append((id, url)) }
        }
    }
    let customIDs = Set(custom.map { $0.id })
    var entries: [ProfileEntry] = []
    for f in factory {
        let overridden = customIDs.contains(f.id)
        entries.append(ProfileEntry(id: f.id, modeDescription: f.desc, url: f.url, custom: false,
                                    active: !overridden && f.id == defaultID))
    }
    let descByID = Dictionary(uniqueKeysWithValues: factory.map { ($0.id, $0.desc) })
    for c in custom {
        entries.append(ProfileEntry(id: c.id, modeDescription: descByID[c.id] ?? nil, url: c.url, custom: true,
                                    active: c.id == defaultID))
    }
    return entries
}

func setDisplayProfile(_ display: DisplayInfo, url: URL?) throws {
    guard let classRef = kColorSyncDisplayDeviceClass else { throw ToolError.message("ColorSync display class unavailable") }
    let defaultKey = csKey(kColorSyncDeviceDefaultProfileID) ?? "DeviceDefaultProfileID"
    let value: Any = url.map { $0 as NSURL } ?? NSNull()
    guard ColorSyncDeviceSetCustomProfiles(classRef.takeUnretainedValue(), display.uuid, [defaultKey: value] as CFDictionary) else {
        throw ToolError.message("ColorSyncDeviceSetCustomProfiles failed")
    }
}

// MARK: - CLI

func printUsage() {
    print("""
    displayctl — macOS display mode / refresh / color profile CLI

    Usage:
      displayctl list
      displayctl modes [--display <name|id=..|uuid=..>] [--res WxH] [--hz N] [--hidpi on|off] [--all]
      displayctl set   [--display <...>] [--res WxH] [--hz N] [--hidpi on|off] [--mode-id ID] [--dry-run]
      displayctl ui
      displayctl gui
      displayctl profile list [--display <...>]
      displayctl profile set  [--display <...>] (--name NAME | --url PATH)
      displayctl profile reset[--display <...>]
      displayctl color-mode current|list|timings|modes|raw|props [--display <...>]
      displayctl color-mode modes [--display <...>] [--all]
      displayctl color-mode set --connection-mode ID [--dry-run]
      displayctl color-mode set --color-id ID [--timing-id ID] [--dry-run]

    If --display is omitted and exactly one external display is connected, it is used.
    --res is logical resolution (UI points), e.g. 2560x1440; use --hidpi on for 5120x2880 pixels.
    color-mode modes/set use QuartzCore CADisplay modes; --connection-mode is the mode ID
    printed by color-mode modes. Without --dry-run it changes the display link (brief blank).
    --color-id/--timing-id remain read-only IOAV diagnostics.
    ui opens a keyboard-driven panel: arrows select, Enter applies, q quits.
    gui opens a native window (no Dock icon); closing the window exits.
    """)
}

struct Options {
    var display: String?
    var res: (Int, Int)?
    var hz: Double?
    var hidpi: Bool?
    var modeID: Int32?
    var dryRun = false
    var all = false
    var name: String?
    var url: String?
    var colorID: Int?
    var timingID: Int?
    var connectionMode: UInt64?
}

func parseOptions(_ args: ArraySlice<String>) throws -> Options {
    var o = Options()
    var i = args.startIndex
    func value(_ flag: String) throws -> String {
        i += 1
        guard i < args.endIndex else { throw ToolError.message("missing value for \(flag)") }
        return args[i]
    }
    while i < args.endIndex {
        let a = args[i]
        switch a {
        case "--display": o.display = try value(a)
        case "--res":
            let s = try value(a)
            o.res = try parseResolution(s)
        case "--hz":
            let s = try value(a)
            guard let v = Double(s), v > 0 else { throw ToolError.message("invalid --hz '\(s)'") }
            o.hz = v
        case "--hidpi":
            let s = try value(a).lowercased()
            if ["on", "yes", "true", "1"].contains(s) { o.hidpi = true }
            else if ["off", "no", "false", "0"].contains(s) { o.hidpi = false }
            else { throw ToolError.message("invalid --hidpi '\(s)'; use on/off") }
        case "--mode-id":
            let s = try value(a)
            guard let v = Int32(s) else { throw ToolError.message("invalid --mode-id '\(s)'") }
            o.modeID = v
        case "--dry-run": o.dryRun = true
        case "--all": o.all = true
        case "--name": o.name = try value(a)
        case "--url": o.url = try value(a)
        case "--color-id":
            let s = try value(a)
            guard let v = Int(s) else { throw ToolError.message("invalid --color-id '\(s)'") }
            o.colorID = v
        case "--timing-id":
            let s = try value(a)
            guard let v = Int(s) else { throw ToolError.message("invalid --timing-id '\(s)'") }
            o.timingID = v
        case "--connection-mode":
            let s = try value(a)
            let v: UInt64?
            if s.lowercased().hasPrefix("0x") {
                v = UInt64(s.dropFirst(2), radix: 16)
            } else {
                v = UInt64(s)
            }
            guard let mode = v else { throw ToolError.message("invalid --connection-mode '\(s)'") }
            o.connectionMode = mode
        case "-h", "--help": printUsage(); exit(0)
        default:
            throw ToolError.message("unknown option '\(a)'")
        }
        i += 1
    }
    return o
}

// MARK: - Commands

func cmdList(_ displays: [DisplayInfo]) {
    for (i, d) in displays.enumerated() { printDisplay(d, index: i + 1) }
}

func cmdModes(_ displays: [DisplayInfo], _ o: Options) throws {
    let d = try selectDisplay(displays, selector: o.display)
    print("display: \(d.name)  id=\(d.id)")
    var modes = d.modes
    if let r = o.res { modes = modes.filter { $0.width == r.0 && $0.height == r.1 } }
    if let hz = o.hz { modes = modes.filter { abs($0.refresh - hz) < 0.01 } }
    if let hidpi = o.hidpi { modes = modes.filter { $0.isHiDPI == hidpi } }
    if !o.all && o.res == nil && o.hz == nil && o.hidpi == nil {
        if let c = d.current {
            modes = modes.filter { $0.width == c.width && $0.height == c.height && $0.isHiDPI == c.isHiDPI }
        }
    }
    if modes.isEmpty { print("(no matching modes)"); return }
    print("  " + pad("LOGICAL", 13) + pad("PIXELS", 13) + pad("TYPE", 7) + pad("HZ", 8) + pad("ENC", 8) + "MODE")
    for m in modes {
        let hz = m.refresh > 0 ? String(format: "%.2f", m.refresh) : "?"
        print("  " + pad("\(m.width)x\(m.height)", 13)
              + pad("\(m.pixelWidth)x\(m.pixelHeight)", 13)
              + pad(m.isHiDPI ? "HiDPI" : "LoDPI", 7)
              + pad(hz, 8)
              + pad(encodingShort(m.encoding), 8)
              + "\(m.ioModeID)")
    }
}

func cmdSet(_ displays: [DisplayInfo], _ o: Options) throws {
    let d = try selectDisplay(displays, selector: o.display)
    let mode = try selectMode(for: d, res: o.res, hz: o.hz, hidpi: o.hidpi, modeID: o.modeID)
    print("display: \(d.name)  id=\(d.id)")
    print("selected: \(modeString(mode))")
    if let cur = d.current, cur.ioModeID == mode.ioModeID {
        print("already current")
        return
    }
    if o.dryRun { print("dry-run: not applied"); return }
    if let now = try applyDisplayMode(d, mode) {
        print("now: \(modeString(now))")
    }
    print("ok")
}

func cmdProfile(_ displays: [DisplayInfo], sub: String, _ o: Options) throws {
    let d = try selectDisplay(displays, selector: o.display)
    switch sub {
    case "list":
        print("display: \(d.name)  uuid=\(d.uuidString)")
        let entries = profiles(for: d)
        if entries.isEmpty { print("(no ColorSync profiles registered)"); return }
        for p in entries {
            let active = p.active ? "  [active]" : ""
            let custom = p.custom ? "  [custom]" : ""
            let desc = p.modeDescription.map { "  (\($0))" } ?? ""
            print("  \(p.id)\(desc)\(active)\(custom)  \(p.url.path)")
        }
    case "set":
        var url: URL?
        if let path = o.url {
            url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
        } else if let name = o.name {
            let entries = profiles(for: d)
            let matches = entries.filter {
                $0.id.caseInsensitiveCompare(name) == .orderedSame ||
                ($0.modeDescription?.caseInsensitiveCompare(name) == .orderedSame) ||
                $0.url.lastPathComponent.localizedCaseInsensitiveContains(name)
            }
            var selected = matches
            if selected.count > 1 {
                let custom = selected.filter { $0.custom }
                if custom.count == 1 { selected = custom }
            }
            if selected.count != 1 {
                throw ToolError.message("profile '\(name)' matched \(selected.count) entries; use --url. Known: " + entries.map { $0.custom ? "\($0.id) (custom)" : $0.id }.joined(separator: ", "))
            }
            url = selected[0].url
        }
        guard let url = url else { throw ToolError.message("profile set requires --name or --url") }
        guard FileManager.default.fileExists(atPath: url.path) else { throw ToolError.message("profile not found: \(url.path)") }
        if o.dryRun {
            print("dry-run: would set \(d.name) -> \(url.path)")
            return
        }
        try setDisplayProfile(d, url: url)
        print("ok: \(d.name) -> \(url.path)")
    case "reset":
        if o.dryRun {
            print("dry-run: would reset \(d.name) to factory profile")
            return
        }
        try setDisplayProfile(d, url: nil)
        print("ok: reset to factory profile")
    default:
        throw ToolError.message("unknown profile subcommand '\(sub)'; use list|set|reset")
    }
}

// MARK: - Entry

let displays = loadDisplays()
let args = CommandLine.arguments.dropFirst()
guard let command = args.first else { printUsage(); exit(0) }
do {
    let rest = args.dropFirst()
    switch command {
    case "list", "status":
        if rest.isEmpty {
            cmdList(displays)
        } else {
            let o = try parseOptions(rest)
            let d = try selectDisplay(displays, selector: o.display)
            let idx = (displays.firstIndex { $0.id == d.id } ?? 0) + 1
            printDisplay(d, index: idx)
        }
    case "modes":
        try cmdModes(displays, parseOptions(rest))
    case "set":
        try cmdSet(displays, parseOptions(rest))
    case "ui":
        try cmdTUI(rest)
    case "gui":
        try cmdGUI(rest)
    case "profile":
        guard let sub = rest.first else { throw ToolError.message("profile requires list|set|reset") }
        try cmdProfile(displays, sub: sub, parseOptions(rest.dropFirst()))
    case "color-mode":
        guard let sub = rest.first else { throw ToolError.message("color-mode requires current|list|timings|modes|raw|props|set") }
        try cmdColorMode(displays, sub: sub, parseOptions(rest.dropFirst()))
    case "-h", "--help", "help":
        printUsage()
    default:
        throw ToolError.message("unknown command '\(command)'; see --help")
    }
} catch {
    fail("\(error)")
}
