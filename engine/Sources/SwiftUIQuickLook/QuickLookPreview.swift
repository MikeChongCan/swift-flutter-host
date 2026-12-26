import Foundation
import _SwiftUICore

extension View {
    /// Opens the file in the app that the user has for it whenever `item` gets one. There is no view of our own for it, so what iOS does when its
    /// preview is closed happens when the user is back in this app: `item` turns nil. At once if nothing opens the file.
    public func quickLookPreview(_ item: Binding<URL?>) -> some View { modifier(QuickLookModifier(item: item)) }
}

private struct QuickLookModifier: ViewModifier {
    /// `waiting`: the scene is not active. Android lets no app open another one from the background, and the way back could not be told.
    enum Stage { case closed, waiting, opening, away }

    @Binding var item: URL?
    @State private var stage = Stage.closed
    @Environment(\._filePreview) private var preview
    @Environment(\.scenePhase) private var phase

    func body(content: Content) -> some View {
        content
            .onChange(of: item, initial: true) { _, file in
                stage = file == nil ? .closed : .waiting
                if let file, phase == .active { open(file) }
            }
            .onChange(of: phase) { _, phase in
                switch stage {
                case .waiting where phase == .active: if let item { open(item) }
                case .opening where phase != .active: stage = .away
                case .away where phase == .active:
                    stage = .closed
                    item = nil
                default: break
                }
            }
    }

    private func open(_ file: URL) {
        stage = .opening
        let (item, stage) = ($item, $stage)
        preview.present(file) { isOpen in
            guard !isOpen, item.wrappedValue == file else { return }
            stage.wrappedValue = .closed
            item.wrappedValue = nil
        }
    }
}
