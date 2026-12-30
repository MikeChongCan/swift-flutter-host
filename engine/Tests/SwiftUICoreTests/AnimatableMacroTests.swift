import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Observation
import Testing
import SwiftUIHeadless
@testable import _SwiftUICore

@Animatable
private struct AnimatedLabel: View {
    var progress: Double
    var angle: Angle
    @AnimatableIgnored var suffix: String
    @Environment(\.isEnabled) private var isEnabled

    init(progress: Double, angle: Angle, suffix: String) {
        self.progress = progress
        self.angle = angle
        self.suffix = suffix
    }

    var body: some View {
        Text(verbatim: "\(Int((progress * 100).rounded()))/\(Int(angle.degrees.rounded()))/\(suffix)/\(isEnabled)")
    }
}

@Animatable
private struct AnimatedRect: Shape {
    var width: CGFloat
    var corner: CGPoint
    @AnimatableIgnored var filled: Bool

    func path(in rect: CGRect) -> Path {
        Path(CGRect(x: corner.x, y: corner.y, width: width, height: filled ? 8 : 4))
    }
}

@Animatable
private struct AnimatedValue<Value: Animatable> {
    var value: Value
    var fraction = 0.5
    var doubled: Double { fraction * 2 }
    static var ignored: Int { 3 }
}

@Animatable
private struct ManualValue: Animatable {
    var value: Double
    var animatableData: Double {
        get { value * 2 }
        set { value = newValue / 2 }
    }
}

@Animatable
private struct SingleValue {
    var size: CGSize
}

@MainActor
struct AnimatableMacroTests {
    @Observable
    fileprivate final class Model {
        var value = 0.0
        var marked = false
    }

    @Test func synthesizesAnElementwiseVectorAndKeepsManualWitnesses() {
        var vector = AnimatableValues(2.0, Float(3), CGFloat(6))
        #expect(vector.magnitudeSquared == 49)
        #expect(vector - .zero == vector)
        vector.scale(by: 0.5)
        #expect(vector == AnimatableValues(1.0, Float(1.5), CGFloat(3)))
        #expect((vector + vector).value.2 == 6)

        var generic = AnimatedValue(value: Angle.degrees(30))
        generic.animatableData = AnimatableValues(Double.pi, 0.25)
        #expect(abs(generic.value.degrees - 180) < 0.01)
        #expect(generic.doubled == 0.5)

        var single = SingleValue(size: .zero)
        single.animatableData = AnimatableValues(AnimatablePair<CGFloat, CGFloat>(4, 6))
        #expect(single.size == CGSize(width: 4, height: 6))

        var manual = ManualValue(value: 2)
        manual.animatableData = 8
        #expect(manual.value == 4)
    }

    @Test func anAnnotatedViewInterpolatesItsInputsAndUsesTheLatestIgnoredValue() {
        struct Screen: View {
            let model: Model
            var body: some View {
                AnimatedLabel(progress: model.value, angle: .degrees(model.value * 90), suffix: model.marked ? "updated" : "initial")
            }
        }
        let model = Model()
        let host = TestHost(Screen(model: model))
        #expect(host.texts == ["0/0/initial/true"])
        withAnimation(.linear(duration: 1)) {
            model.value = 1
            model.marked = true
        }
        host.flush()
        host.advance(by: 0.5)
        #expect(host.texts == ["50/45/updated/true"])
        host.finishAnimations()
        #expect(host.texts == ["100/90/updated/true"])
    }

    @Test func anAnnotatedShapeInterpolatesTheRenderedPath() {
        struct Screen: View {
            let model: Model
            var body: some View {
                let progress = CGFloat(model.value)
                AnimatedRect(width: 10 + 40 * progress, corner: CGPoint(x: 20 * progress, y: 10 * progress), filled: model.marked)
                    .fill(.red).frame(width: 100, height: 40)
            }
        }
        let model = Model()
        let host = TestHost(Screen(model: model))
        func bounds() -> CGRect? {
            host.allViews.compactMap { view -> CGRect? in
                if case .shape(let shape) = view.content { return shape.path.boundingRect }
                return nil
            }.first
        }
        #expect(bounds() == CGRect(x: 0, y: 0, width: 10, height: 4))
        withAnimation(.linear(duration: 1)) {
            model.value = 1
            model.marked = true
        }
        host.flush()
        host.advance(by: 0.5)
        #expect(bounds() == CGRect(x: 10, y: 5, width: 30, height: 8))
        host.finishAnimations()
        #expect(bounds() == CGRect(x: 20, y: 10, width: 50, height: 8))
    }
}
