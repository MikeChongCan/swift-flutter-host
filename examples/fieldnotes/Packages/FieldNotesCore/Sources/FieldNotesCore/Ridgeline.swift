import Foundation

/// The mountains behind an entry without a photo. The same entry always gets the same skyline, on every platform.
public struct Ridgeline: Equatable, Sendable {
    public enum Light: Equatable, Sendable {
        case night, dawn, day, dusk

        public init(hour: Int) {
            switch hour {
            case 5..<9: self = .dawn
            case 9..<17: self = .day
            case 17..<21: self = .dusk
            default: self = .night
            }
        }
    }

    /// From the far ridge to the near one. Each value is a height from 0 to 1 at an even step across the picture.
    public let layers: [[Double]]
    public let light: Light
    /// Where the sun or the moon stands, as fractions of the width and the height.
    public let skyBody: (x: Double, y: Double)

    public init(id: UUID, startedAt: Date, elevationGain: Double, calendar: Calendar, layerCount: Int = 4, samples: Int = 48) {
        var random = SeededRandom(seed: id)
        // A day with much climbing gets a steeper picture.
        let drama = 0.35 + 0.65 * min(1, max(0, elevationGain) / 1500)
        light = Light(hour: calendar.component(.hour, from: startedAt))
        skyBody = (x: 0.15 + 0.7 * random.next(), y: 0.16 + 0.2 * random.next())
        layers = (0..<layerCount).map { layer in
            let depth = Double(layer) / Double(max(1, layerCount - 1))
            let base = 0.62 - 0.44 * depth
            let height = (0.3 - 0.14 * depth) * drama
            let waves = (1...4).map { octave in
                (frequency: Double(octave) * (1 + random.next()), phase: random.next() * 2 * .pi, weight: 1 / Double(octave))
            }
            let total = waves.reduce(0) { $0 + $1.weight }
            return (0..<samples).map { sample in
                let x = Double(sample) / Double(samples - 1)
                let sum = waves.reduce(0) { $0 + $1.weight * sin($1.frequency * x * 2 * .pi + $1.phase) }
                return min(1, max(0, base + height * sum / total))
            }
        }
    }

    public static func == (left: Ridgeline, right: Ridgeline) -> Bool {
        left.layers == right.layers && left.light == right.light && left.skyBody == right.skyBody
    }
}

/// SplitMix64. `hashValue` differs on every launch, so it cannot seed a picture.
struct SeededRandom {
    private var state: UInt64

    init(seed: UUID) {
        let bytes = seed.uuid
        state = [bytes.0, bytes.1, bytes.2, bytes.3, bytes.4, bytes.5, bytes.6, bytes.7,
                 bytes.8, bytes.9, bytes.10, bytes.11, bytes.12, bytes.13, bytes.14, bytes.15]
            .reduce(0xcbf2_9ce4_8422_2325) { ($0 ^ UInt64($1)) &* 0x100_0000_01b3 }
    }

    /// From 0 up to 1.
    mutating func next() -> Double {
        state &+= 0x9e37_79b9_7f4a_7c15
        var z = state
        z = (z ^ (z >> 30)) &* 0xbf58_476d_1ce4_e5b9
        z = (z ^ (z >> 27)) &* 0x94d0_49bb_1331_11eb
        return Double((z ^ (z >> 31)) >> 11) / Double(1 << 53)
    }
}
