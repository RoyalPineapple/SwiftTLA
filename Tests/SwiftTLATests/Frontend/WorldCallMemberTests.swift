import SwiftParser
import SwiftSyntax
import SwiftSyntaxMacroExpansion
import Testing
@testable import SwiftTLAModelExpansion

/// A model that makes world calls can't be a member until a holder's gateway is built. Swift refuses it at the
/// holder: the model's `_SwiftTLAHoldable` is unavailable, and the holder names it for each member's model.
@Suite("A model that makes world calls can't be held as a member yet")
struct WorldCallMemberTests {
    private static func expand(_ source: String) throws -> String {
        let context = BasicMacroExpansionContext()
        let expanded = try MacroExpansionHost.expandEngineSource(Parser.parse(source: source), in: context)
        try #require(context.diagnostics.isEmpty, "\(context.diagnostics.map(\.message))")
        return expanded.filter { !$0.isWhitespace }
    }

    @Test("a model with a world property can't be held, with a message that says why")
    func worldModelIsNotHoldable() throws {
        let expanded = try Self.expand("""
            @TLAModel
            struct Lock {
                protocol Timer: Sendable { func wait(seconds: Int) async }
                @World var timer: any Timer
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
            @available(*,unavailable,message:"Lockmakesworldcalls,soitcan'tbeamemberyet.Runitonitsownactor,startedwith`world:`.")\
            typealias_SwiftTLAHoldable=Void
            """), "\(expanded)")
    }

    @Test("a holder names each member's model, so Swift refuses a member that makes world calls")
    func holderNamesItsMembers() throws {
        let expanded = try Self.expand("""
            @TLAModel
            struct Light {
                private(set) var on = false
                @Action mutating func flip() throws { on.toggle() }
            }

            @TLAModel
            struct Room {
                @Owned private var light = Light()
                @Action mutating func flip() throws { try light.flip() }
            }
            """)
        #expect(expanded.contains("_=Light._SwiftTLAHoldable.self"), "\(expanded)")
        #expect(!expanded.contains("typealias_SwiftTLAHoldable"), "\(expanded)")
    }
}
