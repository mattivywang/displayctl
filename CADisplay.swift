import Foundation

struct CADisplayModeEntry {
    let handle: Any
    let id: UInt64
    let width: Int
    let height: Int
    let refresh: Double
    let depth: Int
    let isYCbCr: Bool
    let hdrMode: String
    let colorMode: String
    let description: String
    let isVirtual: Bool
}

struct CADisplayConnection {
    let handle: Any
    let name: String
    let currentID: UInt64
    let currentDescription: String
    let modes: [CADisplayModeEntry]
}

func loadCADisplayConnection(for display: DisplayInfo) throws -> CADisplayConnection {
    guard let handle = BDCADisplayWithID(display.id) else {
        throw ToolError.message("QuartzCore CADisplay for display \(display.id) not found")
    }
    let current = BDCADisplayCurrentMode(handle)
    let currentID = current.map(BDCADisplayModeID) ?? 0
    let modes = BDCADisplayModes(handle).compactMap { mode -> CADisplayModeEntry? in
        let info = BDCADisplayModeInfo(mode)
        let id = BDCADisplayModeID(mode)
        guard id != 0 else { return nil }
        return CADisplayModeEntry(
            handle: mode,
            id: id,
            width: (info["width"] as? NSNumber)?.intValue ?? 0,
            height: (info["height"] as? NSNumber)?.intValue ?? 0,
            refresh: (info["refreshRate"] as? NSNumber)?.doubleValue ?? 0,
            depth: (info["bitDepth"] as? NSNumber)?.intValue ?? 0,
            isYCbCr: (info["colorModeIsYCbCr"] as? NSNumber)?.boolValue ?? false,
            hdrMode: info["hdrMode"] as? String ?? "?",
            colorMode: info["colorMode"] as? String ?? "?",
            description: info["description"] as? String ?? "",
            isVirtual: (info["isVirtual"] as? NSNumber)?.boolValue ?? false
        )
    }
    return CADisplayConnection(
        handle: handle,
        name: BDCADisplayName(handle),
        currentID: currentID,
        currentDescription: current.map(BDCADisplayModeDescription) ?? "",
        modes: modes
    )
}

func filteredCADisplayModes(_ connection: CADisplayConnection, all: Bool) -> [CADisplayModeEntry] {
    guard !all, let current = connection.modes.first(where: { $0.id == connection.currentID }) else {
        return connection.modes
    }
    return connection.modes.filter {
        $0.width == current.width && $0.height == current.height && abs($0.refresh - current.refresh) < 0.5
    }
}

func mode(_ id: UInt64, in connection: CADisplayConnection) -> CADisplayModeEntry? {
    connection.modes.first { $0.id == id }
}
