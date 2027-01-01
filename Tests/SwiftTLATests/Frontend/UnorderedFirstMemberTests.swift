import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler
import enum SwiftTLAGateCore.GateRule

/// A Swift `Set` or `Dictionary` has no fixed first member: two equal values can list their members in different
/// orders. The reader rejects `.first` on one and points to `#choose(from:) { test }`, TLA+'s `CHOOSE`.
@Suite("The reader rejects the first member of a Set or Dictionary and reads choose as CHOOSE")
struct UnorderedFirstMemberTests {
    private static let message = "has no first member"

    private static func source(_ statement: String) -> String {
        """
        @TLAModel struct Pick {
            private(set) var members: Set<Int> = [2, 3, 5, 9]
            private(set) var table: [Int: Int] = [1: 2, 3: 4]
            private(set) var list: [Int] = [2, 3, 5, 9]
            private(set) var chosen = 0
            @TLAName("Pick") @Action mutating func pick() {
                \(statement)
            }
        }
        """
    }

    @Test("The first member of a Set field, a Dictionary field or its keys is an error at the call", arguments: [
        "chosen = members.first!",
        "chosen = members.first(where: { $0 > 2 })!",
        "chosen = members.first { $0 > 2 }!",
        "chosen = self.members.first { $0 > 2 }!",
        "chosen = table.first!.key",
        "chosen = table.first(where: { $0.value > 2 })!.key",
        "chosen = table.first { $0.value > 2 }!.key",
        "chosen = table.keys.first!",
        "chosen = table.keys.first(where: { $0 > 2 })!",
        "chosen = table.keys.first { $0 > 2 }!"
    ])
    func rejectsUnorderedFirst(statement: String) throws {
        // The statement is on line 7 of the model, where the gate refuses the call to `first`.
        #expect(try gateRefusals(in: Self.source(statement)) == [GateRefusal(.unorderedFirst, line: 7)])
        #expect(throws: SourceParseDiagnostic.self) { try CompiledModel(source: Self.source(statement), declarationNamed: "Pick") }
    }

    @Test("The first member of an Array field or a range is not this error", arguments: [
        "chosen = list.first!",
        "chosen = list.first(where: { $0 > 2 })!",
        "chosen = list.first { $0 > 2 }!",
        "chosen = (0..<3).first!",
        "chosen = (1...3).first(where: { $0 > 1 })!",
        "chosen = (1...3).first { $0 > 1 }!"
    ])
    func acceptsOrderedFirst(statement: String) {
        do {
            _ = try CompiledModel(source: Self.source(statement), declarationNamed: "Pick")
        } catch let diagnostic as SourceParseDiagnostic {
            #expect(!diagnostic.message.contains(Self.message), "\(diagnostic)")
        } catch {
            #expect(!String(describing: error).contains(Self.message), "\(error)")
        }
    }

    @Test("#choose(from:) with its trailing closure reads as CHOOSE", arguments: [
        "chosen = #choose(from: members) { $0 > 2 }",
        "chosen = #choose(from: members) { 3 <= $0 }"
    ])
    func readsChooseAsChoose(statement: String) throws {
        let tla = try CheckedTurn(source: Self.source(statement), declaration: "Pick").bundle.tla
        #expect(tla.contains("CHOOSE"), "\(tla)")
    }
}
