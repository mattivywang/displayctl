import Foundation
import AppKit
import CoreGraphics

// Private IOAV interfaces are used read-only. Connection-mode writes go through
// QuartzCore CADisplay (see CADisplayBridge.m), not IOAV StartLink.
@_silgen_name("IOAVVideoInterfaceCreateWithLocation")
private func ioavCreateWithLocation(_ allocator: CFAllocator?, _ location: UInt32) -> CFTypeRef?

@_silgen_name("IOAVVideoInterfaceCopyColorElements")
private func ioavCopyColorElements(_ iface: CFTypeRef) -> CFTypeRef?

@_silgen_name("IOAVVideoInterfaceCopyTimingElements")
private func ioavCopyTimingElements(_ iface: CFTypeRef) -> CFTypeRef?

@_silgen_name("IOAVVideoInterfaceCopyDisplayAttributes")
private func ioavCopyDisplayAttributes(_ iface: CFTypeRef) -> CFTypeRef?

@_silgen_name("IOAVVideoInterfaceCopyProperties")
private func ioavCopyProperties(_ iface: CFTypeRef) -> CFTypeRef?

@_silgen_name("IOAVVideoInterfaceGetLinkData")
private func ioavGetLinkData(_ iface: CFTypeRef, _ out: UnsafeMutableRawPointer) -> Int32

struct ColorElementInfo {
    let id: Int
    let depth: Int
    let encoding: Int
    let dynamicRange: Int
    let colorimetry: Int
    let eotf: Int
    let supportsDSC: Bool
    let elementData: Data
}

struct TimingElementInfo {
    let id: Int
    let hActive: Int
    let vActive: Int
    let hTotal: Int
    let vTotal: Int
    let elementData: Data
}

struct LinkSnapshot {
    let raw: Data
    let depth: Int
    let encoding: Int
    let colorimetry: Int
    let dynamicRange: Int
    let activeColorIDs: [Int]
    let activeTimingIDs: [Int]

    var summary: String {
        "depth=\(depth) enc=\(ioavEncodingName(encoding)) DR=\(dynamicRange) colorimetry=\(colorimetry)"
    }
}

private func ioavEncodingName(_ e: Int) -> String {
    switch e {
    case 0: return "RGB"
    case 3: return "YCbCr"
    default: return "enc\(e)"
    }
}

private func ioavInt(_ dict: NSDictionary, _ key: String) -> Int {
    (dict.object(forKey: key) as? NSNumber)?.intValue ?? -1
}

private func ioavData(_ dict: NSDictionary, _ key: String) -> Data? {
    if let d = dict.object(forKey: key) as? Data { return d }
    if let d = dict.object(forKey: key) as? NSData { return d as Data }
    return nil
}

private func readU32(_ data: Data, _ offset: Int) -> Int {
    guard offset >= 0, offset + 4 <= data.count else { return -1 }
    let b0 = UInt32(data[offset])
    let b1 = UInt32(data[offset + 1])
    let b2 = UInt32(data[offset + 2])
    let b3 = UInt32(data[offset + 3])
    return Int(b0 | (b1 << 8) | (b2 << 16) | (b3 << 24))
}

final class IOAVContext {
    let iface: CFTypeRef
    let attributes: NSDictionary?
    let properties: NSDictionary?
    let colors: [ColorElementInfo]
    let timings: [TimingElementInfo]

    init(display: DisplayInfo) throws {
        guard !display.isBuiltin else {
            throw ToolError.message("color-mode requires an external display")
        }
        guard let iface = ioavCreateWithLocation(kCFAllocatorDefault, 0) else {
            throw ToolError.message("private IOAV external interface unavailable")
        }

        var attrs: NSDictionary?
        if let ref = ioavCopyDisplayAttributes(iface) {
            attrs = ref as? NSDictionary
        }
        if let attrs = attrs,
           let product = attrs.object(forKey: "ProductAttributes") as? NSDictionary,
           let name = product.object(forKey: "ProductName") as? String,
           !name.isEmpty,
           name.caseInsensitiveCompare(display.name) != .orderedSame {
            throw ToolError.message("IOAV external interface is '\(name)', selected display is '\(display.name)'; multiple external displays are not supported by color-mode yet")
        }

        self.iface = iface
        self.attributes = attrs
        self.properties = Self.loadProperties(iface)
        self.colors = Self.loadColors(iface)
        self.timings = Self.loadTimings(iface)
    }

    private static func loadProperties(_ iface: CFTypeRef) -> NSDictionary? {
        guard let ref = ioavCopyProperties(iface) else { return nil }
        return ref as? NSDictionary
    }

