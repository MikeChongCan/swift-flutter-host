import _SwiftUICore

struct StressChat: View {
    @State private var replies = 0
    private static let historyCount = 1_000

    var body: some View {
        ScrollViewReader { proxy in
            VStack(spacing: 8) {
                Text(verbatim: "\(Self.historyCount + replies) messages").font(.headline)
                HStack {
                    Button("Earlier") { proxy.scrollTo(0, anchor: .top) }
                    Button("Middle") { proxy.scrollTo(480, anchor: .center) }
                    Button("Latest") { proxy.scrollTo(Self.historyCount + replies - 1, anchor: .bottom) }
                    Button("Send") { replies += 1 }
                }
                .buttonStyle(.bordered)
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(0..<(Self.historyCount + replies), id: \.self) { id in
                            StressBubble(id: id, isReply: id >= Self.historyCount)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                }
                .defaultScrollAnchor(.bottom, for: .initialOffset)
            }
        }
        .padding(.top, 8)
    }
}

private struct StressBubble: View {
    let id: Int
    let isReply: Bool
    @State private var reacted = false

    private var isOutgoing: Bool { id.isMultiple(of: 2) }

    private static let messages = [
        "On my way.",
        "Meet me at the footbridge after lunch. The path through the garden is open again.",
        "Thanks!",
        "The forecast cleared up. I packed an extra layer and water, so we can take the longer route if everyone is ready.",
        "I saved a table by the window.\nLet me know when you reach the café.",
        "The sign says 東京 station is one stop away. 🧭",
        "Got it. See you soon.",
        "Take the second left past the library. There is a small bakery on the corner, then a gate leading to the courtyard.",
    ]

    var body: some View {
        HStack {
            if isOutgoing { Spacer(minLength: 42) }
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: "\(isOutgoing ? "Morgan" : "Sam") · \(id + 1)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("stress-chat-\(id)")
                Text(verbatim: isReply ? "I’ll bring the trail map." : Self.messages[id % Self.messages.count])
                    .accessibilityIdentifier("stress-chat-body-\(id)")
                if id == 999 {
                    Button(reacted ? "Liked" : "React") { reacted.toggle() }
                        .buttonStyle(.borderless)
                } else if id.isMultiple(of: 9) {
                    Text("👍 2").font(.caption).accessibilityIdentifier("stress-chat-reaction-\(id)")
                } else if isReply || id.isMultiple(of: 7) {
                    Text(isReply ? "Sent" : "Edited").font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(isOutgoing ? Color.blue.opacity(0.16) : Color.gray.opacity(0.16), in: RoundedRectangle(cornerRadius: 14))
            if !isOutgoing { Spacer(minLength: 42) }
        }
    }
}

struct StressEditor: View {
    @State private var document = StressEditor.makeDocument()
    @State private var selection: TextSelection?
    @State private var narrow = false
    @State private var reopened = false

    var body: some View {
        VStack(spacing: 8) {
            HStack {
                Text("Field notes").font(.headline)
                Spacer()
                Button(narrow ? "Widen" : "Narrow") { narrow.toggle() }
                Button("Reopen") { reopened.toggle() }
            }
            Text(verbatim: "\(document.utf8.count) bytes").font(.caption)
            TextEditor(text: $document, selection: $selection)
                .font(.body)
                .accessibilityIdentifier("stress-editor")
                .id(reopened)
                .padding(.horizontal, narrow ? 48 : 0)
        }
        .padding(12)
    }

    private static func makeDocument() -> String {
        let limit = 50 * 1_024
        let end = "\nEnd of notes\n"
        let note = "The trail starts behind the library and climbs gently past a stone bridge. " +
            "Follow the cedar signs along the ridge until the river comes into view. " +
            "At the fork, take the path marked for the overlook and continue to the small shelter."
        let landmarks = "Landmarks: cafe\u{0301} · 東京 · 🧭 · شمال."
        var text = "Field notes\n\n"
        var available = limit - text.utf8.count - end.utf8.count
        for index in 0..<limit {
            let entry = "Entry \(index): \(note)\n\(landmarks)\n\n"
            let size = entry.utf8.count
            if size > available { break }
            text += entry
            available -= size
        }
        let extra = "The footpath follows the river. "
        text += String(String(repeating: extra, count: available / extra.count + 1).prefix(available))
        return text + end
    }
}
