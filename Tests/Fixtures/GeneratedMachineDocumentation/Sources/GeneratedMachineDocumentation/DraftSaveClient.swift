import Foundation
import Observation
import SwiftTLA

/// One owner of the editor's decision state. File contents and transport stay with the caller.
@MainActor
@Observable
public final class DraftSaveClient {
    public enum Event: Sendable {
        case edit
        case save
        case completed(request: Int)
        case cancelled(request: Int)
        case timedOut(request: Int)
    }

    public enum RestoreError: Error, Equatable, Sendable {
        case unsupportedVersion(Int)
    }

    private struct Version: Decodable {
        let version: Int
    }

    private struct VersionZero: Decodable {
        let events: [DraftSave.Action]
    }

    private struct Journal: Codable {
        var version = 1
        var actions: [DraftSave.Action] = []
    }

    @ObservationIgnored private var journal: Journal
    private var machine: DraftSave.Machine
    private let persist: (Data) throws -> Void
    private let issue: (DraftSaveRequest) -> Void

    public var state: DraftSave.State { machine.state }
    public var snapshot: DraftSave.Machine.Snapshot { machine.snapshot }

    public init(restoring data: Data? = nil, persist: @escaping (Data) throws -> Void,
                issue: @escaping (DraftSaveRequest) -> Void) throws {
        journal = try Self.readJournal(data)
        machine = try DraftSave.Machine.makeMachine(configuration: .init(acknowledgeEveryEdit: false))
        self.persist = persist
        self.issue = issue
        // Plain send rebuilds decision state. It has no application receiver.
        for action in journal.actions { try machine.send(action) }
    }

    public func handle(_ event: Event) throws {
        let action: DraftSave.Action = switch event {
        case .edit: .edit
        case .save: .save
        case .completed(let request): .acknowledged(request: request)
        case .cancelled(let request), .timedOut(let request): .retire(request: request)
        }

        var requests: [DraftSaveRequest] = []
        let staged = machine.connect { _ in { request in requests.append(request) } }
        defer { staged.close() }
        try staged.send(action)

        var updated = journal
        updated.actions.append(action)
        try persist(JSONEncoder().encode(updated))
        journal = updated
        machine = staged.machine
        for request in requests { issue(request) }
    }

    /// Describes a refused event using the public editor state and no request identifiers.
    public func refusalSummary(for event: Event, error: any Error) -> String {
        guard case .completed(let request) = event,
              (error as? GeneratedMachineError) == .noMatchingSuccessor else {
            return "The editor did not apply this event."
        }
        let matches = request != 0 && (state.firstRequest == request || state.secondRequest == request)
        if matches {
            return "A pending write matched the completion. Check the callback wiring."
        }
        return "No pending write matched the completion. It may have finished, timed out, or been canceled."
    }

    /// Reissue pending writes unless the caller confirms that the service committed them.
    public func reconcile(knownCommitted: Set<Int>) throws {
        for case let .write(request, _) in pendingWrites where knownCommitted.contains(request) {
            try handle(.completed(request: request))
        }
        for request in pendingWrites {
            // A synchronous receiver may retire another request before it is reissued.
            guard pendingWrites.contains(request) else { continue }
            issue(request)
        }
    }

    private var pendingWrites: [DraftSaveRequest] {
        [(state.firstRequest, state.firstRevision), (state.secondRequest, state.secondRevision)]
            .filter { $0.0 != 0 }
            .map { .write(request: $0.0, revision: $0.1) }
    }

    private static func readJournal(_ data: Data?) throws -> Journal {
        guard let data else { return Journal() }
        let decoder = JSONDecoder()
        switch try decoder.decode(Version.self, from: data).version {
        case 0:
            return Journal(actions: try decoder.decode(VersionZero.self, from: data).events)
        case 1:
            return try decoder.decode(Journal.self, from: data)
        case let version:
            throw RestoreError.unsupportedVersion(version)
        }
    }
}
