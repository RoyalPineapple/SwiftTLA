import SwiftSyntax
import SwiftTLA

extension SwiftEmitter {
    /// The machine's actor is the library's `MachineActor`, the same type for every model: the model only names it.
    /// Its initializers come from the conformance `MacroCompilation` gives the machine (`UnconfiguredActorMachine` or
    /// `ConfiguredActorMachine`). A model with no input has no actor.
    func actorMembers() -> [DeclSyntax] {
        guard !model.api.actions.isEmpty else { return [] }
        return ["public typealias Actor = SwiftTLA.MachineActor<Self>"]
    }
}
