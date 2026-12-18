import SwiftTLA
import SwiftTLAMacros

@TLAEffects
public enum DraftSaveRequest: Hashable, Sendable {
    case write(request: Int, revision: Int)
}

/// A bounded editor with at most two pending writes.
@TLAModel(effects: DraftSaveRequest.self)
public struct DraftSave {
    @TLADomain(Set<Bool>([false, true]))
    public let acknowledgeEveryEdit: Bool

    private(set) public var revision: Int = 0
    private(set) public var savedRevision: Int = 0
    private(set) public var looksSaved: Bool = true
    private(set) public var nextRequest: Int = 1
    private(set) public var firstRequest: Int = 0
    private(set) public var firstRevision: Int = 0
    private(set) public var secondRequest: Int = 0
    private(set) public var secondRevision: Int = 0

    @Action("edit") public mutating func edit() throws {
        try require(revision < 2)
        revision += 1
        looksSaved = false
    }

    @Action("save") public mutating func save() throws {
        try require(savedRevision < revision && nextRequest <= 4 && (firstRequest == 0 || secondRequest == 0))
        if firstRequest == 0 {
            firstRequest = nextRequest
            firstRevision = revision
        } else {
            secondRequest = nextRequest
            secondRevision = revision
        }
        effects.write(request: nextRequest, revision: revision)
        nextRequest += 1
    }

    @Action("acknowledged") public mutating func acknowledged(@In(1...4) request: Int) throws {
        try require(firstRequest == request || secondRequest == request)
        if firstRequest == request {
            if firstRevision > savedRevision {
                savedRevision = firstRevision
            }
            firstRequest = 0
            firstRevision = 0
        } else {
            if secondRevision > savedRevision {
                savedRevision = secondRevision
            }
            secondRequest = 0
            secondRevision = 0
        }
        // The defect treats one acknowledgment as proof that every edit was saved.
        looksSaved = acknowledgeEveryEdit || savedRevision == revision
    }

    @Action("retire") public mutating func retire(@In(1...4) request: Int) throws {
        try require(firstRequest == request || secondRequest == request)
        if firstRequest == request {
            firstRequest = 0
            firstRevision = 0
        } else {
            secondRequest = 0
            secondRevision = 0
        }
    }

    @Invariant("truthfulBadge") public var truthfulBadge: Bool {
        !looksSaved || savedRevision == revision
    }
}

extension DraftSave.Action: Codable {}
