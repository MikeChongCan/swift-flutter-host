import Foundation
import UniformTypeIdentifiers
@_spi(FlutterBackend) import _SwiftUICore
#if os(Android) || os(Linux)
@_spi(FlutterBackend) import SwiftUIPortability
#endif

/// Dart owns pointer routing. The Swift session owns the providers until
/// cancellation or a single drop. A late Android callback must match its token.
@MainActor
final class SessionTransfer {
    private var interaction: DragInteraction?
    private var token = ""
    private var answered = false
    private var exporting: Task<Void, Never>?
    private var shares: [DragEnvelope] = []

    func takeAnswer() -> Bool {
        defer { answered = false }
        return answered
    }

    func cancel() {
        interaction?.cancel()
        clear()
    }

    private func clear() {
        exporting?.cancel()
        exporting = nil
        interaction = nil
        token = ""
    }

    func deliverShares() {
        let batch = shares
        shares.removeAll()
        for share in batch {
            let providers = share.items.compactMap { $0.provider() }
            guard providers.count == share.items.count else {
                HostLog.write("error: cannot open one or more shared items")
                continue
            }
            let activity = NSUserActivity(activityType: "dev.swift_host.share")
            activity.title = share.subject
            let urls = share.items.compactMap { item -> URL? in
                if let file = item.file { return URL(fileURLWithPath: file) }
                guard let value = item.link ?? item.text, !value.contains(where: \.isWhitespace),
                      let url = URL(string: value), let scheme = url.scheme?.lowercased(),
                      scheme == "https" || scheme == "http", url.host != nil else { return nil }
                return url
            }
            activity.userInfo = ["items": providers, "text": share.items.compactMap(\.text), "urls": urls]
            activity.webpageURL = urls.first { !$0.isFileURL }
            if AppRuntime.continueUserActivity(activity) { continue }
            if urls.isEmpty || !AppRuntime.handleOpenURLs(urls) { HostLog.write("No view handles the incoming share") }
            else if urls.count != share.items.count { HostLog.write("Incoming shared text needs onContinueUserActivity") }
        }
    }

    func event(session: Session, node: Int32, phase: Double, x: Double, y: Double, text: String) {
        answered = false
        guard x.isFinite, y.isFinite, !text.isEmpty else { return }
        let point = CGPoint(x: x, y: y)
        let backend = session.backend
        if phase == 0 {
            cancel()
            guard let origin = backend.node(node),
                  let drag = DragInteraction(source: origin, location: point) else { return }
            token = text
            interaction = drag
            answered = true
            #if os(Android)
            if drag.allowsExport {
                let providers = drag.providers.compactMap { $0.publicRepresentations() }
                guard !providers.isEmpty else { return }
                exporting = Task { [weak self, weak backend] in
                    do {
                        let offer = try await DragEnvelope.exportItems(providers, token: text)
                        guard let self, self.token == text, !Task.isCancelled else { return }
                        backend?.dragOffer(offer)
                    } catch {
                        if !Task.isCancelled { HostLog.write("error: Android drag export failed: \(error)") }
                    }
                }
            }
            #endif
            return
        }
        if phase == 5 || phase == 6 || phase == 8 {
            guard let envelope = try? JSONDecoder().decode(DragEnvelope.self, from: Data(text.utf8)),
                  !envelope.token.isEmpty, !envelope.items.isEmpty else {
                HostLog.write("error: invalid Android drop")
                return
            }
            if phase == 8 {
                shares.append(envelope)
                if session.canDeliverShare { deliverShares() }
                answered = true
            } else if phase == 5 {
                cancel()
                token = envelope.token
                interaction = DragInteraction(external: envelope.items.map { $0.offeredProvider() })
                answered = true
            } else if envelope.token == token, let interaction {
                defer { clear() }
                let items = envelope.items.compactMap { $0.provider() }
                guard items.count == envelope.items.count else {
                    interaction.cancel()
                    HostLog.write("error: Android drop could not read all items")
                    return
                }
                interaction.replaceExternalItems(items)
                answered = interaction.drop(backend.node(node), at: point)
            }
            return
        }
        guard text == token, let interaction else { return }
        switch phase {
        case 1: answered = interaction.hover(backend.node(node), at: point)
        case 2:
            answered = interaction.drop(backend.node(node), at: point)
            clear()
        case 3: cancel()
        case 4:
            interaction.finishExternalCopy(accepted: true)
            clear()
        case 7: interaction.movedSource(to: point)
        case 9: answered = interaction.matches(backend.node(node))
        case 10: interaction.springLoad(backend.node(node))
        default: HostLog.write("error: invalid drag phase")
        }
    }
}

