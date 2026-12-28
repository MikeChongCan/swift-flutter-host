#if canImport(CoreGraphics)
import CoreGraphics
import Foundation
import _SwiftUICore

extension UIColor {
    public func setFill() {
        guard let context = UIGraphicsGetCurrentContext() else {
            note("UIColor.setFill outside UIGraphicsImageRenderer")
            return
        }
        let fill = color.resolve(in: EnvironmentValues())
        context.setFillColor(red: CGFloat(fill.red), green: CGFloat(fill.green), blue: CGFloat(fill.blue), alpha: CGFloat(fill.opacity))
    }
}
#endif
