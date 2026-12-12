import Foundation

// Latest measured spectrum, without ObservableObject or main-queue publications.
final class SpectrumFeed {
    private let lock = NSLock()
    private var frame = [Float](repeating: 0, count: 72)
    private var publishedAt: TimeInterval = 0

    func publish(_ values: [Float], now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        lock.lock()
        frame = values
        publishedAt = now
        lock.unlock()
    }

    func read(now: TimeInterval, previous: [Float]) -> [Float] {
        guard lock.try() else { return previous }
        defer { lock.unlock() }
        return now - publishedAt > 0.25 ? [Float](repeating: 0, count: 72) : frame
    }
}

// Bounded PCM bridge: producer never waits, never allocates a new sample array,
// and drops oldest samples if analysis falls behind.
final class SpectrumPCMBridge {
    static let capacity = 8192
    private let lock = NSLock()
    private var ring = [Float](repeating: 0, count: capacity)
    private var writeIndex = 0
    private var pending = 0
    private var rate: Double = 0

    func push(_ samples: UnsafePointer<Float>, count: Int, stride: Int, rate: Double) {
        guard count > 0, stride > 0, rate > 0, lock.try() else { return }
        defer { lock.unlock() }
        if self.rate != rate {
            pending = 0
            writeIndex = 0
            self.rate = rate
        }
        let start = max(0, count - Self.capacity)
        for i in start..<count {
            ring[writeIndex] = samples[i * stride]
            writeIndex = (writeIndex + 1) & (Self.capacity - 1)
        }
        pending = min(Self.capacity, pending + count - start)
    }

    func drain(into destination: inout [Float]) -> (count: Int, rate: Double) {
        lock.lock()
        defer { lock.unlock() }
        let count = min(pending, destination.count)
        let start = (writeIndex - count + Self.capacity) & (Self.capacity - 1)
        for i in 0..<count { destination[i] = ring[(start + i) & (Self.capacity - 1)] }
        pending = 0
        return (count, rate)
    }
}
