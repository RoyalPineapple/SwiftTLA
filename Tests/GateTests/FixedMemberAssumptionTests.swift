import Foundation
import SwiftTLACheckedModel
import SwiftTLAExport
import SwiftTLAGateCore
import Testing

struct FixedMemberAssumptionTests {
    private static let child = """
        @TLAModel struct Member {
            private(set) var on = false
            @Action mutating func flip() { on = !on }
            @Assumption var configured: Bool { false }
        }
        """

    fileprivate static func board() throws -> Model {
        let source = Self.child + """

            @TLAModel struct Board {
                @Owned private(set) var lamp = Member()
                @Action mutating func flip() { lamp.flip() }
                @Assumption var ready: Bool { true }
            }
            """
        let result = Gate.check(source: source, file: "Board.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        return try #require(result.models.first { $0.name.swift == "Board" })
    }

    @Test("A fixed member assumption is a named module-level ASSUME")
    func fixedBinding() throws {
        let board = try Self.board()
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
        let source = Self.child + """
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
        let source = Self.child + """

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

extension CheckedOutputTLCTests {
    @Test("TLC rejects the false assumption of the fixed child before computing initial states")
    func fixedMemberAssumptionPrecedesInit() throws {
        let board = try FixedMemberAssumptionTests.board()
        let lines = try board.exported().tla.components(separatedBy: "\n")
        let assumption = try #require(lines.firstIndex(of: "ASSUME lamp_configured"))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }

        let run = try runTLC(board, in: directory)
        #expect(run.status != 0, "\(run.stdout)")
        #expect(run.stdout.split(separator: "\n").contains {
            $0.contains("Assumption line \(assumption + 1),") && $0.contains("of module Board is false")
        }, "\(run.stdout)")
        #expect(!run.stdout.contains("Computing initial states"), "\(run.stdout)")
    }
}