    private static func loadColors(_ iface: CFTypeRef) -> [ColorElementInfo] {
        guard let ref = ioavCopyColorElements(iface) else { return [] }
        guard let arr = ref as? NSArray else { return [] }
        var result: [ColorElementInfo] = []
        for case let d as NSDictionary in arr {
            guard let data = ioavData(d, "ElementData") else { continue }
            result.append(ColorElementInfo(
                id: ioavInt(d, "ID"),
                depth: ioavInt(d, "Depth"),
                encoding: ioavInt(d, "PixelEncoding"),
                dynamicRange: ioavInt(d, "DynamicRange"),
                colorimetry: ioavInt(d, "Colorimetry"),
                eotf: ioavInt(d, "EOTF"),
                supportsDSC: ioavInt(d, "SupportsDSC") != 0,
                elementData: data
            ))
        }
        return result.sorted { $0.id < $1.id }
    }

    private static func loadTimings(_ iface: CFTypeRef) -> [TimingElementInfo] {
        guard let ref = ioavCopyTimingElements(iface) else { return [] }
        guard let arr = ref as? NSArray else { return [] }
        var result: [TimingElementInfo] = []
        for case let d as NSDictionary in arr {
            guard let data = ioavData(d, "ElementData") else { continue }
            let h = d.object(forKey: "HorizontalAttributes") as? NSDictionary
            let v = d.object(forKey: "VerticalAttributes") as? NSDictionary
            result.append(TimingElementInfo(
                id: ioavInt(d, "ID"),
                hActive: h.map { ioavInt($0, "Active") } ?? -1,
                vActive: v.map { ioavInt($0, "Active") } ?? -1,
                hTotal: h.map { ioavInt($0, "Total") } ?? -1,
                vTotal: v.map { ioavInt($0, "Total") } ?? -1,
                elementData: data
            ))
        }
        return result.sorted { $0.id < $1.id }
    }

    func snapshot() throws -> LinkSnapshot {
        var buf = [UInt8](repeating: 0, count: 0x400)
        var kr: Int32 = -1
        buf.withUnsafeMutableBytes { raw in
            if let p = raw.baseAddress {
                kr = ioavGetLinkData(iface, p.advanced(by: 0x20))
            }
        }
        guard kr == 0 else {
            throw ToolError.message("IOAVVideoInterfaceGetLinkData failed: 0x\(String(UInt32(bitPattern: kr), radix: 16))")
        }
        let data = Data(buf)
        let activeColors = colors.filter {
            !$0.elementData.isEmpty && data.range(of: $0.elementData) != nil
        }.map { $0.id }
        let activeTimings = timings.filter {
            !$0.elementData.isEmpty && data.range(of: $0.elementData) != nil
        }.map { $0.id }
        return LinkSnapshot(
            raw: data,
            depth: readU32(data, 0x28),
            encoding: readU32(data, 0x2c),
            colorimetry: readU32(data, 0x34),
            dynamicRange: readU32(data, 0x3c),
            activeColorIDs: activeColors,
            activeTimingIDs: activeTimings
        )
    }
}

// Link renegotiation is async in WindowServer; read back after ~1s so a failed
// apply is reported as an error instead of a silent no-op.
@discardableResult
func applyConnectionMode(_ connection: CADisplayConnection, target: CADisplayModeEntry) throws -> String {
    guard BDCADisplaySetMode(connection.handle, target.handle) else {
        throw ToolError.message("CADisplay setCurrentMode: failed")
    }
    Thread.sleep(forTimeInterval: 1.0)
    let after = BDCADisplayCurrentMode(connection.handle)
    let afterID = after.map(BDCADisplayModeID) ?? 0
    let afterDescription = after.map(BDCADisplayModeDescription) ?? "?"
    guard afterID == target.id else {
        throw ToolError.message("connection mode did not apply (current \(afterID))")
    }
    return afterDescription
}

