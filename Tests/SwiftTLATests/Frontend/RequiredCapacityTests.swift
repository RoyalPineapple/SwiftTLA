import SwiftParser
import SwiftSyntax
import SwiftTLA
import SwiftTLACompiler
import SwiftTLAGateCore
import Testing

struct RequiredCapacityTests {
    @Test func aStandaloneReadKeepsTheCheckedCounts() throws {
        let file = Parser.parse(source: """
            @TLAModel struct Bell {
                @Outputs enum Output: Hashable, Sendable { case pulse }
                @Action mutating func ring() { outputs.pulse() }
                @Action mutating func mute() {}
            }
            """)
        let bell = try #require(file.statements.first?.item.as(StructDeclSyntax.self))
        let effects = try #require(Gate.check(declaration: bell).effects)
        let leaf = SwiftBackend.Capacity(effects: effects, receipt: nil, links: [], outputs: true, source: bell.name)
        #expect(try leaf.input("ring") == "SwiftTLA.LinkSlots([1])")
        #expect(try leaf.input("mute") == "SwiftTLA.LinkSlots([0])")
        #expect(throws: SourceParseDiagnostic.self) { try leaf.input("absent") }

        let wrongLink = SwiftBackend.Capacity(effects: effects, receipt: nil, links: ["sink"], outputs: true, source: bell.name)
        #expect(throws: SourceParseDiagnostic.self) { try wrongLink.input("ring") }
    }

    @Test func aRequiredCountNeedsEitherTheCheckedBodyOrItsGateRecord() throws {
        let name = TokenSyntax.identifier("Holder")
        let sender = SwiftBackend.Capacity(effects: nil, receipt: nil, links: ["sink"], outputs: false, source: name)
        #expect(throws: SourceParseDiagnostic.self) { try sender.input("send") }
        #expect(throws: SourceParseDiagnostic.self) { try sender.turn("_turn", owned: true) }

        let silent = SwiftBackend.Capacity(effects: nil, receipt: nil, links: [], outputs: false, source: name)
        #expect(try silent.input("quiet") == "SwiftTLA.LinkSlots.none")
        #expect(try silent.turn("_turn", owned: true) == "SwiftTLA.LinkSlots.none")
    }
}
