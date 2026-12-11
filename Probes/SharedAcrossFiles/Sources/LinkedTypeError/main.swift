import ProbeKit
import SharedFormal

@attached(member, names: named(typeFacts), named(tlaModules), named(invariants))
macro AppModel() = #externalMacro(module: "AppModelPlugin", type: "AppModelMacro")

/// The model macro knows `Tally.total` takes `[Int]` and `Node.id` is `Int`, from the linked module,
/// so it reports both mistakes itself, on the author's source, before Swift sees generated code.
@AppModel
enum Mistyped {
    struct State {
        var limit: Int
        var owner: Node
    }

    static func passesAnIntAsASequence(_ state: State) -> Bool { Tally.total(state.limit) <= 3 }
}

@AppModel
enum MissingField {
    struct State {
        var owner: Node
    }

    static func readsAFieldNodeDoesNotHave(_ state: State) -> Bool { state.owner.name == 3 }
}