struct DragEnvelope: Codable {
    struct Item: Codable {
        let mime: String
        var text: String?
        var link: String?
        var file: String?

        private var type: UTType {
            switch mime {
            case "text/plain": return .utf8PlainText
            case "text/uri-list": return .url
            case "image/*": return .image
            case "audio/*": return .audio
            case "video/*": return .movie
            default: return UTType(mimeType: mime) ?? .data
            }
        }

        func offeredProvider() -> NSItemProvider {
            // Android makes the content available only after ACTION_DROP.
            let provider = NSItemProvider()
            var offered = [type]
            if file != nil { offered.append(.fileURL) }
            for type in offered {
                provider.registerDataRepresentation(forTypeIdentifier: type.identifier, visibility: .ownProcess) { done in
                    done(nil, CocoaError(.fileReadNoPermission))
                    return nil
                }
            }
            return provider
        }

        func provider() -> NSItemProvider? {
            if let file {
                let url = URL(fileURLWithPath: file)
                guard let provider = NSItemProvider(contentsOf: url) else { return nil }
                if !provider.hasItemConformingToTypeIdentifier(type.identifier) {
                    provider.registerFileRepresentation(forTypeIdentifier: type.identifier, fileOptions: [], visibility: .ownProcess) { done in
                        done(url, false, nil)
                        return nil
                    }
                }
                return provider
            }
            if let link, let url = URL(string: link), url.scheme != nil, !url.isFileURL {
                return NSItemProvider(object: url as NSURL)
            }
            if let text { return NSItemProvider(object: text as NSString) }
            return nil
        }
    }

    let token: String
    var items: [Item]
    var subject: String?

    #if os(Android) || os(Linux)
    static func exportItems(_ providers: [NSItemProvider], token: String) async throws -> String {
        var result = DragEnvelope(token: token, items: [])
        for provider in providers {
            try Task.checkCancellation()
            let identifiers = provider.registeredTypeIdentifiers
            if identifiers.contains(UTType.fileURL.identifier),
               let url = try await provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier) as? NSURL,
               let file = url.path {
                let mime = UTType(filenameExtension: (file as NSString).pathExtension)?.preferredMIMEType
                result.items.append(Item(mime: mime ?? "application/octet-stream", file: file))
            } else if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier),
                      let url = try await provider.loadItem(forTypeIdentifier: UTType.url.identifier) as? NSURL,
                      !url.isFileURL {
                result.items.append(Item(mime: "text/uri-list", link: url.absoluteString))
            } else if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier),
                      let text = try await provider.loadItem(forTypeIdentifier: UTType.plainText.identifier) as? NSString {
                result.items.append(Item(mime: "text/plain", text: text as String))
            } else if let id = identifiers.first {
                let file = try await copyForExport(provider, type: id)
                result.items.append(Item(mime: UTType(id)?.preferredMIMEType ?? "application/octet-stream", file: file.path))
            }
        }
        return String(decoding: try JSONEncoder().encode(result), as: UTF8.self)
    }

    // A provider's temporary file is only valid inside its callback. Copy
    // before returning. The read-only Android grant can outlive the gesture.
    private static func copyForExport(_ provider: NSItemProvider, type: String) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            _ = provider.loadFileRepresentation(forTypeIdentifier: type) { file, error in
                guard let file else { return continuation.resume(throwing: error ?? CocoaError(.fileReadUnknown)) }
                do {
                    let files = FileManager.default
                    let directory = files.temporaryDirectory.appendingPathComponent("drag-exports")
                        .appendingPathComponent(UUID().uuidString)
                    try files.createDirectory(at: directory, withIntermediateDirectories: true)
                    let url = directory.appendingPathComponent(file.lastPathComponent)
                    try files.copyItem(at: file, to: url)
                    continuation.resume(returning: url)
                } catch { continuation.resume(throwing: error) }
            }
        }
    }
    #endif
}
