import Foundation

@main
struct SpectrumFeedTests {
    static func main() {
        func check(_ condition: Bool, _ message: String) {
            if !condition { fatalError(message) }
            print("PASS: " + message)
        }
        let bridge = SpectrumPCMBridge()
        var out = [Float](repeating: 0, count: SpectrumPCMBridge.capacity)
        let input: [Float] = [1, 99, 2, 99, 3, 99]
        input.withUnsafeBufferPointer { bridge.push($0.baseAddress!, count: 3, stride: 2, rate: 48000) }
        let first = bridge.drain(into: &out)
        check(first.count == 3 && first.rate == 48000 && Array(out.prefix(3)) == [1,2,3], "Interleaved input copies in order")
        check(bridge.drain(into: &out).count == 0, "Drain consumes samples")
        let large = (0..<9000).map { Float($0) }
        large.withUnsafeBufferPointer { bridge.push($0.baseAddress!, count: large.count, stride: 1, rate: 48000) }
        check(bridge.drain(into: &out).count == 8192 && out.first == 808 && out.last == 8999, "Overflow retains newest PCM")
        input.withUnsafeBufferPointer { bridge.push($0.baseAddress!, count: 3, stride: 2, rate: 48000) }
        input.withUnsafeBufferPointer { bridge.push($0.baseAddress!, count: 3, stride: 2, rate: 44100) }
        let changed = bridge.drain(into: &out)
        check(changed.count == 3 && changed.rate == 44100, "Rate change resets pending PCM")
        let feed = SpectrumFeed()
        let high = [Float](repeating: 1, count: 72)
        let low = [Float](repeating: 0, count: 72)
        feed.publish(high, now: 10)
        check(feed.read(now: 10.1, previous: low) == high, "Latest measurement")
        check(feed.read(now: 10.5, previous: high) == low, "Stale telemetry decays to silence")
    }
}
