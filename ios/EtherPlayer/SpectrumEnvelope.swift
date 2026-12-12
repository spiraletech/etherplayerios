import Foundation

// Display-only port of Scalpel/Surgery LiveSpectrumEnvelope.
// EtherPlayer's normalized dB display [0,1] is affine to its dB range,
// so the same asymmetric exponential envelope applies directly.
enum SpectrumEnvelope {
    static let releaseSeconds = 0.18

    static func update(_ shown: inout [Float], target: [Float], elapsed: Double) {
        guard shown.count == target.count else { return }
        let dt = elapsed.isFinite ? min(0.2, max(0.001, elapsed)) : 1.0 / 60.0
        let keep = Float(exp(-dt / releaseSeconds))
        for i in shown.indices {
            let requested = target[i].isFinite ? min(1, max(0, target[i])) : 0
            let current = shown[i].isFinite ? min(1, max(0, shown[i])) : 0
            let value = requested >= current ? requested : requested + (current - requested) * keep
            shown[i] = value < 0.001 ? 0 : value
        }
    }
}
