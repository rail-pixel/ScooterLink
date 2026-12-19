import Foundation

/// Short generated beeps for handlebar feedback (no sound files in the app).
enum ToneWAV {
    /// 16-bit mono WAV of (frequency, seconds) segments; frequency 0 = silence. Short fades avoid clicks.
    static func make(_ segments: [(Double, Double)], rate: Double = 44_100) -> Data {
        var samples: [Int16] = []
        for (frequency, seconds) in segments {
            let count = Int(seconds * rate)
            let fade = min(count / 4, Int(0.004 * rate))
            for i in 0..<count {
                var amplitude = frequency == 0 ? 0 : sin(2 * .pi * frequency * Double(i) / rate) * 0.6
                if i < fade { amplitude *= Double(i) / Double(fade) }
                if i > count - fade { amplitude *= Double(count - i) / Double(fade) }
                samples.append(Int16(amplitude * Double(Int16.max)))
            }
        }
        var data = Data()
        func put<T: FixedWidthInteger>(_ v: T) { withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) } }
        let byteCount = UInt32(samples.count * 2)
        data.append(contentsOf: Array("RIFF".utf8)); put(UInt32(36) + byteCount)
        data.append(contentsOf: Array("WAVEfmt ".utf8)); put(UInt32(16)); put(UInt16(1)); put(UInt16(1))
        put(UInt32(rate)); put(UInt32(rate * 2)); put(UInt16(2)); put(UInt16(16))
        data.append(contentsOf: Array("data".utf8)); put(byteCount)
        for s in samples { put(s) }
        return data
    }
}
