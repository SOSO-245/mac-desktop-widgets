import AppKit
import SwiftUI
import QuartzCore
import ToolboxKit

/// Idle swimming and water are composited between samples. Only the center,
/// gradient and artwork are updated by the model. No app-side display timer.
public struct DeskWaterSurface: NSViewRepresentable {
    let share: Double
    let reversed: Bool
    let image: NSImage
    let side, inset: Double
    let snow: NSImage?
    let snowSince: Date
    let rain: Bool

    public init(share: Double, reversed: Bool, image: NSImage, side: Double, inset: Double,
                snow: NSImage? = nil, snowSince: Date = .distantPast, rain: Bool = false) {
        self.snow = snow
        self.snowSince = snowSince
        self.rain = rain
        self.share = share
        self.reversed = reversed
        self.image = image
        self.side = side
        self.inset = inset
    }

    public func makeNSView(context: Context) -> WaterView { WaterView(frame: .zero) }
    public func updateNSView(_ view: WaterView, context: Context) { view.configure(self) }
    public static func dismantleNSView(_ view: WaterView, coordinator: ()) { view.stop() }

    @MainActor public final class WaterView: NSView {
        private let scene = CALayer()
        private let water = CALayer()
        private let anchor = CALayer()
        private let swimmer = CALayer()
        private let wake = CAShapeLayer()
        private let right = CALayer(), left = CALayer()
        private var gradients = [CAGradientLayer]()
        private var model: DeskWaterSurface?
        private var geometry = CGSize.zero
        private var lastShare: Double?
        private var lastImage: NSImage?
        private var lastSnow: NSImage?
        private var lastSnowDate = Date.distantPast
        private var rain = false
        private var lastSide = 0.0
        private var lastInset = 0.0
        private var lastReversed: Bool?
        private lazy var gate = CardVisibilityGate { [weak self] visible in self?.setPlaying(visible) }
        private let period = 6.4
        private var playing = false

