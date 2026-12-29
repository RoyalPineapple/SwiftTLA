import SwiftTLACheckedModel
import SwiftTLAExport
import SwiftTLAGateCore
import Testing

struct FixedMemberAssumptionTests {
    private let child = """
        @TLAModel struct Member {
            private(set) var on = false
            @Action mutating func flip() { on = !on }
            @Assumption var configured: Bool { false }
        }
        """

    @Test("A fixed member assumption is a named module-level ASSUME")
    func fixedBinding() throws {
        let source = child + """

            @TLAModel struct Board {
                @Owned private(set) var lamp = Member()
                @Action mutating func flip() { lamp.flip() }
                @Assumption var ready: Bool { true }
            }
            """
        let result = Gate.check(source: source, file: "Board.swift")
        let board = try #require(result.models.first { $0.name.swift == "Board" }, "\(result.diagnostics)")
        let assumptions = board.claims.filter { $0.role == .assumption }
        #expect(assumptions.map(\.name.swift) == ["lamp.configured", "ready"])
        #expect(assumptions.allSatisfy { $0.condition.readFields.isEmpty })
        let exported = try board.exported()
        #expect(exported.tla.contains("ASSUME lamp_configured"))
        #expect(exported.tla.contains("ASSUME ready"))
        #expect(!exported.configuration.contains("INVARIANT lamp_configured"))
    }

    @Test("A local cannot hide a member field from a startup assumption")
    func fixedGetterStillRejectsState() {
        let source = child + """
            @TLAModel struct Board {
                @Owned private(set) var lamp = Member()
                @Action mutating func flip() { lamp.flip() }
                @Assumption var fixed: Bool {
                    let chosen = lamp.on
                    return !chosen
                }
            }
            """
        let result = Gate.check(source: source, file: "Board.swift")
        #expect(!result.models.contains { $0.name.swift == "Board" })
        #expect(result.diagnostics.contains { $0.message.contains("constants and settings only") })
    }

    @Test("Empty copies cannot turn a false fixed assumption into a vacuous roster check")
    func noDynamicBinding() throws {
        let source = child + """

            @TLAModel struct Board {
                @Owned private(set) var lamps: [MemberID<Member>: Member] = [:]
                @Action mutating func add(_ id: MemberID<Member>) throws {
                    try #when(lamps[id] == nil)
                    lamps[id] = Member()
                }
            }
            """
        let result = Gate.check(source: source, file: "Board.swift", copies: ["lamps": 1])
        #expect(!result.models.contains { $0.name.swift == "Board" })
        #expect(result.diagnostics.contains { $0.message.contains("@Assumption `configured` of `lamps`") })
    }
}
