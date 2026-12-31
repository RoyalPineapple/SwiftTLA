@testable import SwiftTLA
@testable import SwiftTLACompiler
import Testing

struct ChoiceScopeTests {
    @Test("A direct conditional action reports choice failure only in its selected branch")
    func directConditionalChoiceFailureIsBranchScoped() throws {
        let turn = try CheckedTurn(source: """
            @TLAModel struct ChoiceFailure {
                private(set) var attempt = true
                private(set) var selected = 0
                @Action mutating func select() {
                    if attempt {
                        let value = #choose(from: Set([1])) { member in false }
                        selected = value
                    } else { selected = 2 }
                }
            }
            """, declaration: "ChoiceFailure")
        let invariants = turn.bundle.cfg.split(separator: "\n").filter { $0.hasPrefix("INVARIANT ") }
        #expect(Set(invariants) == ["INVARIANT select_defined", "INVARIANT TypeOK"])
        let guardCondition = #"attempt => {member \in {1} : FALSE} /= {}"#
        #expect(try turn.definition("select_defined") == guardCondition)
        #expect(try turn.definition(turn.safety("select")) == guardCondition)
        #expect(try turn.definition(turn.failure("select")) == #"<<"noSatisfyingChoice", <<>>>>"#)
        #expect(try turn.definition("select").contains("ELSE selected' = 2"))
    }

    @Test("Rendering distinguishes selected arguments from formal operator state reads")
    func formalCallsDistinguishSelectedValuesFromCurrentState() throws {
        let turn = try CheckedTurn(source: """
            @TLAModel struct Distinction {
                private(set) var chosen = 0
                private(set) var copied = 0
                private(set) var observed = -1
                private func Echo(_ input: Int) -> Int { input }
                private func Read() -> Int { chosen }
                @Action mutating func pick() throws {
                    let selected = try #oneOf([1, 2])
                    try #when(selected == 2)
                    observed = Read()
                    chosen = selected
                    copied = Echo(selected)
                }
            }
            """, declaration: "Distinction")
        let rendered = try turn.definition("pick")
        #expect(rendered.contains(#"\E selected \in {1, 2} : selected = 2"#))
        #expect(rendered.contains("chosen' = selected"))
        #expect(rendered.contains("copied' = Echo(selected)"))
        #expect(rendered.contains("observed' = Read"))
        #expect(try turn.definition("Read") == "chosen")
        #expect(try turn.definition("Echo") == "input")
    }
}
