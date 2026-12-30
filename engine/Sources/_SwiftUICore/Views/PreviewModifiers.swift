import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

@MainActor
public protocol PreviewModifier {
    associatedtype Context = Void
    associatedtype Body: View
    typealias Content = PreviewModifierContent

    static func makeSharedContext() async throws -> Context
    @ViewBuilder func body(content: Content, context: Context) -> Body
}

extension PreviewModifier where Context == Void {
    public static func makeSharedContext() async throws {}
}

public struct PreviewModifierContent: View {
    let content: AnyView
    public var body: some View { content }
}

public enum Preview {
    public enum ViewTraits {}
}

@MainActor
public struct PreviewTrait<Subject> {
    let apply: (AnyView, PreviewContextStore) async throws -> AnyView
}

extension PreviewTrait where Subject == Preview.ViewTraits {
    public static func modifier<M: PreviewModifier>(_ modifier: M) -> Self {
        Self { content, store in
            let context = try await store.context(for: M.self)
            return AnyView(modifier.body(content: PreviewModifierContent(content: content), context: context))
        }
    }

    public static func fixedLayout(width: CGFloat, height: CGFloat) -> Self {
        Self { content, _ in AnyView(content.frame(width: max(0, width), height: max(0, height))) }
    }

    public static var sizeThatFitsLayout: Self {
        Self { content, _ in AnyView(content.fixedSize()) }
    }
}

/// An explicit lifetime for the models shared by a group of previews.
@MainActor
public final class PreviewContextStore {
    private final class ContextTask {
        let task: Task<UncheckedSendable<Any>, any Error>
        init(_ task: Task<UncheckedSendable<Any>, any Error>) { self.task = task }
    }

    private var tasks: [ObjectIdentifier: ContextTask] = [:]

    public init() {}

    /// Creates a view that can be mounted in the regular SwiftUI view graph.
    public func preview<Content: View>(traits: [PreviewTrait<Preview.ViewTraits>] = [],
                                       @ViewBuilder content: () -> Content) async throws -> AnyView {
        var preview = AnyView(content())
        for trait in traits { preview = try await trait.apply(preview, self) }
        return preview
    }

    fileprivate func context<M: PreviewModifier>(for modifier: M.Type) async throws -> M.Context {
        let id = ObjectIdentifier(modifier)
        let record: ContextTask
        if let existing = tasks[id] {
            record = existing
        } else {
            record = ContextTask(Task { @MainActor in UncheckedSendable(try await modifier.makeSharedContext() as Any) })
            tasks[id] = record
        }
        do {
            let context = try await record.task.value
            return context.value as! M.Context
        } catch {
            if tasks[id] === record { tasks.removeValue(forKey: id) }
            throw error
        }
    }
}
