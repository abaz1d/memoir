import AudioToolbox
import AVFoundation
import CoreAudio

/// Daftar perangkat input langsung dari Core Audio (sumber yang sama dengan System Settings → Sound).
enum AudioDevices {
    struct Input {
        let uid: String
        let name: String
        let transport: UInt32
    }

    static func inputs() -> [Input] {
        var addr = address(kAudioHardwarePropertyDevices)
        let system = AudioObjectID(kAudioObjectSystemObject)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &addr, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(system, &addr, 0, nil, &size, &ids) == noErr else { return [] }

        return ids.compactMap { id in
            guard inputChannels(id) > 0,
                  let uid = string(id, kAudioDevicePropertyDeviceUID),
                  let name = string(id, kAudioObjectPropertyName),
                  AVCaptureDevice(uniqueID: uid) != nil   // hanya yang benar-benar bisa direkam
            else { return nil }
            return Input(uid: uid, name: name, transport: uint(id, kAudioDevicePropertyTransportType) ?? 0)
        }
    }

    static func defaultInputUID() -> String? {
        var addr = address(kAudioHardwarePropertyDefaultInputDevice)
        var id = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &id) == noErr,
              id != 0 else { return nil }
        return string(id, kAudioDevicePropertyDeviceUID)
    }

    /// Membaca sample rate nominal perangkat (mis. 16000 untuk Bluetooth HFP, 48000 untuk mic bawaan).
    static func nominalSampleRate(uid: String) -> Double? {
        guard let id = deviceID(forUID: uid) else { return nil }
        for scope in [kAudioObjectPropertyScopeInput, kAudioObjectPropertyScopeGlobal] {
            var addr = address(kAudioDevicePropertyNominalSampleRate, scope: scope)
            var rate: Float64 = 0
            var size = UInt32(MemoryLayout<Float64>.size)
            if AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &rate) == noErr, rate > 0 {
                return rate
            }
        }
        return nil
    }

    /// Membaca volume input (0...1) dan status apakah perangkat mendukung pengaturan gain input.
    static func inputVolumeState(uid: String) -> (volume: Float, canSet: Bool)? {
        guard let id = deviceID(forUID: uid) else { return nil }
        let targets = volumeTargets(for: id)
        guard !targets.isEmpty else { return nil }
        var values: [Float] = []
        var anySettable = false
        for target in targets {
            var addr = target
            if let v = float32(id, &addr) { values.append(v) }
            var settable = DarwinBoolean(false)
            if AudioObjectIsPropertySettable(id, &addr, &settable) == noErr, settable.boolValue {
                anySettable = true
            }
        }
        guard !values.isEmpty else { return nil }
        let avg = values.reduce(0, +) / Float(values.count)
        return (min(max(avg, 0), 1), anySettable)
    }

    @discardableResult
    static func setInputVolume(_ volume: Float, uid: String) -> Bool {
        guard let id = deviceID(forUID: uid) else { return false }
        let targets = volumeTargets(for: id)
        var clamped = Float32(min(max(volume, 0), 1))
        var wrote = false
        for target in targets {
            var addr = target
            var settable = DarwinBoolean(false)
            guard AudioObjectIsPropertySettable(id, &addr, &settable) == noErr, settable.boolValue else { continue }
            if AudioObjectSetPropertyData(id, &addr, 0, nil, UInt32(MemoryLayout<Float32>.size), &clamped) == noErr {
                wrote = true
            }
        }
        return wrote
    }

    /// Memantau perubahan volume input dari luar (mis. System Settings) dan mengembalikan closure untuk berhenti memantau.
    static func observeInputVolume(uid: String, handler: @escaping (Float) -> Void) -> (() -> Void)? {
        guard let id = deviceID(forUID: uid) else { return nil }
        let block: AudioObjectPropertyListenerBlock = { _, _ in
            if let state = inputVolumeState(uid: uid) {
                handler(state.volume)
            }
        }
        // Pantau semua kanal: sebagian mic hanya mengubah volume per kanal, bukan elemen main.
        var added: [AudioObjectPropertyAddress] = []
        for target in volumeTargets(for: id) {
            var addr = target
            if AudioObjectAddPropertyListenerBlock(id, &addr, .main, block) == noErr { added.append(target) }
        }
        guard !added.isEmpty else { return nil }
        return {
            for target in added {
                var removeAddr = target
                AudioObjectRemovePropertyListenerBlock(id, &removeAddr, .main, block)
            }
        }
    }

    /// Panggil `handler` (di main queue) setiap perangkat dicolok/dicabut atau input default berubah.
    static func observeChanges(_ handler: @escaping () -> Void) {
        for selector in [kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultInputDevice] {
            var addr = address(selector)
            AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &addr, .main) { _, _ in
                handler()
            }
        }
    }

    /// Ikon SF Symbol sesuai jenis perangkat.
    static func icon(for input: Input) -> String {
        let name = input.name.lowercased()
        if name.contains("airpods") { return "airpods" }
        if name.contains("iphone") { return "iphone" }
        switch input.transport {
        case kAudioDeviceTransportTypeBuiltIn: return "laptopcomputer"
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: return "headphones"
        case kAudioDeviceTransportTypeUSB: return "cable.connector"
        case kAudioDeviceTransportTypeVirtual, kAudioDeviceTransportTypeAggregate: return "waveform"
        default: return "mic"
        }
    }

    // MARK: - Helper

    private static func address(_ selector: AudioObjectPropertySelector,
                                scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
                                element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: element)
    }

    private static func deviceID(forUID uid: String) -> AudioDeviceID? {
        var addr = address(kAudioHardwarePropertyDevices)
        let system = AudioObjectID(kAudioObjectSystemObject)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &addr, 0, nil, &size) == noErr, size > 0 else { return nil }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(system, &addr, 0, nil, &size, &ids) == noErr else { return nil }
        return ids.first { string($0, kAudioDevicePropertyDeviceUID) == uid }
    }

    private static func volumeTargets(for id: AudioDeviceID) -> [AudioObjectPropertyAddress] {
        // Utamakan VolumeScalar per elemen (main + tiap kanal): ini yang diubah slider System Settings
        // untuk mic bawaan dan kebanyakan mic USB.
        let channels = max(inputChannels(id), 1)
        let elements = [kAudioObjectPropertyElementMain] + (1...channels).map { AudioObjectPropertyElement($0) }
        let scalars: [AudioObjectPropertyAddress] = elements.compactMap { element in
            var addr = address(kAudioDevicePropertyVolumeScalar, scope: kAudioObjectPropertyScopeInput, element: element)
            return AudioObjectHasProperty(id, &addr) ? addr : nil
        }
        if !scalars.isEmpty { return scalars }
        var virtual = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, scope: kAudioObjectPropertyScopeInput)
        return AudioObjectHasProperty(id, &virtual) ? [virtual] : []
    }

    private static func float32(_ id: AudioDeviceID, _ addr: inout AudioObjectPropertyAddress) -> Float? {
        var value: Float32 = 0
        var size = UInt32(MemoryLayout<Float32>.size)
        guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &value) == noErr else { return nil }
        return value
    }

    private static func inputChannels(_ id: AudioDeviceID) -> Int {
        var addr = address(kAudioDevicePropertyStreamConfiguration, scope: kAudioObjectPropertyScopeInput)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &addr, 0, nil, &size) == noErr, size > 0 else { return 0 }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, raw) == noErr else { return 0 }
        let list = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        return list.reduce(0) { $0 + Int($1.mNumberChannels) }
    }

    private static func string(_ id: AudioDeviceID, _ selector: AudioObjectPropertySelector) -> String? {
        var addr = address(selector)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let status = withUnsafeMutablePointer(to: &value) { AudioObjectGetPropertyData(id, &addr, 0, nil, &size, $0) }
        guard status == noErr, let value else { return nil }
        return value.takeRetainedValue() as String
    }

    private static func uint(_ id: AudioDeviceID, _ selector: AudioObjectPropertySelector) -> UInt32? {
        var addr = address(selector)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &value) == noErr else { return nil }
        return value
    }
}
