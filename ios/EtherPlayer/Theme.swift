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

// A fixed-size animatable vector keeps all 72 FFT bands on one display timeline.
private struct SpectrumFrame: VectorArithmetic {
    static let count = 72
    var values: [Double]

    init(_ bands: [Float]) {
        values = (0..<Self.count).map { i in
            guard i < bands.count, bands[i].isFinite else { return 0 }
            return Double(min(1, max(0, bands[i])))
        }
    }

    private init(values: [Double]) { self.values = values }

    static var zero: Self {
        Self(values: Array(repeating: 0, count: Self.count))
    }

    static func + (lhs: Self, rhs: Self) -> Self {
        Self(values: zip(lhs.values, rhs.values).map { $0.0 + $0.1 })
    }

    static func - (lhs: Self, rhs: Self) -> Self {
        Self(values: zip(lhs.values, rhs.values).map { $0.0 - $0.1 })
    }

    mutating func scale(by rhs: Double) {
        for i in values.indices { values[i] *= rhs }
    }

    var magnitudeSquared: Double {
        values.reduce(0) { $0 + $1 * $1 }
    }
}

private struct SpectrumCanvas: View, Animatable {
    var spectrum: SpectrumFrame
    let compact: Bool
    @Environment(\.displayScale) private var displayScale

    var animatableData: SpectrumFrame {
        get { spectrum }
        set { spectrum = newValue }
    }

    var body: some View {
        Canvas { context, size in
            guard size.width > 0, size.height > 0 else { return }
            let scale = max(1, displayScale)
            let pixel = 1 / scale
            let slot = size.width / CGFloat(SpectrumFrame.count)
            let gap = min(slot * 0.25, pixel * (compact ? 1 : 2))
            var path = Path()
            for i in spectrum.values.indices {
                let value = spectrum.values[i]
                guard value.isFinite else { continue }
                let left = (CGFloat(i) * slot * scale).rounded() / scale
                let end = (CGFloat(i + 1) * slot * scale).rounded() / scale
                let width = min(size.width - left, end - left - gap)
                guard width > 0 else { continue }
                let normalized = CGFloat(min(1, max(0, value)))
                let height = min(size.height, max(pixel * 2, normalized * size.height))
                let rect = CGRect(x: left, y: size.height - height, width: width, height: height)
                let radius = min(width / 2, height / 2, compact ? pixel : pixel * 2)
                path.addRoundedRect(in: rect, cornerSize: CGSize(width: radius, height: radius))
            }
            context.fill(path, with: .color(EPTheme.gold))
        }
        .clipped()
    }
}

struct FrequencyBars: View {
    let bands: [Float]
    var compact = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        SpectrumCanvas(spectrum: SpectrumFrame(bands), compact: compact)
            .animation(reduceMotion ? nil : .linear(duration: 0.065), value: bands)
            .accessibilityLabel("Live frequency analyzer")
    }
}

struct TrackArtwork: View {
    let url: URL?
    var size: CGFloat

    var body: some View {
        Group {
            if let url, let image = UIImage(contentsOfFile: url.path) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .background(Color.white.opacity(0.04))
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
