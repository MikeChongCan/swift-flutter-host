import Foundation
import Observation
import _SwiftUICore

@MainActor @Observable
private final class StressLinkCatalog {
    struct Entry {
        let title: String
        let subject: String
    }

    static let shared = StressLinkCatalog()

    // Each row reads these properties for itself. The catalog outlives the
    // navigation pages, and its contents stay fixed throughout the probe.
    private(set) var entries = [
        Entry(title: "Alpine Atlas", subject: "Mountain habitats"),
        Entry(title: "Coral Coast", subject: "Shoreline habitats"),
        Entry(title: "Maple Trail", subject: "Woodland habitats"),
        Entry(title: "Cedar Grove", subject: "Native trees"),
    ] + (5...80).map { Entry(title: "Field guide \($0)", subject: "Regional field notes") }

    private(set) var readingOptions = (1...96).map { "Reading option \($0)" }
}

private enum StressLinkRoute: Hashable {
    case shelf(Int)
    case detail(Int)
    case search(Int)
    case settings
}

// Weak witnesses report any destination values retained after Back,
// independently of the render tree or observation callback counts.
@MainActor private final class LinkPage {
    private struct Weak { weak var page: LinkPage? }
    private static var pages: [Weak] = []
    init() { Self.pages.append(Weak(page: self)) }
    static var live: Int {
        pages.removeAll { $0.page == nil }
        return pages.count
    }
}

struct StressLinks: View {
    static var livePages: Int { LinkPage.live }
    @State private var path: [StressLinkRoute] = []
    @State private var linkNumber = 0
    private let catalog = StressLinkCatalog.shared

    var body: some View {
        NavigationStack(path: $path) {
            VStack(alignment: .leading, spacing: 18) {
                Text("Catalog home")
                    .font(.title2)
                    .accessibilityIdentifier("stress-links-home")
                NavigationLink("Open shelf", value: StressLinkRoute.shelf(0))
                NavigationLink("Open search", value: StressLinkRoute.search(0))
                NavigationLink("Open settings", value: StressLinkRoute.settings)
                    .accessibilityIdentifier("stress-links-open-settings")
            }
            .padding()
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .navigationTitle("Catalog")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: StressLinkRoute.self) { route in
                switch route {
                case .shelf: StressLinkShelf(catalog: catalog)
                case .detail(let index): StressLinkDetail(catalog: catalog, index: index)
                case .search: StressLinkSearch(catalog: catalog)
                case .settings: StressLinkSettings(catalog: catalog)
                }
            }
        }
        .onOpenURL { url in
            guard url.scheme == "gate-view" else { return }
            let next = linkNumber + 1
            let route: StressLinkRoute
            switch url.host {
            case "shelf": route = .shelf(next)
            case "search": route = .search(next)
            default: return
            }
            // Reopening the same URL starts a fresh page, including its local
            // input and scroll state, with the same catalog model.
            linkNumber = next
            path = [route]
        }
    }
}

private struct StressLinkShelf: View {
    fileprivate let lifetime = LinkPage()
    let catalog: StressLinkCatalog

    var body: some View {
        List {
            Section {
                ForEach(catalog.entries.indices, id: \.self) { index in
                    StressLinkShelfRow(catalog: catalog, index: index)
                }
            } header: {
                Text("Shelf contents")
                    .accessibilityIdentifier("stress-links-shelf")
            }
        }
        .navigationTitle("Shelf")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct StressLinkShelfRow: View {
    let catalog: StressLinkCatalog
    let index: Int

    var body: some View {
        let entry = catalog.entries[index]
        NavigationLink(value: StressLinkRoute.detail(index)) {
            VStack(alignment: .leading, spacing: 4) {
                Text(entry.title)
                Text(entry.subject).font(.caption).foregroundStyle(.secondary)
            }
        }
        .accessibilityIdentifier("stress-links-item-\(index)")
    }
}

private struct StressLinkDetail: View {
    fileprivate let lifetime = LinkPage()
    let catalog: StressLinkCatalog
    let index: Int

    var body: some View {
        let entry = catalog.entries[index]
        VStack(alignment: .leading, spacing: 12) {
            Text("Catalog detail")
                .accessibilityIdentifier("stress-links-detail")
            Text(entry.title).font(.title2)
            Text(entry.subject)
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .navigationTitle("Details")
        .navigationBarTitleDisplayMode(.inline)
    }
}

@MainActor private final class StressQuery: ObservableObject {
    @Published var text = ""
}

private struct StressLinkSearch: View {
    fileprivate let lifetime = LinkPage()
    let catalog: StressLinkCatalog
    @StateObject private var search = StressQuery()
    private var query: String { search.text }

    var body: some View {
        let matches = query.isEmpty ? [] : catalog.entries.indices.filter {
            catalog.entries[$0].title.range(of: query, options: .caseInsensitive) != nil
        }
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Search catalog")
                    .accessibilityIdentifier("stress-links-search")
                TextField("Search titles", text: $search.text)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityIdentifier("stress-links-query")
            }
            .padding(.horizontal)
            if query.isEmpty {
                Spacer(minLength: 0)
            } else if matches.isEmpty {
                Text("No matching titles").padding(.horizontal)
                Spacer(minLength: 0)
            } else {
                List(matches, id: \.self) { index in
                    StressLinkSearchResult(catalog: catalog, index: index, query: query)
                }
            }
        }
        .padding(.top)
        .navigationTitle("Search")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct StressLinkSearchResult: View {
    let catalog: StressLinkCatalog
    let index: Int
    let query: String

    var body: some View {
        Text(highlightedTitle)
            .accessibilityIdentifier("stress-links-result-\(index)")
    }

    private var highlightedTitle: AttributedString {
        var title = AttributedString(catalog.entries[index].title)
        if let match = title.range(of: query, options: .caseInsensitive) {
            title[match][TextAttributes.ForegroundColorAttribute.self] = .blue
            title[match].inlinePresentationIntent = .stronglyEmphasized
        }
        return title
    }
}

private struct StressLinkSettings: View {
    fileprivate let lifetime = LinkPage()
    let catalog: StressLinkCatalog

    var body: some View {
        Form {
            Section {
                ForEach(catalog.readingOptions.indices, id: \.self) { index in
                    StressLinkSettingRow(catalog: catalog, index: index)
                }
            } header: {
                Text("Settings options")
                    .accessibilityIdentifier("stress-links-settings")
            }
        }
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct StressLinkSettingRow: View {
    let catalog: StressLinkCatalog
    let index: Int
    @State private var enabled = false

    var body: some View {
        Toggle(catalog.readingOptions[index], isOn: $enabled)
            .accessibilityIdentifier("stress-links-setting-\(index)")
    }
}
