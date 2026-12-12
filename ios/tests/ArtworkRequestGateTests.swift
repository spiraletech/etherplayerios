import Foundation

@main
struct ArtworkRequestGateTests {
    static func main() {
        func check(_ condition: Bool, _ label: String) {
            if !condition { fatalError(label) }
            print("PASS: " + label)
        }
        let a = UUID(), b = UUID()
        var gate = ArtworkRequestGate()
        check(!gate.isPending(for: a), "Initially idle")
        var repeated = true
        for _ in 0..<30 {
            let token = gate.begin(for: a)
            repeated = repeated && gate.isPending(for: a) && gate.finish(for: a, token: token) && !gate.isPending(for: a)
        }
        check(repeated, "30 sequential artwork replacements release state")
        let old = gate.begin(for: a), latest = gate.begin(for: a)
        check(!gate.finish(for: a, token: old) && gate.isPending(for: a), "Stale callback cannot clear active selection")
        check(gate.finish(for: a, token: latest) && !gate.isPending(for: a), "Newest selection wins")
        check(!gate.finish(for: a, token: latest), "Duplicate callback ignored")
        let cancelled = gate.begin(for: a)
        gate.cancel(for: a)
        check(!gate.isPending(for: a) && !gate.finish(for: a, token: cancelled), "Cancellation and timeout release state")
        let first = gate.begin(for: a), other = gate.begin(for: b)
        check(gate.finish(for: b, token: other) && gate.isPending(for: a), "Different track requests independent")
        check(gate.finish(for: a, token: first) && !gate.isPending(for: a), "Original track identity preserved")
        let timedOut = gate.begin(for: a)
        check(gate.finish(for: a, token: timedOut), "Timeout completes request")
        let retry = gate.begin(for: a)
        check(!gate.finish(for: a, token: timedOut) && gate.finish(for: a, token: retry), "Retry survives late timed-out provider")
    }
}
