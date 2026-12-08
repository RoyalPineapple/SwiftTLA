import Testing
@testable import SwiftTLA
import SwiftTLAMacros

@Suite("PlusCal multi-binding Choose")
struct MultiBindingChooseTests {
    @Test("two ordered ranges lower to nested existential choices and enumerate their product")
    func lowersAndEnumeratesOrderedRanges() throws {
        let selectedField = Var<Int>("selected")
        let algorithm = Algorithm("PairChoice") {
            Each(MultiBindingChooseModel.Node.all) { _ in
                Do(TestControlLabel.choose) {
                    Choose(1...2, 10...11) { first, second in
                        Assign(selectedField, to: first.expr * 100 + second.expr)
                    }
                }
            }
        }.withFormalDeclarations([Variable(selectedField, 0)])

        #expect(algorithm.validate().isEmpty)
        let spec = try loweredSourceSpecification(algorithm)
        let compilation = try spec.compile()
        let initial = try #require(try CompiledRuntime(compilation: compilation).initialStates().first)
        let choose = try #require(compilation.layout.testActionID(named: "choose"))
        let successors = try CompiledRuntime(compilation: compilation).successors(for: choose, from: initial).map(\.state)
        let selected = try #require(compilation.layout.testVariableID(named: "selected"))
        let values = try Set(successors.map { try $0.value(for: selected).rendered(using: compilation.layout) })
        #expect(values == [.int(110), .int(111), .int(210), .int(211)])
        #expect(try compilation.render().tlaBundle.tla.contains("\\E"))
    }

    @Test("macro parser produces the same nested choice model as the builder")
    func parserBuilderFidelity() throws {
        let compilation = try syntaxSpecification(MultiBindingChooseModel.self, in: "MultiBindingChooseTests.swift")
        let initial = try #require(try CompiledRuntime(compilation: compilation).initialStates().first)
        let choose = try #require(compilation.layout.testActionID(named: "choose"))
        let selected = try #require(compilation.layout.testVariableID(named: "selected"))
        let successors = try CompiledRuntime(compilation: compilation)
            .successors(for: choose, from: initial)
        let values = try Set(successors.map {
            try $0.state.value(for: selected).rendered(using: compilation.layout)
        })
        #expect(values == [.int(110), .int(111), .int(210), .int(211)])
        #expect(try compilation.render().tlaBundle.tla.contains("\\E"))
    }
}

@TLAModel
private enum MultiBindingChooseModel {

    enum Node: Int, CaseIterable, FiniteTLAValueDomain {
        case only = 0
        static var defaultValue: Self { .only }
        static let finiteValues = allCases
    }

    struct State {
        var selected: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case choose
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "MultiBindingChoose") { state in
            let multiBindingChoose = Algorithm(label: "MultiBindingChoose") {
                Each(Node.all) { _ in
                    Do(Action.choose) {
                        Choose(1...2, 10...11) { first, second in
                            Assign(state.selected, to: first.expr * 100 + second.expr)
                        }
                    }
                }
            }
            multiBindingChoose
        }
    }
}
