import SwiftParser
import SwiftSyntax
import SwiftSyntaxMacroExpansion
import Testing
@testable import SwiftTLAModelExpansion
import SwiftTLACompiler
import SwiftTLAGateCore

/// A model that awaits a service's reply can't be a member yet; one whose requests are all answered in place can. Swift
/// refuses the first at the holder: the model's `_SwiftTLAHoldable` is unavailable, and the holder names it for each
/// member's model.
@Suite("A model that makes service calls can't be held as a member yet")
struct ServiceCallMemberTests {
    private static func expand(_ source: String) throws -> String {
        let context = BasicMacroExpansionContext()
        let expanded = try MacroExpansionHost.expandEngineSource(Parser.parse(source: source), in: context)
        try #require(context.diagnostics.isEmpty, "\(context.diagnostics.map(\.message))")
        return expanded.filter { !$0.isWhitespace }
    }

    @Test("a model that awaits a service's reply can't be held, with a message that says why")
    func serviceModelIsNotHoldable() throws {
        let expanded = try Self.expand("""
            @TLAModel
            struct Lock {
                protocol Timer: Sendable { func wait(seconds: Int) async }
                @Service var timer: any Timer
                private(set) var open = false
                @Action mutating func unlock() throws { try #when(!open); open = true }
                @Process private mutating func relock() async throws {
                    while true {
                        try await opened()
                        await timer.wait(seconds: 5)
                        try await close()
                    }
                }
                @Step private mutating func opened() throws { try #when(open) }
                @Step private mutating func close() { open = false }
            }
            """)
        #expect(expanded.contains("""
            @available(*,unavailable,message:"Lockawaitsthereplyofaservice,soitcannotbeamemberyet.Runitonitsownactor,startedwith`services:`.")\
            typealias_SwiftTLAHoldable=Void
            """), "\(expanded)")
    }

    @Test("a holder names each member's model, so Swift refuses a member that makes service calls")
    func holderNamesItsMembers() throws {
        // `Light` is declared in a sibling file, so the plugin writes the holder's machine from the whole target.
        let target = Gate.check(sources: [
            ("Room.swift", """
                @TLAModel
                struct Room {
                    @Owned private(set) var light = Light()
                    @Action mutating func flip() throws { try light.flip() }
                }
                """),
            ("Light.swift", """
                @TLAModel
                struct Light {
                    private(set) var on = false
                    @Action mutating func flip() { on = !on }
                }
                """),
        ], attachedImports: ModelSourceCompiler.standardImports)
        try #require(target.diagnostics.isEmpty, "\(target.diagnostics.map(\.message))")
        let room = try #require(target.importedModels.first { $0.record.name == "Room" })
        let file = try #require(room.declaration.root.as(SourceFileSyntax.self))
        let context = BasicMacroExpansionContext()
        let expanded = try MacroExpansionHost.expandEngineModel(file, in: context, prepared: room.owner)
            .filter { !$0.isWhitespace }
        try #require(context.diagnostics.isEmpty, "\(context.diagnostics.map(\.message))")
        #expect(expanded.contains("_=Light._SwiftTLAHoldable.self"), "\(expanded)")
    }
}
