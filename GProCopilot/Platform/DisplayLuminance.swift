import Foundation
import IOKit

extension DisplayLuminanceProfile {
    /// Decode the `DisplayAttributes` dictionary macOS builds from the EDID.
    /// Luminance values are fixed-point 16.16 nits.
    static func parse(attributes: [String: Any], displayUUID: String) -> DisplayLuminanceProfile? {
        guard let luminance = attributes["Luminance"] as? [String: Any],
              let maxRaw = number(luminance["Max"]),
              let averageRaw = number(luminance["MaxFrameAverage"]) else {
            return nil
        }
        let product = attributes["ProductAttributes"] as? [String: Any]
        let productName = product?["ProductName"] as? String ?? ""
        let minRaw = number(attributes["BacklightLuminanceMin"]) ?? 0
        let supports = DisplayLuminanceReader.supportsBacklightControl(attributes)
        return DisplayLuminanceProfile(
            displayUUID: displayUUID,
            productName: productName,
            maxNits: maxRaw / 65536,
            maxFrameAverageNits: averageRaw / 65536,
            minNits: minRaw / 65536,
            supportsBacklightControl: supports)
    }

    private static func number(_ value: Any?) -> Double? {
        if let number = value as? NSNumber { return number.doubleValue }
        if let double = value as? Double { return double }
        if let int = value as? Int { return Double(int) }
        return nil
    }

    private static func bool(_ value: Any?) -> Bool {
        if let bool = value as? Bool { return bool }
        if let number = value as? NSNumber { return number.boolValue }
        return false
    }
}

/// 一块由 macOS 暴露的显示器的原始 EDID 上下文。
///
/// 亮度解析与机型识别共用的 IOKit 枚举结果。
struct DisplayFramebufferSnapshot {
    let attributes: [String: Any]
    let edidUUID: String
    let rawEDID: Data?
}

enum DisplayLuminanceReader {
    static func profiles() -> [DisplayLuminanceProfile] {
        snapshots().compactMap { snapshot in
            DisplayLuminanceProfile.parse(attributes: snapshot.attributes,
                                          displayUUID: snapshot.edidUUID)
        }
    }

    static func snapshots() -> [DisplayFramebufferSnapshot] {
        var result: [DisplayFramebufferSnapshot] = []
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(
            kIOMainPortDefault, IOServiceMatching("IOMobileFramebuffer"), &iterator) == KERN_SUCCESS
        else { return [] }
        defer { IOObjectRelease(iterator) }

        var service = IOIteratorNext(iterator)
        while service != 0 {
            defer {
                IOObjectRelease(service)
                service = IOIteratorNext(iterator)
            }
            guard let attributes = property(service, "DisplayAttributes") as? [String: Any] else {
                continue
            }
            result.append(DisplayFramebufferSnapshot(
                attributes: attributes,
                edidUUID: property(service, "EDID UUID") as? String ?? "",
                rawEDID: property(service, "EDID") as? Data))
        }
        return result
    }

    static func supportsBacklightControl(_ attributes: [String: Any]) -> Bool {
        if let bool = attributes["SupportsBacklightControl"] as? Bool { return bool }
        if let number = attributes["SupportsBacklightControl"] as? NSNumber {
            return number.boolValue
        }
        return false
    }

    /// Prefer the display the app already targets by name, but never select a
    /// panel macOS itself can control (the built-in XDR also exposes an
    /// IOMobileFramebuffer envelope).
    static func select(from profiles: [DisplayLuminanceProfile],
                       matching name: String) -> DisplayLuminanceProfile? {
        let candidates = profiles.filter { !$0.supportsBacklightControl }
        return candidates.first { $0.productName == name } ?? candidates.first
    }

    static func profile(matching name: String) -> DisplayLuminanceProfile? {
        select(from: profiles(), matching: name)
    }

    static func property(_ service: io_service_t, _ key: String) -> Any? {
        IORegistryEntryCreateCFProperty(service, key as CFString,
                                        kCFAllocatorDefault, 0)?.takeRetainedValue()
    }
}
