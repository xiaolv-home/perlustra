import AppKit

/// Adapt chrome to logical display density and viewing distance. Document scale,
/// spreadsheet zoom, text insertion and the user's macOS resolution stay independent.
enum ChromeMetrics {
    @MainActor static func labelScale(for screen: NSScreen?) -> CGFloat {
        guard let screen, let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return 1 }
        return labelScale(points: screen.frame.size, millimetres: CGDisplayScreenSize(id.uint32Value))
    }

    static func labelScale(points: CGSize, millimetres: CGSize) -> CGFloat {
        let diagonal = hypot(millimetres.width, millimetres.height)
        let logical = hypot(points.width, points.height)
        guard (200...2400).contains(diagonal), logical.isFinite, logical > 0 else { return 1 }
        // Dampen high density and large screen adjustments. Never shrink existing labels.
        let distance = min(1.45, max(1, sqrt(diagonal / 365)))
        let factor = (logical / diagonal) * distance / 4.6
        return min(1.16, max(1, 1 + (factor - 1) * 0.55))
    }
}
