import Foundation

/// Turns the loudest sample of a band into the height of one bar in a row.
///
/// Each bar measures against the usual level of its own band over the last seconds: at the usual
/// level it is half high, louder moments raise it, quieter ones lower it. So the bars move with the
/// music, whether it is loud or quiet, and treble, which is much quieter than bass, moves as well.
enum LevelMeter {
    /// How much louder or quieter than usual a bar needs to be full or a dot.
    static let rangeDecibels = 30.0
    /// How long the usual level takes to follow the music.
    static let usualSeconds = 2.0
    /// The usual level never falls below this, so that quiet sound never fills the bars.
    static let lowestReference = -50.0
    /// Quieter than this is silence: a dot, and the usual level does not follow it.
    static let silenceDecibels = -60.0
    /// How fast a bar follows the sound up and down. Up is quick, down is slow, so bars do not jitter.
    static let riseSeconds = 0.08
    static let fallSeconds = 0.45

    static func decibels(ofPeak peak: Float) -> Double {
        // Also false for NaN.
        peak > 0 ? 20 * log10(Double(peak)) : -.infinity
    }

    /// The usual level of a band, after `seconds` more. Silence does not count: after a pause the
    /// music should look the same as before it.
    static func reference(_ reference: Double, decibels: Double, seconds: Double) -> Double {
        guard decibels > silenceDecibels else { return reference }
        let moved = reference + (decibels - reference) * (1 - exp(-seconds / usualSeconds))
        return max(moved, lowestReference)
    }

    /// 0 is a dot, 1 is a full bar.
    static func fraction(decibels: Double, reference: Double) -> Double {
        guard decibels > silenceDecibels else { return 0 }
        return min(1, max(0, 0.5 + (decibels - reference) / rangeDecibels))
    }

    /// Glides from `shown` towards `target`.
    static func next(shown: Double, target: Double, seconds: Double) -> Double {
        let time = target > shown ? riseSeconds : fallSeconds
        let moved = shown + (target - shown) * (1 - exp(-seconds / time))
        return moved < 0.005 ? 0 : moved
    }
}

/// The bars of one row. Its view listens directly, without SwiftUI: 30 updates a second through
/// SwiftUI cost several percent of a core, because each one makes it compare and lay out the row.
@MainActor
final class RowLevels {
    fileprivate(set) var shown: [Int] {
        didSet { onChange?(levels) }
    }
    /// Set by the view that shows these bars.
    var onChange: (([Double]) -> Void)?
    /// The smooth values behind `shown`.
    fileprivate var exact: [Double]
    fileprivate var references: [Double]

    init(count: Int) {
        shown = Array(repeating: 0, count: count)
        exact = Array(repeating: 0, count: count)
        references = Array(repeating: LevelMeter.lowestReference, count: count)
    }

    /// Bar heights from 0 to 1, in steps that are visible on screen.
    var levels: [Double] { shown.map { Double($0) / Double(LevelMeters.steps) } }
}

/// The bars of all rows.
@MainActor
final class LevelMeters {
    static let bandCount = 4
    /// Steps of a bar's height. A bar is about 9 points tall, so finer steps would not be seen
    /// and would only cost redraws.
    static let steps = 18
    private var rows: [String: RowLevels] = [:]

    func levels(of path: String) -> RowLevels {
        if let row = rows[path] { return row }
        let row = RowLevels(count: Self.bandCount)
        rows[path] = row
        return row
    }

    func update(bands: [String: [Float]], seconds: Double) {
        for (path, row) in rows {
            let peaks = bands[path] ?? []
            for band in 0..<Self.bandCount {
                let decibels = LevelMeter.decibels(ofPeak: band < peaks.count ? peaks[band] : 0)
                row.references[band] = LevelMeter.reference(row.references[band], decibels: decibels, seconds: seconds)
                let target = LevelMeter.fraction(decibels: decibels, reference: row.references[band])
                row.exact[band] = LevelMeter.next(shown: row.exact[band], target: target, seconds: seconds)
            }
            let shown = row.exact.map { Int(($0 * Double(Self.steps)).rounded()) }
            // Only a visible change reaches the screen.
            if shown != row.shown { row.shown = shown }
        }
    }

    func clear() {
        for row in rows.values {
            row.exact = row.exact.map { _ in 0 }
            if row.shown.contains(where: { $0 != 0 }) { row.shown = row.shown.map { _ in 0 } }
        }
    }
}
