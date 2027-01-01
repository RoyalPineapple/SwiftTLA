import SwiftParser
import SwiftSyntax
import SwiftSyntaxMacroExpansion
import SwiftTLAGateCore
import Testing
@testable import SwiftTLAModelExpansion

/// A model with members keeps no outputs in its state, and a holder keeps none of its members' outputs, so a claim there
/// would read an empty `lastOutputs` in every state and report a false claim as held. The macro refuses what the gate
/// refuses, at the authored line. A model without members keeps `lastOutputs`.
@Suite("lastOutputs is refused where nothing keeps the outputs")
struct LastOutputsMemberTests {
    private static let lamp = """
        @TLAModel
        struct Lamp {
            @Outputs enum Output: Hashable, Sendable { case lit }
            private(set) var on = false
            @Action mutating func turnOn() throws { try #when(!on); on = true; outputs.lit() }
        }

        """

    private static func expand(_ source: String) throws -> (text: String, diagnostics: [String]) {
        let context = BasicMacroExpansionContext()
        let expanded = try MacroExpansionHost.expandEngineSource(Parser.parse(source: source), in: context)
        return (expanded.filter { !$0.isWhitespace }, context.diagnostics.map(\.message))
    }

    @Test("a model without members keeps lastOutputs; one whose claim reads it can't be held, with the reason")
    func plainModelKeepsItButIsNotHoldable() throws {
        let (expanded, diagnostics) = try Self.expand("""
            @TLAModel
            struct LampL {
                @Outputs enum Output: Hashable, Sendable { case lit }
                private(set) var on = false
                @Action mutating func turnOn() throws { try #when(!on); on = true; outputs.lit() }
                @Invariant var neverLit: Bool { lastOutputs != [.lit] }
            }
            """)
        #expect(diagnostics.isEmpty, "\(diagnostics)")
        #expect(expanded.contains("varlastOutputs:[Output]{guardlet_arriving"), "\(expanded)")
        #expect(expanded.contains("""
            @available(*,unavailable,message:"LampLreads`lastOutputs`inaclaim,soitcannotbeamemberyet:aholderdoesnotkeeptheoutputsofitsmembers.Checkitonitsown.")\
            typealias_SwiftTLAHoldable=Void
            """), "\(expanded)")
    }

    @Test("a public model's refusal is public, so a holder in another module finds it, not the library's default")
    func publicModelRefusalIsPublic() throws {
        let (expanded, diagnostics) = try Self.expand("""
            @TLAModel
            public struct LampL {
                @Outputs public enum Output: Hashable, Sendable { case lit }
                public private(set) var on = false
                @Action public mutating func turnOn() throws { try #when(!on); on = true; outputs.lit() }
                @Invariant var neverLit: Bool { lastOutputs != [.lit] }
            }
            """)
        #expect(diagnostics.isEmpty, "\(diagnostics)")
        #expect(expanded.contains("Checkitonitsown.\")publictypealias_SwiftTLAHoldable=Void"), "\(expanded)")
    }

    @Test("a model without a claim on lastOutputs stays holdable")
    func plainModelWithoutTheClaimIsHoldable() throws {
        let (expanded, diagnostics) = try Self.expand(Self.lamp)
        #expect(diagnostics.isEmpty, "\(diagnostics)")
        #expect(!expanded.contains("_SwiftTLAHoldable"), "\(expanded)")
    }

    @Test("a model with members has an unavailable lastOutputs and names each member's model")
    func holderHasNoLastOutputs() throws {
        let holder = Parser.parse(source: """
            @TLAModel
            struct HolderL {
                @Outputs enum Output: Hashable, Sendable { case heard }
                @Owned private(set) var lamp = Lamp()
                private(set) var heard = 0
                @Action mutating func press() throws {
                    try #when(heard == 0)
                    try lamp.turnOn()
                }
                @Outputs(of: \\Self.lamp)
                private mutating func lampSaid(_ output: Lamp.Output) {
                    heard += 1
                    outputs.heard()
                }
            }
            """)
        let checked = Gate.engineDeclarations(in: [("Lamp.swift", Parser.parse(source: Self.lamp)), ("HolderL.swift", holder)])
        try #require(checked.diagnostics.isEmpty, "\(checked.diagnostics)")
        let owner = try #require(checked.declarations["HolderL.swift"])
        let context = BasicMacroExpansionContext()
        let text = try MacroExpansionHost.expandEngineModel(holder, in: context, prepared: owner)
        let expanded = text.filter { !$0.isWhitespace }
        let diagnostics = context.diagnostics.map(\.message)
        #expect(diagnostics.isEmpty, "\(diagnostics)")
        #expect(expanded.contains("""
            @available(*,unavailable,message:"Amodelwithmemberskeepsnooutputsinitsstate,soaclaimcannotreadthem.")\
            varlastOutputs:[Output]{[]}
            """), "\(expanded)")
        #expect(expanded.contains("_=Lamp._SwiftTLAHoldable.self"), "\(expanded)")
    }

    /// A linked member can't be read from its holder at all, which already refuses the read.
    @Test("a claim of a model with members that reads a member's lastOutputs is refused at that line", arguments: [
        ("@Owned private(set) var lamp = Lamp()", "cannot read `lamp.lastOutputs`"),
        ("@Linked var lamp = Lamp()", "'lamp' is @Linked: the model does not own it"),
    ])
    func memberOutputReadIsRefused(member: String, reason: String) throws {
        let (_, diagnostics) = try Self.expand("""
            @TLAModel
            struct Room {
                \(member)
                private(set) var pressed = false
                @Action mutating func press() throws { try #when(!pressed); pressed = true }
                @Invariant var neverLit: Bool { lamp.lastOutputs != [.lit] }
            }
            """)
        #expect(diagnostics.contains { $0.contains(reason) }, "\(diagnostics)")
    }

    /// The review's three models, built by Swift: each false claim used to be reported as held. Now none compiles.
    @Test("Swift refuses the review's three models, each with the reason")
    func swiftRefusesTheReviewModels() throws {
        let client = try runExternalGeneratedConsumer("""
            import SwiftTLA
            import SwiftTLAMacros

            \(Self.lamp)
            @TLAModel
            struct LampL {
                @Outputs enum Output: Hashable, Sendable { case lit }
                private(set) var on = false
                @Action mutating func turnOn() throws { try #when(!on); on = true; outputs.lit() }
                @Invariant var neverLit: Bool { lastOutputs != [.lit] }
            }

            @TLAModel
            struct HolderL {
                @Outputs enum Output: Hashable, Sendable { case heard }
                @Owned private(set) var lamp = Lamp()
                private(set) var heard = 0
                @Action mutating func press() throws {
                    try #when(heard == 0)
                    try lamp.turnOn()
                }
                @Outputs(of: \\Self.lamp)
                private mutating func lampSaid(_ output: Lamp.Output) {
                    heard += 1
                    outputs.heard()
                }
                @Invariant var ownNeverHeard: Bool { lastOutputs != [.heard] }
            }

            @TLAModel
            struct HolderM {
                @Owned private(set) var lamp = LampL()
                private(set) var pressed = false
                @Action mutating func press() throws {
                    try #when(!pressed)
                    pressed = true
                    try lamp.turnOn()
                }
                @Outputs(of: \\Self.lamp)
                private mutating func lampSaid(_ output: LampL.Output) {}
            }

            @TLAModel
            struct DevL {
                @Outputs enum Output: Hashable, Sendable { case confirmed }
                private(set) var received = false
                @Action mutating func accept() { received = true; outputs.confirmed() }
                @Invariant var neverConfirmed: Bool { lastOutputs != [.confirmed] }
            }

            @TLAModel
            struct OwnerL {
                @Linked var device = DevL()
                private(set) var sent = false
                private(set) var confirmed = false
                @Action mutating func send() throws {
                    try #when(!sent)
                    sent = true
                    try $device.send(.accept)
                }
                @Outputs(of: \\Self.$device)
                private mutating func receive(_ output: DevL.Output) { confirmed = true }
            }

            @main struct Client { static func main() {} }
            """)
        #expect(client.status != 0, "\(client.output)")
        #expect(client.output.contains("A model with members keeps no outputs in its state, so a claim cannot read them."),
            "\(client.output)")
        // The gate refuses each holder at the member's claim that reads the outputs.
        #expect(client.output.contains("`neverLit` of `lamp` reads its outputs; that is not exported yet."), "\(client.output)")
        #expect(client.output.contains("`neverConfirmed` of `device` reads its outputs; that is not exported yet."),
            "\(client.output)")
    }
}
