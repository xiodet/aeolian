import AppKit
import SwiftUI

/// Four small bars that follow the sound of an app: bass on the left, treble on the right.
/// In silence, and while the window is closed, they are four dots.
struct LevelBars: NSViewRepresentable {
    /// Nil shows four dots.
    let row: RowLevels?

    func makeNSView(context: Context) -> BarsView { BarsView() }

    func updateNSView(_ view: BarsView, context: Context) {
        view.show(row)
    }

    static func dismantleNSView(_ view: BarsView, coordinator: ()) {
        view.show(nil)
    }
}

/// Plain layers, moved directly: much cheaper than redrawing SwiftUI views 30 times a second.
final class BarsView: NSView {
    private static let height: CGFloat = 12
    private static let barWidth: CGFloat = 3
    private static let spacing: CGFloat = 2.4

    private let bars = (0..<LevelMeters.bandCount).map { _ in CALayer() }
    private weak var row: RowLevels?

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        for bar in bars {
            bar.cornerRadius = Self.barWidth / 2
            layer?.addSublayer(bar)
        }
        setAccessibilityElement(false)
        apply(Array(repeating: 0, count: bars.count))
    }

    required init?(coder: NSCoder) { nil }

    override var intrinsicContentSize: NSSize {
        let count = CGFloat(bars.count)
        return NSSize(width: count * Self.barWidth + (count - 1) * Self.spacing, height: Self.height)
    }

    func show(_ newRow: RowLevels?) {
        guard newRow !== row else { return }
        row?.onChange = nil
        row = newRow
        newRow?.onChange = { [weak self] in self?.apply($0) }
        apply(newRow?.levels ?? Array(repeating: 0, count: bars.count))
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        apply(row?.levels ?? Array(repeating: 0, count: bars.count))
    }

    private func apply(_ levels: [Double]) {
        CATransaction.begin()
        // Layers animate every change by default; our values are already smooth.
        CATransaction.setDisableActions(true)
        var color = CGColor.clear
        effectiveAppearance.performAsCurrentDrawingAppearance { color = NSColor.secondaryLabelColor.cgColor }
        let top = (bounds.height - Self.height) / 2
        for (index, bar) in bars.enumerated() {
            let level = index < levels.count ? levels[index] : 0
            let height = Self.barWidth + (Self.height - Self.barWidth) * level
            bar.backgroundColor = color
            bar.frame = CGRect(
                x: CGFloat(index) * (Self.barWidth + Self.spacing),
                y: top + (Self.height - height) / 2,
                width: Self.barWidth,
                height: height)
        }
        CATransaction.commit()
    }

    override func layout() {
        super.layout()
        apply(row?.levels ?? Array(repeating: 0, count: bars.count))
    }
}
