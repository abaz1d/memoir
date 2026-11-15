import AppKit

/// Bunyi singkat pembeda status mute (nada turun) dan unmute (nada naik).
@MainActor
enum MuteSound {
    private static let mutedSound = makeSound(freqs: [659.25, 440.0], fallback: "Pop")
    private static let unmutedSound = makeSound(freqs: [523.25, 659.25], fallback: "Tink")

    static func play(muted: Bool) {
        let sound = muted ? mutedSound : unmutedSound
        mutedSound?.stop()
        unmutedSound?.stop()
        sound?.play()
    }

    private static func makeSound(freqs: [Double], fallback: NSSound.Name) -> NSSound? {
        NSSound(data: chimeWAV(freqs: freqs)) ?? NSSound(named: fallback)
    }

    private static func chimeWAV(freqs: [Double]) -> Data {
        let rate = 44_100.0
        let toneSamples = Int(rate * 0.065)
        var pcm = [Int16]()
        pcm.reserveCapacity(toneSamples * freqs.count)
        for f in freqs {
            for i in 0..<toneSamples {
                let t = Double(i) / rate
                let env = sin(.pi * Double(i) / Double(toneSamples))
                let sample = sin(2 * .pi * f * t) * env * 0.22
                pcm.append(Int16(sample * Double(Int16.max)).littleEndian)
            }
        }
        var data = Data()
        func appendU32(_ v: UInt32) { var le = v.littleEndian; data.append(Data(bytes: &le, count: 4)) }
        func appendU16(_ v: UInt16) { var le = v.littleEndian; data.append(Data(bytes: &le, count: 2)) }
        let byteCount = UInt32(pcm.count * 2)
        data.append(contentsOf: "RIFF".utf8)
        appendU32(36 + byteCount)
        data.append(contentsOf: "WAVEfmt ".utf8)
        appendU32(16)
        appendU16(1)
        appendU16(1)
        appendU32(44_100)
        appendU32(88_200)
        appendU16(2)
        appendU16(16)
        data.append(contentsOf: "data".utf8)
        appendU32(byteCount)
        pcm.withUnsafeBufferPointer { buf in
            if let base = buf.baseAddress {
                data.append(UnsafeBufferPointer(start: UnsafeRawPointer(base).assumingMemoryBound(to: UInt8.self),
                                                count: Int(byteCount)))
            }
        }
        return data
    }
}
