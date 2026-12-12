import SwiftUI
import UIKit

enum EPTheme {
    static let black = Color(red: 0.015, green: 0.015, blue: 0.018)
    static let panel = Color(red: 0.025, green: 0.024, blue: 0.026)
    static let gold = Color(red: 0.96, green: 0.76, blue: 0.20)
    static let muted = Color(red: 0.56, green: 0.52, blue: 0.43)
    static let border = Color(red: 0.30, green: 0.24, blue: 0.10)
}

struct EPPanelModifier: ViewModifier {
    var radius: CGFloat = 24
    func body(content: Content) -> some View {
        content
            .background(EPTheme.panel.opacity(0.94))
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).stroke(EPTheme.border, lineWidth: 1))
    }
}

extension View {
    func epPanel(radius: CGFloat = 24) -> some View { modifier(EPPanelModifier(radius: radius)) }
}

// Only this native view is redrawn by display refresh. No FFT-driven
// SwiftUI layout invalidations and no implicit animation restarts.
final class SpectrumDisplayView: UIView {
    private let bars = CAShapeLayer()
    private var link: CADisplayLink?
    private var lastTime: CFTimeInterval = 0
    private var shown = [Float](repeating: 0, count: 72)
    private var latest = [Float](repeating: 0, count: 72)
    var feed: SpectrumFeed
    var compact: Bool

    private final class ClockTarget: NSObject {
        weak var view: SpectrumDisplayView?
        init(_ view: SpectrumDisplayView) { self.view = view }
        @objc func tick(_ link: CADisplayLink) { view?.tick(link) }
    }

    init(feed: SpectrumFeed, compact: Bool) {
        self.feed = feed
        self.compact = compact
        super.init(frame: .zero)
        backgroundColor = .clear
        isOpaque = false
        isUserInteractionEnabled = false
        isAccessibilityElement = true
        accessibilityLabel = "Live frequency analyzer"
        bars.fillColor = UIColor(red: 0.96, green: 0.76, blue: 0.20, alpha: 1).cgColor
        layer.addSublayer(bars)
        clipsToBounds = true
    }

    required init?(coder: NSCoder) { fatalError("Use init(feed:compact:)") }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        link?.invalidate()
        link = nil
        lastTime = 0
        guard let window else { return }
        let clock = CADisplayLink(target: ClockTarget(self), selector: #selector(ClockTarget.tick(_:)))
        let maximum = Float(window.screen.maximumFramesPerSecond)
        clock.preferredFrameRateRange = CAFrameRateRange(minimum: min(60, maximum),
                                                         maximum: maximum, preferred: maximum)
        clock.add(to: .main, forMode: .common)
        link = clock
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        bars.frame = bounds
        bars.contentsScale = window?.screen.scale ?? contentScaleFactor
        CATransaction.commit()
        render()
    }

    private func tick(_ clock: CADisplayLink) {
        let dt = lastTime > 0 ? clock.timestamp - lastTime : clock.duration
        lastTime = clock.timestamp
        latest = feed.read(now: ProcessInfo.processInfo.systemUptime, previous: latest)
        let before = shown
        // Preserve Scalpel's 180 ms release at the display clock, not tap cadence.
        SpectrumEnvelope.update(&shown, target: latest, elapsed: dt)
        if before != shown { render() }
    }

    private func render() {
        guard bounds.width > 0, bounds.height > 0 else { return }
        let scale = max(1, bars.contentsScale)
        let pixel = 1 / scale
        let slot = bounds.width / 72
        let gap = min(slot * 0.25, pixel * (compact ? 1 : 2))
        let path = CGMutablePath()
        for i in shown.indices {
            let left = (CGFloat(i) * slot * scale).rounded() / scale
            let end = (CGFloat(i + 1) * slot * scale).rounded() / scale
            let width = min(bounds.width - left, end - left - gap)
            guard width > 0 else { continue }
            let height = min(bounds.height, max(pixel * 2, CGFloat(shown[i]) * bounds.height))
            let radius = min(width / 2, height / 2, compact ? pixel : pixel * 2)
            path.addRoundedRect(in: CGRect(x: left, y: bounds.height - height, width: width, height: height),
                                cornerWidth: radius, cornerHeight: radius)
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        bars.path = path
        CATransaction.commit()
    }

    deinit { link?.invalidate() }
}

struct FrequencyBars: UIViewRepresentable {
    let feed: SpectrumFeed
    var compact = false

    func makeUIView(context: Context) -> SpectrumDisplayView {
        SpectrumDisplayView(feed: feed, compact: compact)
    }

    func updateUIView(_ view: SpectrumDisplayView, context: Context) {
        view.feed = feed
        view.compact = compact
    }
}

struct TrackArtwork: View {
    let url: URL?
    var size: CGFloat

    var body: some View {
        Group {
            if let url, let image = UIImage(contentsOfFile: url.path) {
                ZStack {
                    Color.black
                    // Legacy non-square artwork also receives a compensating
                    // backdrop without rewriting the existing image on disk.
                    if abs(image.size.width - image.size.height) > 0.5 {
                        Image(uiImage: image).resizable().scaledToFill()
                            .frame(width: size, height: size)
                            .clipped().blur(radius: size * 0.035)
                            .overlay(Color.black.opacity(0.32))
                    }
                    Image(uiImage: image).resizable().scaledToFit()
                        .frame(width: size, height: size)
                }
            } else {
                ZStack {
                    Color.black
                    Text("E")
                        .font(.system(size: size * 0.42, weight: .semibold, design: .rounded))
                        .foregroundStyle(EPTheme.gold)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.09, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: size * 0.09, style: .continuous).stroke(EPTheme.border, lineWidth: 1))
        .shadow(color: EPTheme.gold.opacity(0.10), radius: 16, y: 8)
    }
}

struct GoldCapsuleButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .bold, design: .rounded))
            .foregroundStyle(configuration.isPressed ? .black : .white)
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .background(configuration.isPressed ? EPTheme.gold : EPTheme.panel)
            .clipShape(Capsule())
            .overlay(Capsule().stroke(EPTheme.border, lineWidth: 1))
    }
}

func epTime(_ seconds: Double) -> String {
    guard seconds.isFinite, seconds >= 0 else { return "0:00" }
    let total = Int(seconds.rounded(.down))
    return String(format: "%d:%02d", total / 60, total % 60)
}
