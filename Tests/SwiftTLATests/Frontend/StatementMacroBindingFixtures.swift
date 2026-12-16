import CompilerFixtures
import SwiftTLA
import SwiftTLAMacros

@TLAModel(.fixture)
enum StatementMacroBindingModel {
    typealias Count = Int

    @_FixtureState struct State {
        var source: Int = 9
        var destination: Int = 4
        var single: Int = 0
        var count: Int = 0
        var selectedCount: Int = 0
        var matched: Bool = false
    }

    enum Action: String, CaseIterable, Sendable {
        case apply
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { state in
            Algorithm("algorithm", label: "MacroBindings") {
                let count = Macro {
                    Assign(state.count, to: state.count + 1)
                }
                let countFrom = Macro { (_: MacroParameter<Int>, increment: MacroParameter<Count>) in
                    Assign(state.selectedCount, to: increment.expr)
                }
                let unary = Macro { (value: MacroParameter<Int>) in
                    Assign(state.single, to: value.expr)
                }
                let check = Macro { (flag: MacroParameter<Bool>, value: MacroParameter<Int>) in
                    Assign(flag, to: value == 9)
                }
                let copy = Macro { (target: MacroParameter<Int>, value: MacroParameter<Int>) in
                    Assign(target, to: value.expr)
                }
                Do(Action.apply) {
                    count()
                    countFrom(state.source, state.destination)
                    unary(state.destination)
                    check(state.matched, state.source)
                    copy(state.destination, state.source)
                }
            }
        }
    }
}
