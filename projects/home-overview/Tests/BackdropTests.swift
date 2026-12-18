import Foundation
import CoreGraphics

@main struct BackdropTests {
    @MainActor static func main() throws {
        let file = URL(fileURLWithPath: CommandLine.arguments[1])
        let backdrop = RibbonTexture(url: file)
        let size = CGSize(width: 1280, height: 790)
        precondition(backdrop.image(for: .zero, scale: 2) == nil)
        precondition(RibbonTexture(url: nil).image(for: size, scale: 1) == nil)
        func load(_ bounds: CGSize, _ scale: CGFloat, _ width: Int) -> CGImage {
            guard let image = backdrop.image(for: bounds, scale: scale) else { fatalError("missing backdrop") }
            precondition(image.width == width)
            print("PASS backdrop \(Int(bounds.width))×\(Int(bounds.height)) @\(Int(scale))x → \(image.width)×\(image.height)")
            return image
        }
        weak var previous: CGImage?
        previous = load(size, 1, 1280)
        precondition(previous != nil && previous === backdrop.image(for: CGSize(width: 1279, height: 790), scale: 1))
        _ = load(size, 2, 1505)
        precondition(previous == nil)
        _ = load(CGSize(width: 720, height: 480), 1, 768)
        _ = load(CGSize(width: 720, height: 790), 1, 1152)
    }
}
