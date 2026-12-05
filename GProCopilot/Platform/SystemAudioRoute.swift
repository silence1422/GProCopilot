import CoreAudio
import Foundation

/// 当前系统音频输出路由信息。
struct AudioOutputRoute: Equatable, Sendable {
    let id: AudioDeviceID
    let name: String
}

/// CoreAudio 默认输出设备查询与显示器名称匹配。
enum SystemAudioRoute {
    /// 查询当前默认音频输出设备；不可用时返回 nil。
    static func defaultOutput() -> AudioOutputRoute? {
        guard let deviceID: AudioDeviceID = readProperty(
            objectID: AudioObjectID(kAudioObjectSystemObject),
            selector: kAudioHardwarePropertyDefaultOutputDevice
        ), deviceID != AudioDeviceID(kAudioObjectUnknown) else {
            return nil
        }

        guard let cfName: Unmanaged<CFString> = readProperty(
            objectID: deviceID,
            selector: kAudioObjectPropertyName
        ) else {
            return nil
        }

        return AudioOutputRoute(id: deviceID, name: cfName.takeRetainedValue() as String)
    }

    static func defaultOutputName() -> String? {
        defaultOutput()?.name
    }

    /// 判断输出设备名是否匹配目标显示器关键字集合（复用 `MonitorAutoMatch`）。
    static func matches(outputName: String?, keywords: [String]) -> Bool {
        MonitorAutoMatch.matches(outputName, keywords: keywords)
    }

    static func defaultOutputMatches(keywords: [String]) -> Bool {
        matches(outputName: defaultOutputName(), keywords: keywords)
    }

    // MARK: - 泛型 CoreAudio 属性读取

    private static func readProperty<T>(
        objectID: AudioObjectID,
        selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
        element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain
    ) -> T? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: scope,
            mElement: element
        )
        var size = UInt32(MemoryLayout<T>.size)
        let buffer = UnsafeMutableRawPointer.allocate(
            byteCount: Int(size),
            alignment: MemoryLayout<T>.alignment
        )
        defer { buffer.deallocate() }
        buffer.initializeMemory(as: UInt8.self, repeating: 0, count: Int(size))

        let status = AudioObjectGetPropertyData(objectID, &address, 0, nil, &size, buffer)
        guard status == noErr else { return nil }
        return buffer.load(as: T.self)
    }
}
