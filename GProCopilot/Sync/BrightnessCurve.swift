import Foundation

/// Luminance envelope declared by a display's EDID, decoded by macOS.
///
/// Values are in nits. `maxFrameAverageNits` is the SDR white anchor; `maxNits`
/// is the peak (HDR highlights) and is intentionally not used for SDR mapping.
public struct DisplayLuminanceProfile: Codable, Equatable {
    public var displayUUID: String
    public var productName: String
    public var maxNits: Double
    public var maxFrameAverageNits: Double
    public var minNits: Double
    public var supportsBacklightControl: Bool

    public init(displayUUID: String, productName: String, maxNits: Double,
                maxFrameAverageNits: Double, minNits: Double,
                supportsBacklightControl: Bool) {
        self.displayUUID = displayUUID
        self.productName = productName
        self.maxNits = maxNits
        self.maxFrameAverageNits = maxFrameAverageNits
        self.minNits = minNits
        self.supportsBacklightControl = supportsBacklightControl
    }

    public static let fallback = DisplayLuminanceProfile(
        displayUUID: "", productName: "", maxNits: 1015.24,
        maxFrameAverageNits: 603.66, minNits: 0, supportsBacklightControl: false)
}

public struct BrightnessSample: Codable, Equatable {
    public var internalBrightness: Double
    public var backlight: Int

    public init(internalBrightness: Double, backlight: Int) {
        self.internalBrightness = internalBrightness
        self.backlight = backlight
    }
}

public enum BrightnessSampleSource: String, Codable {
    case user
    case remote
}

public enum BrightnessBucket: String, Codable {
    case sdr
    case hdr
}

public enum BrightnessCurve {
    public static let internalSDRMaxNits = 500.0

    /// 内置 SDR 感知对齐默认锚点（内建屏 0...1 -> 外接 Mini-LED 背光 1...100）。
    public static let defaultSDRAnchors: [(x: Double, y: Double)] = [
        (0.00, 5),
        (0.25, 18),
        (0.50, 42),
        (0.75, 72),
        (1.00, 100),
    ]

    /// 内置 HDR 感知对齐默认锚点（适配 HDR 动态范围）。
    public static let defaultHDRAnchors: [(x: Double, y: Double)] = [
        (0.00, 10),
        (0.25, 28),
        (0.50, 55),
        (0.75, 80),
        (1.00, 100),
    ]

    public static func defaultAnchors(for bucket: BrightnessBucket) -> [(x: Double, y: Double)] {
        switch bucket {
        case .sdr: return defaultSDRAnchors
        case .hdr: return defaultHDRAnchors
        }
    }

    /// 按 SDR/HDR 分桶计算内置默认感知曲线输出。
    public static func defaultBacklight(for brightness: Double,
                                        bucket: BrightnessBucket) -> Double {
        let b = clampDouble(brightness, 0, 1)
        return clampDouble(
            BrightnessCurveModel.evaluateSpline(b, points: defaultAnchors(for: bucket)),
            1, 100
        )
    }

    /// SDR 亮度估算模型：0...0.5 线性映射到 140 nits，之后对数映射到 maxNits。
    public static func sdrBrightnessToNits(_ brightness: Double, maxNits: Double) -> Double {
        let b = min(max(brightness, 0), 1)
        guard b > 0 else { return 0 }
        if b <= 0.5 { return b * 280 }
        let t = (b - 0.5) / 0.5
        return 140 * pow(max(maxNits, 140) / 140, t)
    }

    public static func nitsToBacklight(_ nits: Double, minNits: Double, maxNits: Double) -> Double {
        guard maxNits > minNits else { return 1 }
        return 1 + 99 * (nits - minNits) / (maxNits - minNits)
    }

    /// 以 EDID 帧平均亮度为 SDR 白点、0 nits 为下界的解析映射。
    public static func defaultBacklight(for brightness: Double,
                                        profile: DisplayLuminanceProfile) -> Double {
        let maxNits = max(profile.maxFrameAverageNits, 1)
        let nits = sdrBrightnessToNits(brightness, maxNits: internalSDRMaxNits)
        return clampDouble(nitsToBacklight(nits, minNits: 0, maxNits: maxNits), 1, 100)
    }
}

public struct BrightnessCurveModel: Codable, Equatable {
    public var samples: [BrightnessSample]

    /// 合并/替换邻近校准点的内建亮度窗口宽度。
    private static let sampleMergeWindow = 0.03
    /// 屏蔽与用户校准点过于接近的默认锚点窗口。
    private static let anchorReplaceWindow = 0.06

    public init(samples: [BrightnessSample] = []) {
        self.samples = samples
    }

    public var calibratedPointCount: Int { samples.count }
    public var isDefaultCurve: Bool { samples.isEmpty }

    public func backlight(for internalBrightness: Double,
                          bucket: BrightnessBucket = .sdr,
                          profile: DisplayLuminanceProfile = .fallback) -> Int {
        let b = clampDouble(internalBrightness, 0, 1)
        let anchors = BrightnessCurve.defaultAnchors(for: bucket)
        guard !samples.isEmpty else {
            return Int(clampDouble(Self.evaluateSpline(b, points: anchors), 1, 100).rounded())
        }
        let value = Self.interpolated(b, samples: samples, defaultAnchors: anchors)
        return Int(clampDouble(value, 1, 100).rounded())
    }

