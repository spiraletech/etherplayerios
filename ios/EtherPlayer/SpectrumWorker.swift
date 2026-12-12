import Foundation

// PrismLab-inspired separation: audio tap copies PCM, worker measures,
// display refresh consumes the latest measurement independently.
final class SpectrumWorker {
    private let bridge = SpectrumPCMBridge()
    private let analyzer = FFTAnalyzer()
    private let feed: SpectrumFeed
    private let queue = DispatchQueue(label: "com.ethertech.spectrum", qos: .userInitiated)
    private let signal: DispatchSourceUserDataAdd
    private var scratch = [Float](repeating: 0, count: SpectrumPCMBridge.capacity)

    init(feed: SpectrumFeed) {
        self.feed = feed
        signal = DispatchSource.makeUserDataAddSource(queue: queue)
        signal.setEventHandler { [weak self] in self?.process() }
        signal.resume()
    }

    func submit(_ samples: UnsafePointer<Float>, count: Int, stride: Int, rate: Double) {
        bridge.push(samples, count: count, stride: stride, rate: rate)
        signal.add(data: 1)
    }

    private func process() {
        let input = bridge.drain(into: &scratch)
        guard input.count > 0 else { return }
        feed.publish(analyzer.analyze(scratch, count: input.count, rate: input.rate))
    }

    func stop() { signal.cancel() }
    deinit { signal.cancel() }
}
