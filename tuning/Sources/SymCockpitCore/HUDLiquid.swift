import CoreGraphics

/// The HUD's silhouette while it is pulled off its edge (#375).
///
/// Modelled on a drop of liquid leaving an edge, analysed frame by frame from
/// Apple's iPadOS 27 Siri orb (issue #375): the contact with the edge starts as
/// wide as the drop and narrows only late, a neck forms and thins, the drop
/// pinches off, and the free shape rounds out right after. Here the pull
/// distance drives it instead of time.
///
/// Pure values: the view draws them (`HUDLiquidShape`), the stages are tested.
public struct HUDLiquidState: Equatable, Sendable {
    /// Width of the contact with the bezel as a fraction of the body's width.
    /// Below ``pinchNeck`` there is no neck: the drop has come off.
    public var neckWidth: CGFloat
    /// How much of the resting concave flare into the bezel remains, 0...1.
    public var flare: CGFloat
    /// Where the neck meets the body's sides, as a fraction of half the
    /// body's height: 0 is the resting flare, 1 a capsule's straight side.
    public var shoulder: CGFloat
    /// Rounding of the body's bottom corners toward a capsule, 0...1.
    public var bottomRounding: CGFloat

    public init(neckWidth: CGFloat, flare: CGFloat, shoulder: CGFloat, bottomRounding: CGFloat) {
        self.neckWidth = neckWidth
        self.flare = flare
        self.shoulder = shoulder
        self.bottomRounding = bottomRounding
    }

    /// The narrowest neck that still holds; the reference's last attached frame
    /// shows a neck about a fifth of the drop's width.
    public static let pinchNeck: CGFloat = 0.2

    /// Untouched: the resting bezel shape.
    public static let resting = HUDLiquidState(neckWidth: 1, flare: 1, shoulder: 0, bottomRounding: 0)

    /// Free of the bezel: no neck, a capsule body.
    public static let pinchedOff = HUDLiquidState(neckWidth: 0, flare: 0, shoulder: 1, bottomRounding: 1)

    /// Whether the neck has let go.
    public var isPinchedOff: Bool { neckWidth < Self.pinchNeck }

    /// The stage a pull of `progress` (pointer distance over the detach
    /// distance) is in. Only for naming and tests; the shape interpolates.
    public enum Stage: Int, Comparable, Sendable {
        case resting, lens, halfDome, capsule, pear, pinchedOff
        public static func < (lhs: Stage, rhs: Stage) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    /// The reference frames as keyframes `(progress, state)`:
    /// - lens (frames 5-6): a wide shallow lens hangs from the edge, attached
    ///   over the drop's full width;
    /// - half dome (7-8): it deepens, the attachment is still full width;
    /// - capsule (9-11): the top corners turn concave, a neck starts;
    /// - pear (12-13): the neck thins to about 40 % and then 20 % of the width;
    /// - pinch-off (14) happens at the detach distance.
    static let keyframes: [(progress: CGFloat, state: HUDLiquidState, stage: Stage)] = [
        (0.00, .resting, .resting),
        (0.20, HUDLiquidState(neckWidth: 1.00, flare: 1.0, shoulder: 0.0, bottomRounding: 0.5), .lens),
        (0.40, HUDLiquidState(neckWidth: 1.00, flare: 0.5, shoulder: 0.25, bottomRounding: 1.0), .halfDome),
        (0.62, HUDLiquidState(neckWidth: 0.70, flare: 0.0, shoulder: 0.6, bottomRounding: 1.0), .capsule),
        (0.82, HUDLiquidState(neckWidth: 0.40, flare: 0.0, shoulder: 0.9, bottomRounding: 1.0), .pear),
        (1.00, HUDLiquidState(neckWidth: pinchNeck, flare: 0.0, shoulder: 1.0, bottomRounding: 1.0), .pear),
    ]

    /// The silhouette at `progress` while still attached (below 1), and the
    /// pinched-off one from 1 on. Continuous everywhere except the pinch.
    public static func attached(progress: CGFloat) -> HUDLiquidState {
        guard progress > 0 else { return .resting }
        guard progress < 1 else { return .pinchedOff }
        for (lower, upper) in zip(keyframes, keyframes.dropFirst()) where progress <= upper.progress {
            let t = smoothstep((progress - lower.progress) / (upper.progress - lower.progress))
            return lower.state.interpolated(to: upper.state, by: t)
        }
        return keyframes[keyframes.count - 1].state
    }

    /// How far down a housing the contact sits at `progress`, 0...1.
    ///
    /// While the contact is wider than the housing it holds on to the screen
    /// edge beside it (the lens and half dome hang from the bezel). Once it has
    /// narrowed to the housing's width it slides down the housing's sides,
    /// over ``contactDescent`` of progress, to its bottom edge — the only place
    /// a neck under the camera can be seen. Hidden behind the housing, the
    /// slide itself never shows, and the silhouette stays continuous.
    public static func contactDepth(progress: CGFloat, housingWidth: CGFloat) -> CGFloat {
        guard progress > 0, housingWidth > 0 else { return 0 }
        let start = contactDescentStart(housingWidth: housingWidth)
        guard start < 1 else { return 0 }
        let window = min(contactDescent, 1 - start)
        return smoothstep((progress - start) / window)
    }

    /// Progress over which the contact slides down the housing.
    static let contactDescent: CGFloat = 0.12

    /// The first progress at which the neck is no wider than the housing.
    /// 1 when the neck never gets that narrow before the pinch.
    static func contactDescentStart(housingWidth: CGFloat) -> CGFloat {
        guard housingWidth < 1 else { return 0 }
        guard housingWidth >= pinchNeck else { return 1 }
        // The neck only narrows with progress, so a bisection finds it.
        var low: CGFloat = 0
        var high: CGFloat = 1
        for _ in 0..<32 {
            let mid = (low + high) / 2
            if attached(progress: mid).neckWidth <= housingWidth { high = mid } else { low = mid }
        }
        return high
    }

    /// The named stage at `progress`.
    public static func stage(progress: CGFloat) -> Stage {
        guard progress > 0 else { return .resting }
        guard progress < 1 else { return .pinchedOff }
        return keyframes.first { progress <= $0.progress }?.stage ?? .pear
    }

    func interpolated(to other: HUDLiquidState, by t: CGFloat) -> HUDLiquidState {
        func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * t }
        return HUDLiquidState(
            neckWidth: mix(neckWidth, other.neckWidth),
            flare: mix(flare, other.flare),
            shoulder: mix(shoulder, other.shoulder),
            bottomRounding: mix(bottomRounding, other.bottomRounding)
        )
    }

    private static func smoothstep(_ x: CGFloat) -> CGFloat {
        let t = min(1, max(0, x))
        return t * t * (3 - 2 * t)
    }
}
