import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif
import _SwiftUICore

@MainActor
open class CALayer: NSObject {
    public required override init() { super.init() }
    weak var owner: UIView?
    open private(set) weak var superlayer: CALayer?
    private var children: [CALayer] = []
    private var storedFrame = CGRect.zero

    open var frame: CGRect {
        get { owner?.frame ?? storedFrame }
        set {
            if let owner {
                owner.frame = newValue
            } else if storedFrame != newValue {
                storedFrame = newValue
                changed()
            }
        }
    }

    open var backgroundColor: CGColor? { didSet { if oldValue != backgroundColor { changed() } } }
    open var cornerRadius: CGFloat = 0 { didSet { if oldValue != cornerRadius { changed() } } }
    open var borderWidth: CGFloat = 0 { didSet { if oldValue != borderWidth { changed() } } }
    open var borderColor: CGColor? = .black { didSet { if oldValue != borderColor { changed() } } }
    open var shadowColor: CGColor? = .black { didSet { if oldValue != shadowColor { changed() } } }
    open var shadowOpacity: Float = 0 { didSet { if oldValue != shadowOpacity { changed() } } }
    open var shadowOffset = CGSize(width: 0, height: -3) { didSet { if oldValue != shadowOffset { changed() } } }
    open var shadowRadius: CGFloat = 3 { didSet { if oldValue != shadowRadius { changed() } } }
    open var opacity: Float = 1 { didSet { if oldValue != opacity { changed() } } }
    open var masksToBounds = false { didSet { if oldValue != masksToBounds { changed() } } }
    open var isHidden = false { didSet { if oldValue != isHidden { changed() } } }

    open var sublayers: [CALayer]? {
        get { children.isEmpty ? nil : children }
        set {
            for layer in children { layer.removeFromSuperlayer() }
            for layer in newValue ?? [] { addSublayer(layer) }
        }
    }

    open func addSublayer(_ layer: CALayer) { insertSublayer(layer, at: UInt32(children.count)) }

    open func insertSublayer(_ layer: CALayer, at index: UInt32) {
        var ancestor: CALayer? = self
        while let current = ancestor {
            guard layer !== current else { note("CALayer.addSublayer: cyclic hierarchy"); return }
            ancestor = current.superlayer
        }
        guard layer.owner == nil else { note("CALayer.addSublayer: layer belongs to a view"); return }
        layer.removeFromSuperlayer()
        layer.superlayer = self
        children.insert(layer, at: min(Int(index), children.count))
        changed()
    }

    open func removeFromSuperlayer() {
        guard let parent = superlayer else { return }
        parent.children.removeAll { $0 === self }
        superlayer = nil
        parent.changed()
    }

    open func setNeedsDisplay() { changed() }

    private func changed() {
        owner?.looksChanged()
        superlayer?.changed()
    }
}
