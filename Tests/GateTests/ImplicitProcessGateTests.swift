import SwiftTLACheckedModel
import SwiftTLAGateCore
import Testing

struct ImplicitProcessGateTests {
    @Test func aSynchronousRegionCommitsAsOneTurn() throws {
        let source = """
            @TLAModel struct Ticket {
                private(set) var reserved = false
                private(set) var answered = false
                @Process private mutating func reserve() async throws {
                    reserved = true
                    if reserved { answered = true }
                }
            }
            """
        let result = Gate.check(source: source, file: "Ticket.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let model = try #require(result.models.first)
        let process = try #require(model.processes.first)
        let turns = try #require(process.plan?.turns)
        #expect(turns.count == 1)
        #expect(turns.first?.isImplicit == true)
        let action = try #require(model.actions.first)
        #expect(action.body.contains { if case .assign(let field, _, _) = $0 { field.index == 0 } else { false } })
        #expect(action.body.contains { if case .branch = $0 { true } else { false } })
    }

    @Test func anExplicitBoundarySeparatesTwoSynchronousRegions() throws {
        let source = """
            @TLAModel struct Ticket {
                private(set) var count = 0
                @Process private mutating func reserve() async throws {
                    count = 1
                    let result = try await named()
                    count = result + 2
                    count += 1
                }
                @Step private func named() -> Int { 4 }
            }
            """
        let result = Gate.check(source: source, file: "Ticket.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let model = try #require(result.models.first)
        let turns = try #require(model.processes.first?.plan?.turns)
        #expect(turns.map(\.isImplicit) == [true, false, true])
        #expect(turns[1].name == "named")
        #expect(turns[2].inputs.map(\.name) == ["result"])
    }
}