func cmdColorMode(_ displays: [DisplayInfo], sub: String, _ o: Options) throws {
    let d = try selectDisplay(displays, selector: o.display)

    if sub == "modes" {
        let connection = try loadCADisplayConnection(for: d)
        print("display: \(d.name)  quartz=\(connection.name)")
        print("current: \(connection.currentID)  \(connection.currentDescription)")
        print("  " + pad("MODE", 22) + pad("RES", 13) + pad("HZ", 8) + pad("DEPTH", 6) + pad("ENC", 7) + pad("HDR", 7) + "FORMAT")
        for m in filteredCADisplayModes(connection, all: o.all) {
            print("  " + pad("\(m.id)", 22)
                  + pad("\(m.width)x\(m.height)", 13)
                  + pad(String(format: "%.2f", m.refresh), 8)
                  + pad("\(m.depth)", 6)
                  + pad(m.isYCbCr ? "YCbCr" : "RGB", 7)
                  + pad(m.hdrMode, 7)
                  + m.description
                  + (m.id == connection.currentID ? "  *" : ""))
        }
        return
    }

    if sub == "set", let targetID = o.connectionMode {
        let connection = try loadCADisplayConnection(for: d)
        guard let target = mode(targetID, in: connection) else {
            throw ToolError.message("connection mode \(targetID) not found; run color-mode modes [--all]")
        }
        let current = connection.modes.first { $0.id == connection.currentID }
        print("display: \(d.name)")
        print("current: \(connection.currentID)  \(current?.description ?? connection.currentDescription)")
        print("target:  \(target.id)  \(target.description)")
        if o.dryRun {
            print("dry-run: not applied")
            return
        }
        if target.id == connection.currentID {
            print("already current; not applied")
            return
        }
        let afterDescription = try applyConnectionMode(connection, target: target)
        print("after:   \(target.id)  \(afterDescription)")
        if let ctx = try? IOAVContext(display: d), let snapshot = try? ctx.snapshot() {
            print("link: \(snapshot.summary)")
        }
        print("applied")
        return
    }

    let ctx = try IOAVContext(display: d)

    switch sub {
    case "current":
        let s = try ctx.snapshot()
        print("display: \(d.name)")
        print("link: \(s.summary)")
        print("active color IDs: \(s.activeColorIDs.map(String.init).joined(separator: ","))")
        print("active timing IDs: \(s.activeTimingIDs.map(String.init).joined(separator: ","))")

    case "list":
        let s = try ctx.snapshot()
        print("display: \(d.name)")
        print("current link: \(s.summary)")
        print("active color IDs: \(s.activeColorIDs.map(String.init).joined(separator: ","))")
        print("")
        print("  " + pad("ID", 5) + pad("DEPTH", 6) + pad("ENC", 7) + pad("DR", 4) + pad("COLORIM", 8) + pad("EOTF", 5) + pad("DSC", 4) + "ACTIVE")
        for c in ctx.colors {
            print("  " + pad("\(c.id)", 5)
                  + pad("\(c.depth)", 6)
                  + pad(ioavEncodingName(c.encoding), 7)
                  + pad("\(c.dynamicRange)", 4)
                  + pad("\(c.colorimetry)", 8)
                  + pad("\(c.eotf)", 5)
                  + pad(c.supportsDSC ? "yes" : "no", 4)
                  + (s.activeColorIDs.contains(c.id) ? "*" : ""))
        }

    case "timings":
        let s = try ctx.snapshot()
        print("display: \(d.name)")
        print("  " + pad("ID", 5) + pad("ACTIVE", 7) + pad("RES", 13) + "TOTAL")
        for t in ctx.timings {
            print("  " + pad("\(t.id)", 5)
                  + pad(s.activeTimingIDs.contains(t.id) ? "*" : "", 7)
                  + pad("\(t.hActive)x\(t.vActive)", 13)
                  + "\(t.hTotal)x\(t.vTotal)")
        }

    case "raw":
        let s = try ctx.snapshot()
        print("display: \(d.name)")
        print("link: \(s.summary)")
        let bytes = [UInt8](s.raw)
        for row in stride(from: 0, to: bytes.count, by: 16) {
            let chunk = bytes[row..<min(row + 16, bytes.count)]
            let hex = chunk.map { String(format: "%02x", $0) }.joined(separator: " ")
            let asc = chunk.map { b in (b >= 0x20 && b < 0x7f) ? String(UnicodeScalar(b)) : "." }.joined()
            print(String(format: "%04x  ", row) + pad(hex, 47) + "  " + asc)
        }

    case "props":
        guard let props = ctx.properties else {
            throw ToolError.message("IOAVVideoInterfaceCopyProperties returned nil")
        }
        print("display: \(d.name)")
        for key in props.allKeys.map({ String(describing: $0) }).sorted() {
            let value = props.object(forKey: key).map { String(describing: $0) } ?? "nil"
            print("[\(key)] \(value.prefix(600))")
        }

    case "set":
        guard let colorID = o.colorID else {
            throw ToolError.message("color-mode set requires --color-id (see color-mode list)")
        }
        guard let color = ctx.colors.first(where: { $0.id == colorID }) else {
            throw ToolError.message("color-id \(colorID) not found; run color-mode list")
        }
        let s = try ctx.snapshot()
        guard let timingID = o.timingID ?? s.activeTimingIDs.first else {
            throw ToolError.message("no active timing id; pass --timing-id (see color-mode timings)")
        }
        guard ctx.timings.contains(where: { $0.id == timingID }) else {
            throw ToolError.message("timing-id \(timingID) not found; run color-mode timings")
        }
        print("display: \(d.name)")
        print("color: ID=\(color.id) depth=\(color.depth) enc=\(ioavEncodingName(color.encoding)) DR=\(color.dynamicRange) colorimetry=\(color.colorimetry)")
        print("timing: ID=\(timingID)")
        if o.dryRun {
            print("dry-run: not applied")
            return
        }
        throw ToolError.message("--color-id is read-only; use --connection-mode <id from color-mode modes> to change the connection mode")

    default:
        throw ToolError.message("unknown color-mode subcommand '\(sub)'; use current|list|timings|modes|raw|props|set")
    }
}
