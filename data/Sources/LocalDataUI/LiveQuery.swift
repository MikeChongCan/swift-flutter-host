import Foundation
import LocalData
#if canImport(_SwiftUICore)
import _SwiftUICore
#else
import SwiftUI
#endif

private enum LocalDatabaseKey: EnvironmentKey {
    static let defaultValue: Database? = nil
}

extension EnvironmentValues {
    public var localDatabase: Database? {
        get { self[LocalDatabaseKey.self] }
        set { self[LocalDatabaseKey.self] = newValue }
    }
}

extension View {
    public func localDatabase(_ database: Database?) -> some View {
        environment(\.localDatabase, database)
    }
}

extension Scene {
    public func localDatabase(_ database: Database?) -> some Scene {
        environment(\.localDatabase, database)
    }
}

public enum LiveQueryState<R: LocalRecord>: Sendable {
    case loading
    case value([R])
    case failed(any Error)
}

public enum LiveQueryError: LocalizedError, Sendable {
    case missingDatabase

    public var errorDescription: String? {
        "LiveQuery needs a database. Attach .localDatabase(_:) to an ancestor view or scene."
    }
}

/// Observes a query for the lifetime of the view's state. A new database or SQL suffix starts a new query.
@MainActor @propertyWrapper
public struct LiveQuery<R: LocalRecord>: DynamicProperty {
    @Environment(\.localDatabase) private var database
    @StateObject private var subscription = LiveQuerySubscription<R>()
    private let suffix: SQL

    public init(_ record: R.Type, _ suffix: SQL = "") {
        self.suffix = suffix
    }

    public var wrappedValue: LiveQueryState<R> {
        subscription.state(database: database, suffix: suffix)
    }
}

@MainActor
final class LiveQuerySubscription<R: LocalRecord>: ObservableObject {
    @Published private var result: LiveQueryState<R> = .loading
    private var hasResult = false
    private var database: Database?
    private var suffix: SQL = ""
    private var task: Task<Void, Never>?

    deinit { task?.cancel() }

    func state(database: Database?, suffix: SQL) -> LiveQueryState<R> {
        if self.database !== database || self.suffix != suffix {
            task?.cancel()
            task = nil
            self.database = database
            self.suffix = suffix
            hasResult = false
            if let database {
                task = Task { [weak self] in
                    guard !Task.isCancelled else { return }
                    do {
                        for try await rows in database.observe(R.self, suffix) {
                            guard !Task.isCancelled else { return }
                            self?.publish(.value(rows))
                        }
                    } catch {
                        guard !Task.isCancelled else { return }
                        self?.publish(.failed(error))
                    }
                }
            }
        }
        guard database != nil else { return .failed(LiveQueryError.missingDatabase) }
        return hasResult ? result : .loading
    }

    private func publish(_ state: LiveQueryState<R>) {
        // Publish from the observation task, after SwiftUI has finished evaluating the body.
        hasResult = true
        result = state
    }
}