        public override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            wantsLayer = true
            scene.speed = 0
            layer?.addSublayer(scene)
            scene.addSublayer(water)
            scene.addSublayer(anchor)
            anchor.addSublayer(swimmer)
            for item in [wake, right, left] { swimmer.addSublayer(item) }
            water.masksToBounds = true
            water.cornerRadius = 5
            water.backgroundColor = NSColor.white.withAlphaComponent(0.035).cgColor
            wake.bounds = CGRect(x: 0, y: 0, width: 26, height: 3.5)
            wake.path = CGPath(ellipseIn: wake.bounds, transform: nil)
            wake.fillColor = nil
            wake.lineWidth = 0.5
            wake.strokeColor = NSColor.cyan.withAlphaComponent(0.32).cgColor
            // A thin second ring moves with the bird, independent of the meter.
            let ripple = CAShapeLayer()
            ripple.bounds = CGRect(x:0,y:0,width:30,height:4.5)
            ripple.path = CGPath(ellipseIn: ripple.bounds, transform: nil)
            ripple.fillColor = nil
            ripple.lineWidth = 0.5
            ripple.strokeColor = NSColor.white.withAlphaComponent(0.34).cgColor
            swimmer.insertSublayer(ripple, below:right)
            loop(ripple,"transform.scale.x",[0.6,1.6],duration:period/4)
            loop(ripple,"opacity",[0.0,0.9,0.35,0.0],duration:period/4)
            left.setAffineTransform(CGAffineTransform(scaleX: -1, y: 1))
        }
        public required init?(coder: NSCoder) { fatalError("init(coder:) unavailable") }
        public override func hitTest(_ point: NSPoint) -> NSView? { nil }
        public override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            updateScale()
            gate.observe(window)
            setPlaying(gate.visible)
        }

        public override func viewDidChangeBackingProperties() {
            super.viewDidChangeBackingProperties()
            updateScale()
        }
        private func updateScale() {
            let scale = window?.backingScaleFactor ?? 2
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for item in [scene,water,swimmer,right,left,wake] { item.contentsScale = scale }
            for item in swimmer.sublayers ?? [] {
                item.contentsScale = scale
                for child in item.sublayers ?? [] { child.contentsScale = scale }
            }
            for item in gradients {
                item.contentsScale = scale
                item.mask?.contentsScale = scale
            }
            CATransaction.commit()
        }

        fileprivate func stop() {
            gate.observe(nil)
            setPlaying(false)
            scene.removeFromSuperlayer()
        }

        private func setPlaying(_ value: Bool) {
            guard value != playing else { return }
            playing = value
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            // A paused subtree costs no display callbacks. On resume sync to
            // the same phase used by the short interactive Canvas animations.
            scene.speed = value ? 1 : 0
            scene.timeOffset = 0
            scene.beginTime = 0
            let now = CACurrentMediaTime()
            if value {
                scene.beginTime = now - Date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: period) - period
            }
            CATransaction.commit()
        }

        fileprivate func configure(_ next: DeskWaterSurface) {
            model = next
            updateScene()
        }
        public override func layout() {
            super.layout()
            updateScene()
        }

        private func loop(_ target: CALayer, _ key: String, _ values: [Any], duration: Double, phase: Double = 0) {
            let animation = CAKeyframeAnimation(keyPath: key)
            animation.values = values
            animation.duration = duration
            animation.beginTime = -period
            animation.timeOffset = phase
            animation.repeatCount = .infinity
            animation.calculationMode = key == "opacity" && (target === right || target === left) ? .discrete : .linear
            animation.isRemovedOnCompletion = false
            target.add(animation, forKey: key)
        }

        private func updateScene() {
            guard let m = model, bounds.width > 40, bounds.height >= 48 else { return }
            let w = bounds.width
            let share = m.share.isFinite ? min(1, max(0, m.share)) : 0.5
            let rebuild = geometry != bounds.size || lastReversed != m.reversed
            let moved = rebuild || lastShare != share
            let changed = lastImage !== m.image || lastSide != m.side || lastInset != m.inset
                || m.snow !== lastSnow || lastSnowDate != m.snowSince || rain != m.rain
            guard moved || changed else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            defer { CATransaction.commit() }
            if rebuild {
                geometry = bounds.size
                lastReversed = m.reversed
                scene.frame = bounds
                rebuildWater(width: w, height: bounds.height - 24, reversed: m.reversed)
            }
            if changed {
                lastImage = m.image
                lastSide = m.side
                lastInset = m.inset
                lastSnow = m.snow
                lastSnowDate = m.snowSince
                rain = m.rain
                let contents = m.image.cgImage(forProposedRect: nil, context: nil, hints: nil)
                for face in [right, left] {
                    face.contents = contents
                    face.bounds = CGRect(x: 0, y: 0, width: m.side, height: m.side)
                    face.position = CGPoint(x: 0, y: m.side / 2 - m.inset)
                    face.minificationFilter = .trilinear
                    face.minificationFilterBias = -0.45
                    face.magnificationFilter = .linear
                    face.sublayers = nil
                    if let image = m.snow {
                        let snow = CALayer()
                        snow.contents = image.cgImage(forProposedRect:nil,context:nil,hints:nil)
                        snow.frame = face.bounds
                        face.addSublayer(snow)
                        let age = min(90,max(0,Date().timeIntervalSince(m.snowSince)))
                        if age < 90 {
                            let fade = CABasicAnimation(keyPath:"opacity")
                            fade.fromValue = age/90
                            fade.toValue = 1
                            fade.duration = 90 - age
                            snow.add(fade,forKey:"snow")
                        }
                    } else if m.rain {
                        for i in 0..<3 {
                            let drop = CALayer()
                            drop.backgroundColor = NSColor.white.withAlphaComponent(0.68).cgColor
                            drop.frame = CGRect(x:m.side/2 + [-7.0,3.0,8.0][i],y:0,width:1.3,height:2)
                            drop.cornerRadius = 0.65
                            face.addSublayer(drop)
                            let offset = Double(i) * 0.93
                            loop(drop,"position.y",[20.0,2.0],duration:3.0,phase:offset)
                            loop(drop,"opacity",[0.0,0.8,0.0],duration:3.0,phase:offset)
                        }
                    }
                }
            }
            if moved {
                let center = max(20, min(w - 20, share * w))
                let middle = max(0.09, min(0.91, share))
                let locations = [0.0, middle-0.08, middle, middle+0.08, 1].map { NSNumber(value: $0) }
                let animate = playing && !rebuild && lastShare != nil
                let prior = (anchor.presentation() ?? anchor).position.x
                if animate && abs(center - prior) > 2 {
                    // The motion of the sampling point can temporarily outweigh
                    // the idle swim. Face the combined velocity during that slide.
                    faceSlide(from: prior, to: center, width: w, reversed: m.reversed)
                }
                set(anchor, "position", NSValue(point: CGPoint(x: center, y: bounds.height - 24 - 25.2)), animated: animate)
                for gradient in gradients { set(gradient, "locations", locations, animated: animate) }
                // Only rebuild a short coordinate track at a new sample or size.
                let points = (0...64).map { i -> NSValue in
                    let t = Double(i) * period / 64
                    let x = DeskWaterMotion.swim(anchor: share, previousAnchor: share, width: w,
                                                 time: t, reversed: m.reversed).position * w
                    let phase = (x / 22) - 4 * .pi * t / period + 2.8
                    return NSValue(point: CGPoint(x: x - center, y: -2.2 * sin(phase) - 0.6 * sin(2 * phase)))
                }
                loop(swimmer,"position",points,duration:period)
                lastShare = share
            }
            if rebuild || changed { updateScale() }
        }

        private func faceSlide(from: Double, to: Double, width: Double, reversed: Bool) {
            let now = scene.convertTime(CACurrentMediaTime(), from:nil)
            let old = (right.presentation() ?? right).opacity > 0.5 ? 1.0 : 0.0
            let radius = min(10, width * 0.055)
            let half = (min(width - 20,to + radius) - max(20,to - radius)) / 2
            var values = [Double]()
            for step in 0...36 {
                let t = Double(step)/30
                let wave = (reversed ? -1.0 : 1.0) * cos(2 * .pi * (now + t) / period)
                let speed = (to - from) * max(0, 1 - t/1.05) * 2/1.05 + half * 2 * .pi / period * wave
                values.append(step == 0 ? old : (speed >= 0 ? 1 : 0))
            }
            for face in [left,right] {
                let turn = CAKeyframeAnimation(keyPath:"opacity")
                turn.values = face === right ? values : values.map { 1 - $0 }
                turn.calculationMode = .discrete
                turn.duration = 1.2
                face.add(turn, forKey:"samplingDirection")
            }
        }

        private func set(_ layer: CALayer, _ key: String, _ end: Any, animated: Bool) {
            if animated, let current = (layer.presentation() ?? layer).value(forKey: key) {
                let slide = CABasicAnimation(keyPath: key)
                slide.fromValue = current
                slide.toValue = end
                slide.duration = 1.05
                slide.timingFunction = CAMediaTimingFunction(controlPoints: 1/3, 2/3, 2/3, 1)
                layer.add(slide, forKey: key)
            }
            layer.setValue(end, forKey: key)
        }

        private func rebuildWater(width: Double, height: Double, reversed: Bool) {
            gradients.removeAll()
            water.sublayers = nil
            water.frame = CGRect(x: 0, y: 0, width: width, height: height - 18)
            let palette = [(0.65,0.34,1.0),(0.56,0.36,0.98),(0.39,0.44,0.97),(0.26,0.60,1.0),(0.20,0.76,1.0)]
                .map { NSColor(srgbRed:$0.0, green:$0.1, blue:$0.2, alpha:1).cgColor }
            for i in 0..<3 {
                let gradient = CAGradientLayer()
                gradient.frame = water.bounds
                gradient.colors = reversed ? Array(palette.reversed()) : palette
                gradient.startPoint = CGPoint(x:0, y:0.5)
                gradient.endPoint = CGPoint(x:1, y:0.5)
                gradient.opacity = [0.22,0.32,0.62][i]
                water.addSublayer(gradient)
                gradients.append(gradient)
                // One extra complete wavelength makes wraparound seamless.
                let wave = CAShapeLayer()
                let length = 44.0 * .pi
                let path = CGMutablePath()
                path.move(to:CGPoint(x:0,y:0))
                for x in 0...Int(ceil(width + length)) {
                    let phase = Double(x)/22 + Double(i)*1.4
                    let y = height - 23 - Double(i)*1.1 - (i == 0 ? 1.7 : 2.2)*sin(phase) - 0.6*sin(2*phase)
                    path.addLine(to:CGPoint(x:Double(x), y:y))
                }
                path.addLine(to:CGPoint(x:width + length + 1,y:0))
                path.closeSubpath()
                wave.frame = CGRect(x:0,y:0,width:width + length + 1,height:water.bounds.height)
                wave.path = path
                wave.fillColor = NSColor.white.cgColor
                gradient.mask = wave
                let a = wave.position.x
                loop(wave,"position.x",i == 1 ? [a,a-length] : [a-length,a],duration:i == 2 ? period/2 : period)
            }
            // Use only one face per frame. Ease the silhouette into each turn
            // instead of blending two mirrored sets of eyes and bills.
            let phases = (0...128).map { 2 * .pi * Double($0)/128 }
            let forward = (0..<128).map { index -> Double in
                let movingRight = index < 32 || index >= 96
                return movingRight != reversed ? 1 : 0
            }
            let turnWidth = phases.map { 1.0 - 0.14 * pow(abs(sin($0)), 68) }
            loop(swimmer,"transform.scale.x",turnWidth,duration:period)
            loop(right,"opacity",forward,duration:period)
            loop(left,"opacity",forward.map { 1 - $0 },duration:period)
            loop(right,"transform.rotation.z",phases.map { 0.085 * sin(2 * $0) },duration:period)
            loop(left,"transform.rotation.z",phases.map { 0.085 * sin(2 * $0) },duration:period)
            loop(wake,"transform.scale.x",phases.map { 1.05 + 0.22 * sin(4 * $0) },duration:period)
            loop(wake,"opacity",phases.map { 0.7 + 0.26 * cos(4 * $0) },duration:period)
        }
    }
}
