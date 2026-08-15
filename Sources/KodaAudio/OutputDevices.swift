import Foundation
import CoreAudio
import AudioToolbox

/// Thin wrappers over the CoreAudio HAL property API, ported from the output-device probe.
enum HAL {

    static func addr(_ selector: AudioObjectPropertySelector,
                     _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
                     _ element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain)
    -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: element)
    }

    static func dataSize(_ object: AudioObjectID, _ address: AudioObjectPropertyAddress) -> UInt32? {
        var a = address
        var size: UInt32 = 0
        return AudioObjectGetPropertyDataSize(object, &a, 0, nil, &size) == noErr ? size : nil
    }

    static func value<T>(_ object: AudioObjectID,
                         _ address: AudioObjectPropertyAddress,
                         _ zero: T) -> T? {
        var a = address
        var v = zero
        var size = UInt32(MemoryLayout<T>.size)
        return AudioObjectGetPropertyData(object, &a, 0, nil, &size, &v) == noErr ? v : nil
    }

    static func string(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var a = addr(selector)
        var cf: CFString?
        var size = UInt32(MemoryLayout<CFString?>.size)
        let status = withUnsafeMutablePointer(to: &cf) { pointer -> OSStatus in
            AudioObjectGetPropertyData(object, &a, 0, nil, &size, pointer)
        }
        guard status == noErr, let cf else { return nil }
        return cf as String
    }

    static func array<T>(_ object: AudioObjectID,
                         _ address: AudioObjectPropertyAddress,
                         _ zero: T) -> [T] {
        guard let size = dataSize(object, address), size > 0 else { return [] }
        var out = [T](repeating: zero, count: Int(size) / MemoryLayout<T>.size)
        var a = address
        var sz = size
        let status = out.withUnsafeMutableBytes { raw -> OSStatus in
            guard let base = raw.baseAddress else { return OSStatus(-1) }
            return AudioObjectGetPropertyData(object, &a, 0, nil, &sz, base)
        }
        return status == noErr ? out : []
    }

    // MARK: - Devices

    static func allDeviceIDs() -> [AudioDeviceID] {
        array(AudioObjectID(kAudioObjectSystemObject),
              addr(kAudioHardwarePropertyDevices),
              AudioDeviceID(0))
    }

    static func defaultOutputDeviceID() -> AudioDeviceID {
        value(AudioObjectID(kAudioObjectSystemObject),
              addr(kAudioHardwarePropertyDefaultOutputDevice),
              AudioDeviceID(0)) ?? 0
    }

    static func outputChannelCount(_ device: AudioDeviceID) -> Int {
        var a = addr(kAudioDevicePropertyStreamConfiguration, kAudioDevicePropertyScopeOutput)
        guard let size = dataSize(device, a), size > 0 else { return 0 }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: 16)
        defer { raw.deallocate() }
        var sz = size
        guard AudioObjectGetPropertyData(device, &a, 0, nil, &sz, raw) == noErr else { return 0 }
        let list = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        return list.reduce(0) { $0 + Int($1.mNumberChannels) }
    }

    static func nominalSampleRate(_ device: AudioDeviceID) -> Double {
        value(device, addr(kAudioDevicePropertyNominalSampleRate), Double(0)) ?? 0
    }

    static func availableNominalRates(_ device: AudioDeviceID) -> [AudioValueRange] {
        array(device,
              addr(kAudioDevicePropertyAvailableNominalSampleRates,
                   kAudioDevicePropertyScopeOutput),
              AudioValueRange(mMinimum: 0, mMaximum: 0))
    }

    /// Devices report both discrete rates (min == max) and continuous ranges, and they
    /// report them with floating-point slop — 44100.000000001 is common enough that an
    /// equality test silently drops 44.1 kHz.
    static func rateSupported(_ rate: Double, in ranges: [AudioValueRange]) -> Bool {
        let tolerance = 0.5
        return ranges.contains { rate >= $0.mMinimum - tolerance && rate <= $0.mMaximum + tolerance }
    }

    @discardableResult
    static func setNominalSampleRate(_ device: AudioDeviceID, _ rate: Double) -> Bool {
        var address = addr(kAudioDevicePropertyNominalSampleRate)
        var value = rate
        let status = AudioObjectSetPropertyData(
            device, &address, 0, nil, UInt32(MemoryLayout<Double>.size), &value)
        return status == noErr
    }

    /// Every device that can play audio, in HAL order, with the system default first.
    static func outputDevices() -> [(id: AudioDeviceID, name: String, uid: String)] {
        let fallback = defaultOutputDeviceID()
        let devices = allDeviceIDs().compactMap { device -> (id: AudioDeviceID, name: String, uid: String)? in
            guard outputChannelCount(device) > 0 else { return nil }
            guard let uid = string(device, kAudioDevicePropertyDeviceUID) else { return nil }
            let name = string(device, kAudioObjectPropertyName) ?? "Unknown output"
            return (id: device, name: name, uid: uid)
        }
        guard let defaultIndex = devices.firstIndex(where: { $0.id == fallback }) else { return devices }
        var ordered = devices
        ordered.insert(ordered.remove(at: defaultIndex), at: 0)
        return ordered
    }

    static func deviceID(forUID uid: String) -> AudioDeviceID? {
        allDeviceIDs().first { string($0, kAudioDevicePropertyDeviceUID) == uid }
    }

    static func uid(forDeviceID device: AudioDeviceID) -> String? {
        string(device, kAudioDevicePropertyDeviceUID)
    }
}
