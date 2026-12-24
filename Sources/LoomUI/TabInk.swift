import Foundation
import LoomCore
import QuartzCore
#if canImport(Metal)
import Metal
#endif

struct LoomTabInk {
    var icons: [CALayer]
    var neutral: CGColor
    var selected: CGColor

    static func components(_ color: CGColor, in space: CGColorSpace) -> [Double] {
        (color.converted(to: space, intent: .relativeColorimetric, options: nil)?.components ?? [0, 0, 0]).map(Double.init)
    }
}

final class LoomInkedIconMask: CALayer {
    override func action(forKey event: String) -> CAAction? { NSNull() }
}

final class LoomTabIconInk {
    private struct Hidden {
        weak var icon: CALayer?
        let mask: LoomInkedIconMask
    }

    var ink: LoomTabInk?
    var changed: () -> Void = {}
    private var hidden: [Hidden] = []
    private var observed: [ObjectIdentifier: NSKeyValueObservation] = [:]
    private var masks: (key: Int, inside: MTLTexture, outside: MTLTexture)?
    private let owners = (CALayer(), CALayer())

    deinit { show([]) }

    static func bare(_ icon: CALayer, live: Bool) -> CALayer? {
        guard let layer = LoomLayerCopy(icon, presentation: live)?.make() else { return nil }
        if icon.mask is LoomInkedIconMask { layer.mask = nil }
        return layer
    }

    var usable: [CALayer] { ink?.icons.filter { $0.mask == nil || $0.mask is LoomInkedIconMask } ?? [] }

    func show(_ icons: [CALayer]) {
        LoomLayerTransaction.still {
            hidden = hidden.filter { entry in
                guard let icon = entry.icon else { return false }
                if icons.contains(where: { $0 === icon }), icon.mask === entry.mask { return true }
                if icon.mask === entry.mask { icon.mask = nil }
                return false
            }
            for icon in icons where icon.mask == nil {
                let mask = LoomInkedIconMask()
                icon.mask = mask
                hidden.append(Hidden(icon: icon, mask: mask))
            }
        }
    }

    func hash(in root: CALayer, live: Bool, into h: inout Hasher) -> Bool {
        var active = false, seen = Set<ObjectIdentifier>()
        func visit(_ layer: CALayer) {
            let id = ObjectIdentifier(layer)
            seen.insert(id)
            if observed[id] == nil {
                observed[id] = layer.observe(\.contents) { [weak self] _, _ in self?.changed() }
            }
            h.combine(id)
            h.combine(layer.isHidden)
            h.combine(layer.opacity)
            h.combine(layer.shownContents.map(ObjectIdentifier.init))
            h.combine(layer.contentsRect.minX)
            h.combine(layer.contentsRect.minY)
            if layer.animationKeys()?.isEmpty == false { active = true }
            for child in layer.sublayers ?? [] { visit(child) }
        }
        for icon in usable {
            let frame = LoomMetalGlassGroup.rootFrame(icon, in: root, live: live)
            h.combine(frame.minX)
            h.combine(frame.minY)
            h.combine(frame.width)
            h.combine(frame.height)
            visit(icon)
            var up = icon.superlayer
            while let layer = up, layer !== root {
                if layer.animationKeys()?.isEmpty == false { active = true }
                up = layer.superlayer
            }
        }
        observed = observed.filter { seen.contains($0.key) }
        if let ink {
            h.combine(ink.neutral)
            h.combine(ink.selected)
        }
        return active
    }

    @available(macOS 10.14, *)
    func masks(_ plan: LoomMetalGlassGroup.Plan, highlight: (CGRect, Double), root: CALayer, scale: CGFloat, space: CGColorSpace, live: Bool, pipelines: LoomMetalGlassPipelines) -> (inside: MTLTexture, outside: MTLTexture)? {
        let icons = usable
        guard !icons.isEmpty else { return nil }
        var h = Hasher()
        let active = hash(in: root, live: live, into: &h)
        for value in [plan.canvas.minX, plan.canvas.minY, plan.canvas.width, plan.canvas.height, highlight.0.minX, highlight.0.minY, highlight.0.width, highlight.0.height, scale] { h.combine(value) }
        let key = h.finalize()
        if !active, let masks, masks.key == key { return (masks.inside, masks.outside) }
        let area = CGRect(origin: .zero, size: plan.canvas.size), local = highlight.0.offsetBy(dx: -plan.canvas.minX, dy: -plan.canvas.minY)
        let outline = CGPath(roundedRect: local, cornerWidth: min(CGFloat(highlight.1), local.width / 2), cornerHeight: min(CGFloat(highlight.1), local.height / 2), transform: nil)
        func picture(outside: Bool) -> MTLTexture? {
            pipelines.capture(origin: .zero, width: plan.width, height: plan.height, scale: scale, background: CGColor(gray: 0, alpha: 0), space: space, owner: outside ? owners.1 : owners.0) {
                let sheet = LoomLensLayers.plain(), fill = LoomLensLayers.plain(), shape = LoomLensLayers.plain(), window = CAShapeLayer(), path = CGMutablePath()
                for layer in [sheet, fill, shape] { layer.frame = area }
                for icon in icons {
                    guard let copy = Self.bare(icon, live: live), icon.bounds.width > 0, icon.bounds.height > 0 else { continue }
                    let frame = LoomMetalGlassGroup.rootFrame(icon, in: root, live: live).offsetBy(dx: -plan.canvas.minX, dy: -plan.canvas.minY)
                    copy.anchorPoint = .zero
                    copy.transform = CATransform3DMakeScale(frame.width / icon.bounds.width, frame.height / icon.bounds.height, 1)
                    copy.position = frame.origin
                    shape.addSublayer(copy)
                }
                fill.backgroundColor = CGColorSpace(name: CGColorSpace.sRGB).flatMap { CGColor(colorSpace: $0, components: [1, 1, 1, 1]) } ?? CGColor(gray: 1, alpha: 1)
                fill.mask = shape
                if outside { path.addRect(area) }
                path.addPath(outline)
                window.path = path
                window.fillRule = outside ? .evenOdd : .nonZero
                sheet.mask = window
                sheet.addSublayer(fill)
                let holder = LoomLensLayers.plain()
                holder.addSublayer(sheet)
                return holder
            }
        }
        guard let inside = picture(outside: false), let outside = picture(outside: true) else { return nil }
        masks = (key, inside, outside)
        return (inside, outside)
    }
}
