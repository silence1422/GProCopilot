import Foundation

/// 一台显示器从 EDID 中读到的身份信息。
///
/// `manufacturer` 是 EDID 的 3 字母 PnP ID（例如 XMI），`productID` 是
/// 16 位产品码（例如 0x3009）。两者组合成 `identifier`（XMI3009），
/// 这是本项目用于机型识别的唯一依据；EDID 里的 `ProductName`
/// （通常是 "Mi Monitor"）不能区分具体机型。
struct MonitorEDIDIdentity: Codable, Equatable {
    let manufacturer: String?
    let productID: Int?
    let productName: String?
    let edidUUID: String?

    var identifier: String? {
        MonitorModelRegistry.edidIdentifier(manufacturer: manufacturer,
                                            productID: productID)
    }

    var isXiaomiMonitor: Bool {
        if manufacturer?.caseInsensitiveCompare("XMI") == .orderedSame {
            return true
        }
        return (productName ?? "").localizedCaseInsensitiveContains("Mi Monitor")
    }
}

/// 一次 EDID 读取的结果。
///
/// `unavailable` 表示当前没有可读取的显示器 EDID（例如显示器切到了别的
/// 输入源、或只连接了内建屏）。它和「读到了 EDID 但机型未知」必须区分：
/// 前者不能确认机型，后者可以确认这是未知机型。
enum MonitorEDIDReadResult: Equatable {
    case available(MonitorEDIDIdentity)
    case unavailable

    var identity: MonitorEDIDIdentity? {
        if case .available(let identity) = self { return identity }
        return nil
    }
}

extension MonitorEDIDIdentity {
    static func parse(attributes: [String: Any],
                      displayUUID: String,
                      rawEDID: Data? = nil) -> MonitorEDIDIdentity? {
        let product = attributes["ProductAttributes"] as? [String: Any]

        let rawManufacturer = rawEDID.flatMap(manufacturerFromEDID)
        let attributeManufacturer = manufacturerFromAttributes(product)
        let manufacturer = rawManufacturer ?? attributeManufacturer

        let rawProductID = rawEDID.flatMap(productIDFromEDID)
        let attributeProductID = product?["ProductID"].flatMap(validProductID)
        let productID = rawProductID ?? attributeProductID

        let productName = (product?["ProductName"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            ?? rawEDID.flatMap(productNameFromEDID)

        guard manufacturer != nil
                || productID != nil
                || !(productName ?? "").isEmpty else {
            return nil
        }
        return MonitorEDIDIdentity(
            manufacturer: manufacturer,
            productID: productID,
            productName: productName,
            edidUUID: displayUUID.isEmpty ? nil : displayUUID)
    }

    // MARK: - Raw EDID

    private static func manufacturerFromEDID(_ data: Data) -> String? {
        guard data.count >= 10 else { return nil }
        // EDID 第 8/9 字节是大端 16 位厂商码；例如 XMI = 0x61A9 → 61 A9。
        let value = (UInt16(data[8]) << 8) | UInt16(data[9])
        return decodePNPManufacturer(value)
    }

    private static func productIDFromEDID(_ data: Data) -> Int? {
        guard data.count >= 12 else { return nil }
        return Int(data[10]) | (Int(data[11]) << 8)
    }

    private static func productNameFromEDID(_ data: Data) -> String? {
        guard data.count >= 128 else { return nil }
        // 基础块 54...125 是四个 18 字节 descriptor；0xFC 为产品名。
        for start in stride(from: 54, through: 108, by: 18) {
            guard start + 18 <= data.count, data[start + 3] == 0xFC else { continue }
            let bytes = data[(start + 5)..<(start + 18)]
                .prefix { $0 != 0x0A && $0 != 0x00 }
            let name = String(decoding: bytes, as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !name.isEmpty { return name }
        }
        return nil
    }

    // MARK: - DisplayAttributes

    private static func manufacturerFromAttributes(_ product: [String: Any]?) -> String? {
        guard let product else { return nil }
        if let raw = product["ManufacturerID"] as? String {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            if trimmed.count == 3,
               trimmed.allSatisfy({ $0.isASCII && $0.isLetter }) {
                return trimmed
            }
            if let value = pnpValue(fromHexTriplet: trimmed),
               let decoded = decodePNPManufacturer(value) {
                return decoded
            }
        }
        if let legacy = product["LegacyManufacturerID"] as? NSNumber,
           let decoded = decodePNPManufacturer(UInt16(truncatingIfNeeded: legacy.uint16Value)) {
            return decoded
        }
        if let name = product["ManufacturerName"] as? String {
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            if trimmed.count == 3,
               trimmed.allSatisfy({ $0.isASCII && $0.isLetter }) {
                return trimmed
            }
        }
        return nil
    }

    private static func validProductID(_ value: Any) -> Int? {
        let int: Int?
        if let number = value as? NSNumber {
            int = number.intValue
        } else if let string = value as? String {
            int = Int(string.trimmingCharacters(in: .whitespacesAndNewlines))
        } else {
            int = nil
        }
        guard let int, (0...0xFFFF).contains(int) else { return nil }
        return int
    }

    /// "00-10-fa" 形式的厂商 ID（EDID 原始字节顺序）。
    private static func pnpValue(fromHexTriplet raw: String) -> UInt16? {
        let parts = raw.split(separator: "-")
        guard parts.count == 3,
              parts.allSatisfy({ $0.count == 2 && UInt8($0, radix: 16) != nil }) else {
            return nil
        }
        let bytes = parts.compactMap { UInt8($0, radix: 16) }
        guard bytes.count == 3 else { return nil }
        // 该三段表示的前两字节组成大端 16 位 PnP 厂商码。
        return (UInt16(bytes[0]) << 8) | UInt16(bytes[1])
    }

    private static func decodePNPManufacturer(_ value: UInt16) -> String? {
        let codes = [
            (value >> 10) & 0x1F,
            (value >> 5) & 0x1F,
            value & 0x1F,
        ]
        guard codes.allSatisfy({ (1...26).contains($0) }) else { return nil }
        let characters = codes.compactMap {
            UnicodeScalar(UInt8(0x40 + $0))
        }
        guard characters.count == 3 else { return nil }
        return String(String.UnicodeScalarView(characters))
    }
}
