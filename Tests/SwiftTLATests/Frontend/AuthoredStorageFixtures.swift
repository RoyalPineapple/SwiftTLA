import SwiftTLA
import SwiftTLAMacros

/// Each piece of state is spelled in a way that once made generated code store or compute with a type of its own:
/// a record with a `String` field, used in State and as an action payload; a record with a `String` field used
/// only as a payload; a `FormalDictionary` of integers; and a Swift dictionary of Swift sets keyed by the model's
/// own enum.
@TLAModel
struct AuthoredStorageModel {
    enum Node: String, CaseIterable, FiniteTLAValueDomain {
        case a, b
        static var defaultValue: Self { .a }
        static let finiteValues = allCases
    }

    struct Note: Hashable, Sendable {
        let label: String
        let count: Int
    }

    struct Tag: Hashable, Sendable {
        let name: String
    }

    private(set) var note: Note = Note(label: "start", count: 0)
    private(set) var counts: FormalDictionary<Int, Int> = [1: 0, 2: 0]
    private(set) var links: [Node: Set<Node>] = [Node.a: Set<Node>([]), Node.b: Set<Node>([])]

    var notes: Set<Note> { Set([Note(label: "x", count: 1), Note(label: "y", count: 2)]) }
    var tags: Set<Tag> { Set([Tag(name: "t")]) }

    @Action("write") mutating func write(@In(\Self.notes) note written: Note) throws {
        try require(note.count == 0)
        note = written
        counts[written.count] = counts[written.count]! + 1
    }

    @Action("link") mutating func link(from: Node) throws {
        try require(links[from]!.isEmpty)
        links[from] = Set([Node.b])
    }

    @Action("mark") mutating func mark(@In(\Self.tags) tag: Tag) throws {
        try require(note.count == 0 && tag.name == "t")
        note = Note(label: tag.name, count: 3)
    }

    @Invariant("OneWrite") var oneWrite: Bool { counts[1]! + counts[2]! <= 1 }
}
