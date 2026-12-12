import Foundation

@main
struct SpectrumEnvelopeTests {
    static func main() {
        func check(_ condition: Bool, _ message: String) {
            if !condition { fatalError(message) }
        }
        var frame = Array(repeating: Float(0), count: 72)
        let high = Array(repeating: Float(1), count: 72)
        let low = Array(repeating: Float(0), count: 72)
        SpectrumEnvelope.update(&frame, target: high, elapsed: 0.01)
        check(frame == high, "Immediate rise across all bands")
        SpectrumEnvelope.update(&frame, target: low, elapsed: 0.18)
        check(abs(frame[0] - Float(exp(-1.0))) < 0.00001, "180ms exponential release")
        var short = high
        var long = high
        for _ in 0..<18 { SpectrumEnvelope.update(&short, target: low, elapsed: 0.01) }
        for _ in 0..<3 { SpectrumEnvelope.update(&long, target: low, elapsed: 0.06) }
        check(abs(short[0] - long[0]) < 0.00001, "Release is independent of callback cadence")
        SpectrumEnvelope.update(&frame, target: high, elapsed: 0.01)
        check(frame == high, "New transient overrides decay")
        SpectrumEnvelope.update(&frame, target: Array(repeating: Float.nan, count: 72), elapsed: 0.01)
        check(frame.allSatisfy { $0.isFinite && $0 >= 0 && $0 <= 1 }, "Non-finite input remains bounded")
        for _ in 0..<100 { SpectrumEnvelope.update(&frame, target: low, elapsed: 0.02) }
        check(frame == low, "Silence eventually settles to zero")
        print("Spectrum envelope: 6 checks PASS")
    }
}
