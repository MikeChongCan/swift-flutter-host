#if !canImport(Darwin) || compiler(<6.4)
import Foundation

/// The part of a document operation's progress assigned to a writer.
public struct Subprogress: ~Copyable, Sendable {
    private let parent: ProgressManager
    private let count: Int

    fileprivate init(parent: ProgressManager, count: Int) {
        self.parent = parent
        self.count = count
    }

    public consuming func start(totalCount: Int?) -> ProgressManager {
        ProgressManager(totalCount: totalCount, parent: parent.progress, assigned: count)
    }
}

public final class ProgressManager: @unchecked Sendable {
    fileprivate let progress: Progress
    private let lock = NSLock()

    public init(totalCount: Int?) {
        progress = Progress(totalUnitCount: Int64(totalCount ?? -1))
    }

    fileprivate init(totalCount: Int?, parent: Progress, assigned: Int) {
        progress = Progress(totalUnitCount: Int64(totalCount ?? -1), parent: parent, pendingUnitCount: Int64(assigned))
    }

    public var totalCount: Int? { progress.isIndeterminate ? nil : Int(progress.totalUnitCount) }
    public var completedCount: Int { Int(progress.completedUnitCount) }
    public var fractionCompleted: Double { progress.fractionCompleted }
    public var isIndeterminate: Bool { progress.isIndeterminate }
    public var isFinished: Bool { progress.isFinished }

    public func subprogress(assigningCount count: Int) -> Subprogress { Subprogress(parent: self, count: max(0, count)) }

    public func complete(count: Int = 1) {
        guard count > 0 else { return }
        lock.withLock {
            let next = progress.completedUnitCount.addingReportingOverflow(Int64(count))
            progress.completedUnitCount = next.overflow ? .max : next.partialValue
        }
    }
}
#endif