    public mutating func addSample(internalBrightness: Double, backlight: Int,
                                   profile: DisplayLuminanceProfile = .fallback) {
        let b = clampDouble(internalBrightness, 0, 1)
        let pct = min(max(backlight, 1), 100)
        samples.removeAll { abs($0.internalBrightness - b) < Self.sampleMergeWindow }
        samples.append(BrightnessSample(internalBrightness: b, backlight: pct))
        samples.sort { $0.internalBrightness < $1.internalBrightness }

        // 以最新校准点为锚执行单调不减约束：低内建亮度不高于新点，高内建亮度不低于新点。
        for i in samples.indices {
            if samples[i].internalBrightness < b, samples[i].backlight > pct {
                samples[i].backlight = pct
            } else if samples[i].internalBrightness > b, samples[i].backlight < pct {
                samples[i].backlight = pct
            }
        }
    }

    public mutating func reset() {
        samples.removeAll()
    }

    // MARK: - Monotone cubic Hermite (Fritsch–Carlson)

    private static func interpolated(_ x: Double,
                                     samples: [BrightnessSample],
                                     defaultAnchors: [(x: Double, y: Double)]) -> Double {
        let sortedSamples = samples
            .map { (x: clampDouble($0.internalBrightness, 0, 1), y: Double(min(max($0.backlight, 1), 100))) }
            .sorted { $0.x < $1.x }

        var points: [(x: Double, y: Double)] = sortedSamples
        for anchor in defaultAnchors {
            let tooClose = sortedSamples.contains { abs($0.x - anchor.x) < anchorReplaceWindow }
            guard !tooClose else { continue }
            var y = anchor.y
            // 对默认锚点施加单调边界，保证所有控制点单调不减且校准点不被扭曲。
            if let leftMax = sortedSamples.last(where: { $0.x < anchor.x })?.y {
                y = max(y, leftMax)
            }
            if let rightMin = sortedSamples.first(where: { $0.x > anchor.x })?.y {
                y = min(y, rightMin)
            }
            points.append((x: anchor.x, y: y))
        }
        points.sort { $0.x < $1.x }
        return evaluateSpline(x, points: points)
    }

    static func evaluateSpline(_ x: Double,
                               points: [(x: Double, y: Double)]) -> Double {
        guard points.count >= 2 else { return points.first?.y ?? 0 }
        let count = points.count
        var h = [Double](repeating: 0, count: count - 1)
        var delta = [Double](repeating: 0, count: count - 1)
        for i in 0..<(count - 1) {
            h[i] = points[i + 1].x - points[i].x
            delta[i] = h[i] == 0 ? 0 : (points[i + 1].y - points[i].y) / h[i]
        }

        var m = [Double](repeating: 0, count: count)
        m[0] = delta[0]
        m[count - 1] = delta[count - 2]
        for i in 1..<(count - 1) {
            m[i] = delta[i - 1] * delta[i] <= 0 ? 0 : (delta[i - 1] + delta[i]) / 2
        }
        for i in 0..<(count - 1) {
            if delta[i] == 0 {
                m[i] = 0
                m[i + 1] = 0
            } else {
                let a = m[i] / delta[i]
                let b = m[i + 1] / delta[i]
                let sum = a * a + b * b
                if sum > 9 {
                    let scale = 3 / sqrt(sum)
                    m[i] = scale * a * delta[i]
                    m[i + 1] = scale * b * delta[i]
                }
            }
        }

        var segment = 0
        while segment < count - 2 && x > points[segment + 1].x { segment += 1 }
        let t = h[segment] == 0 ? 0 : (x - points[segment].x) / h[segment]
        let t2 = t * t
        let t3 = t2 * t
        let h00 = 2 * t3 - 3 * t2 + 1
        let h10 = t3 - 2 * t2 + t
        let h01 = -2 * t3 + 3 * t2
        let h11 = t3 - t2
        return h00 * points[segment].y
            + h10 * h[segment] * m[segment]
            + h01 * points[segment + 1].y
            + h11 * h[segment] * m[segment + 1]
    }
}

public struct BrightnessCurveStore: Codable, Equatable {
    /// displayUUID -> bucket raw value -> learned samples
    public var displays: [String: [String: [BrightnessSample]]]

    public init(displays: [String: [String: [BrightnessSample]]] = [:]) {
        self.displays = displays
    }

    public func curve(uuid: String, bucket: BrightnessBucket) -> BrightnessCurveModel {
        BrightnessCurveModel(samples: displays[uuid]?[bucket.rawValue] ?? [])
    }

    public mutating func setCurve(_ model: BrightnessCurveModel, uuid: String,
                                  bucket: BrightnessBucket) {
        var entry = displays[uuid] ?? [:]
        entry[bucket.rawValue] = model.samples
        displays[uuid] = entry
    }

    public mutating func reset(uuid: String) {
        displays[uuid] = nil
    }
}

private func clampDouble(_ value: Double, _ lower: Double, _ upper: Double) -> Double {
    min(max(value, lower), upper)
}
