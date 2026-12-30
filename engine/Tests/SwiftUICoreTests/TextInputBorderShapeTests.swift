import Foundation
import SwiftUIHeadless
import Testing
@testable import _SwiftUICore

@MainActor
@Suite struct TextInputBorderShapeTests {
    @Test func contoursAndInsetsUseTheControlBounds() {
        let frame = CGRect(x: 0, y: 0, width: 120, height: 36)
        let capsule = TextInputBorderShape.capsule
        let rounded = TextInputBorderShape.roundedRectangle
        #expect(capsule.path(in: frame).elements.first == .move(to: CGPoint(x: 18, y: 0)))
        #expect(rounded.path(in: frame).elements.first == .move(to: CGPoint(x: 6, y: 0)))
        #expect(capsule.inset(by: 2).path(in: frame).elements.first == .move(to: CGPoint(x: 18, y: 2)))
        #expect(rounded.inset(by: 2).path(in: frame).elements.first == .move(to: CGPoint(x: 6, y: 2)))
        #expect(capsule.inset(by: 18).path(in: frame).isEmpty)
    }

    @Test func theMatchingShapeUpdatesDrawingAndClippingInPlace() throws {
        func screen(_ border: TextInputBorderShape) -> some View {
            VStack {
                TextInputBorderShape.textInputBorder.fill(.blue).frame(width: 100, height: 40)
                Color.red.clipShape(.textInputBorder).frame(width: 100, height: 40)
            }.textInputBorderShape(border)
        }
        let host = TestHost(screen(.capsule))
        func contours() throws -> (drawn: HeadlessView, drawnPath: Path, clip: HeadlessView, clipPath: Path) {
            let drawn = try #require(host.allViews.first { if case .shape = $0.content { return true }; return false })
            let clipping = try #require(host.allViews.first { if case .effect(.clip) = $0.content { return true }; return false })
            guard case .shape(let shape) = drawn.content, case .effect(.clip(let clip)) = clipping.content else {
                throw CocoaError(.featureUnsupported)
            }
            return (drawn, shape.path, clipping, clip)
        }
        let first = try contours()
        #expect(first.drawnPath == first.clipPath)
        #expect(first.drawnPath.elements.first == .move(to: CGPoint(x: 20, y: 0)))
        host.graph.setRootView(screen(.roundedRectangle))
        host.flush()
        let second = try contours()
        #expect(first.drawn === second.drawn && first.clip === second.clip)
        #expect(second.drawnPath == second.clipPath)
        #expect(second.drawnPath.elements.first == .move(to: CGPoint(x: 6, y: 0)))
    }

    @Test func fieldsInheritTheContourAndAutomaticRestoresTheirStyle() throws {
        var edited = "Before"
        let value = Binding(get: { edited }, set: { edited = $0 })
        let host = TestHost(VStack {
            TextField("Name", text: value)
            SecureField("Key", text: .constant("hidden")).textInputBorderShape(.roundedRectangle)
            TextEditor(text: .constant("Notes"))
            TextField("Default", text: .constant("")).textInputBorderShape(.automatic)
        }.textInputBorderShape(.capsule), interfaceFamily: .phone)
        let fields = host.allViews.compactMap { view -> ResolvedTextField? in
            if case .textField(let field) = view.content { return field }
            return nil
        }
        #expect(fields.map(\.borderShape) == [.capsule, .roundedRectangle, .capsule, nil])
        #expect(fields.last?.style == .plain)
        #expect(host.backend.unsupported.contains("textInputBorderShape on this input host"))
        host.type("After")
        #expect(edited == "After")
    }

    @Test func phoneSearchClipsItsShellAndKeepsItsEditor() throws {
        func screen(_ border: TextInputBorderShape) -> some View {
            NavigationStack {
                Text("Results").searchable(text: .constant(""), placement: .navigationBarDrawer(displayMode: .always), prompt: "Find")
            }.textInputBorderShape(border)
        }
        let host = TestHost(screen(.capsule), interfaceFamily: .phone)
        let editor = try #require(host.allViews.first { if case .textField = $0.content { return true }; return false })
        let clip = try #require(editor.superviewChain.first { view in
            if case .effect(.clip) = view.content { return view.node?.path?.description.contains("searchInputClip") == true }
            return false
        })
        guard case .effect(.clip(let circle)) = clip.content else { return }
        #expect(circle.elements.first == .move(to: CGPoint(x: clip.frame.height / 2, y: 0)))
        host.graph.setRootView(screen(.roundedRectangle))
        host.flush()
        let replacement = try #require(host.allViews.first { if case .textField = $0.content { return true }; return false })
        #expect(editor === replacement)
        #expect(clip.content == .effect(.clip(TextInputBorderShape.roundedRectangle.path(in: CGRect(origin: .zero, size: clip.frame.size)))))
        if case .textField(let field) = replacement.content { #expect(field.borderShape == nil) }
    }

    @Test func desktopSearchUsesTheSameContourForItsBezelAndEditorClip() throws {
        let host = TestHost(_SearchField(prompt: "Find", text: .constant(""))
            .frame(width: 160)
            .textInputBorderShape(.capsule))
        let clip = try #require(host.allViews.first { if case .effect(.clip) = $0.content { return true }; return false })
        let fill = try #require(host.allViews.first { view in
            if case .shape(let shape) = view.content { return shape.fill != nil }
            return false
        })
        let expected = TextInputBorderShape.capsule.path(in: CGRect(origin: .zero, size: clip.frame.size))
        #expect(clip.content == .effect(.clip(expected)))
        if case .shape(let shape) = fill.content { #expect(shape.path == expected) }
        #expect(host.backend.unsupported.isEmpty)
    }
}

private extension HeadlessView {
    var superviewChain: [HeadlessView] {
        var result: [HeadlessView] = []
        var next = superview
        while let view = next {
            result.append(view)
            next = view.superview
        }
        return result
    }
}
