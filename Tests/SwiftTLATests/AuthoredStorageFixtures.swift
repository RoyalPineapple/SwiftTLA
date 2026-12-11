import SwiftTLA
import SwiftTLAMacros

/// Each piece of state is spelled in a way that once made generated code store or compute with a type of its own:
/// a record with a `String` field, used in State and as an action payload; a record with a `String` field used
/// only as a payload; a `FormalDictionary` of integers; and a Swift dictionary of Swift sets keyed by the model's
/// own enum.
@TLAModel
enum AuthoredStorageModel {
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

    struct State {
        var note: Note = Note(label: "start", count: 0)
        var counts: FormalDictionary<Int, Int> = [1: 0, 2: 0]
        var links: [Node: Set<Node>] = [.a: [], .b: []]
    }

    enum Action: Hashable, Sendable {
        case write(note: Note)
        case link(from: Node)
        case mark(tag: Tag)
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { state in
            Do(Action.Label.write, over: SetExpr<Note>(Note(label: "x", count: 1), Note(label: "y", count: 2))) { written in
                Guard(state.note.count == 0)
                Assign(state.note, to: written)
                Assign(state.counts[written.count], to: state.counts[written.count] + 1)
            }
            Do(Action.Label.link, over: Node.all) { from in
                Guard(state.links[from].cardinality == 0)
                Assign(state.links[from], to: SetExpr<Node>(Node.b))
            }
            Do(Action.Label.mark, over: SetExpr<Tag>(Tag(name: "t"))) { tag in
                Guard(state.note.count == 0 && tag.name == "t")
                Assign(state.note, to: Note.expression(label: tag.name, count: 3))
            }
            Invariant("OneWrite") { state.counts[1] + state.counts[2] <= 1 }
        }
    }
}
