import Foundation

enum ScreenPlacement {
    /// Preserve the frame on the display containing the largest part of it.
    /// A one-point Dock overlap should only translate the window by one point.
    static func fitted(_ frame: CGRect, in screens: [CGRect]) -> CGRect? {
        guard !frame.isEmpty, frame.minX.isFinite, frame.minY.isFinite else { return nil }
        var winner: CGRect?
        var largest: CGFloat = 0
        for screen in screens where !screen.isEmpty {
            let overlap = screen.intersection(frame)
            guard !overlap.isNull, !overlap.isEmpty else { continue }
            let area = overlap.width * overlap.height
            if area > largest {
                winner = screen
                largest = area
            }
        }
        guard let screen = winner else { return nil }
        let x = max(screen.minX, min(frame.minX, screen.maxX - frame.width))
        let y = max(screen.minY, min(frame.minY, screen.maxY - frame.height))
        return CGRect(origin: CGPoint(x: x, y: y), size: frame.size)
    }
}
