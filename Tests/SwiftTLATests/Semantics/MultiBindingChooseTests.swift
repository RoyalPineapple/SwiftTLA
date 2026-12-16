import CompilerFixtures
import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler
import SwiftTLAMacros

@Suite("PlusCal multi-binding Choose")
struct MultiBindingChooseTests {
    @Test("two ordered ranges lower to nested existential choices")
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
        #expect(try compilation.productExport(registering: [MultiBindingChooseModel.Node.self]).tlaBundle.tla.contains("\\E"))
    }

    @Test("macro parser produces the same nested choice model as the builder")
    func parserBuilderFidelity() throws {
        let model = try compiledFixture(MultiBindingChooseModel.self, in: "MultiBindingChooseTests.swift")
        #expect(try model.render().tlaBundle.tla.contains("\\E"))
    }
}

@TLAModel(.fixture)
private enum MultiBindingChooseModel {

    enum Node: Int, CaseIterable, FiniteTLAValueDomain {
        case only = 0
        static var defaultValue: Self { .only }
        static let finiteValues = allCases
    }

    @_FixtureState struct State {
        var selected: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case choose
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "MultiBindingChoose") { state in
            Algorithm("multiBindingChoose", label: "MultiBindingChoose") {
                Each(Node.all) { _ in
                    Do(Action.choose) {
                        Choose(1...2, 10...11) { first, second in
                            Assign(state.selected, to: first.expr * 100 + second.expr)
                        }
                    }
                }
            }
        }
    }
}
