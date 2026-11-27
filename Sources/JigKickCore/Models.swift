import Foundation

/// microSD-to-Memory-Stick adapters with a fixed, known MSID (files inside jigkick620.zip).
public enum Adapter: String, CaseIterable, Identifiable, Sendable {
    case generic, smartDualGold, smartDualBlack

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .generic: return "Generic (Photofast)"
        case .smartDualGold: return "Smart Dual Reader Gold"
        case .smartDualBlack: return "Smart Dual Reader Black"
        }
    }

    /// MSID file name inside jigkick620.zip.
    public var msidFile: String {
        switch self {
        case .generic: return "sdmsid.bin"
        case .smartDualGold: return "Gold.bin"
        case .smartDualBlack: return "Black.bin"
        }
    }

    /// Picture shipped in the app bundle (from the original Windows app).
    public var imageName: String {
        switch self {
        case .generic: return "generic"
        case .smartDualGold: return "gold"
        case .smartDualBlack: return "smartdual"
        }
    }

    public init?(argument: String) {
        switch argument.lowercased() {
        case "generic", "photofast", "sdmsid": self = .generic
        case "gold", "smartdualgold": self = .smartDualGold
        case "black", "smartdualblack": self = .smartDualBlack
        default: return nil
        }
    }
}

public enum MSIDSource: Hashable, Sendable {
    case file(URL)
    case adapter(Adapter)
}

public enum InstallMode: Hashable, Sendable {
    /// Despertar del Cementerio v10 (DC-ARK from ARK-4) with Sony's 6.61 flash files. Works on
    /// every PSP-1000, 2000 and 3000. The legacy IPL is for the PSP-1000 and early PSP-2000.
    case ddc10(legacyIPL: Bool)
    /// Official JigKick 6.20 clone, re-encrypted for one Memory Stick ID.
    case jigKick(MSIDSource)
    /// Despertar del Cementerio v9 (balika011), downloaded from GitHub.
    case ddc9

    public var title: String {
        switch self {
        case .ddc10(false): return "Despertar del Cementerio v10"
        case .ddc10(true): return "Despertar del Cementerio v10 (legacy IPL)"
        case .jigKick(.file): return "JigKick clone (your msid.bin)"
        case .jigKick(.adapter(let adapter)): return "JigKick clone (\(adapter.title) MSID)"
        case .ddc9: return "Despertar del Cementerio v9"
        }
    }
}

public struct BuildError: Error, CustomStringConvertible, Equatable {
    public let description: String
    public init(_ description: String) { self.description = description }
}
