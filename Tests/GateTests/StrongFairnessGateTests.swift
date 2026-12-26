import Foundation
import SwiftTLACheckedModel
import SwiftTLAGateCore
import Testing

/// Each linked model runs on its own actor. A step that waits for room in another model's mailbox can lose that room
/// to another sender each time it frees, so the runtime keeps only weak fairness for it. The gate refuses
/// `@Fair(.strong)` wherever it reaches such a step, so the check never promises what the app does not keep.
struct StrongFairnessGateTests {
    static let chime = """
        @TLAModel
        struct Chime {
            @Outputs
            enum Output: Hashable, Sendable {
                case chimed
            }

            private(set) var heard = false

            \(Self.mark) @Action mutating func hear() throws {
                heard = true
                outputs.chimed()
            }
        }

        """
    static let mark = "MARK"

    /// A door with a linked chime, its own marks and members given.
    static func door(modelMark: String = "", hear: String = "", members: String) -> String {
        chime.replacingOccurrences(of: mark, with: hear) + """
            \(modelMark)
            @TLAModel
            struct Door {
                @Linked var chime = Chime()
                private(set) var presses = 0
                private(set) var answers = 0
            \(members)
                @Outputs(of: \\Self.$chime)
                private mutating func chimeSaid(_ output: Chime.Output) {
                    switch output {
                    case .chimed: answers += 1
                    }
                }
            }
            """
    }

    static let ring = """
            @Action mutating func ring() throws {
                try #when(presses < 1)
                presses += 1
                try $chime.send(.hear)
            }
        """

    static func text(of diagnostic: Diagnostic, in source: String) -> String {
        String(decoding: Array(source.utf8)[diagnostic.span.utf8], as: UTF8.self)
    }

    static func refusal(_ source: String, model: String) throws -> (Diagnostic, String) {
        let result = Gate.check(source: source, file: "\(model).swift")
        #expect(!result.models.contains { $0.name.swift == model })
        let diagnostic = try #require(result.diagnostics.first { $0.message.contains("can't be kept") },
            "nothing was refused: \(result.diagnostics)")
        return (diagnostic, text(of: diagnostic, in: source))
    }

    static func accepted(_ source: String, model: String) throws {
        let result = Gate.check(source: source, file: "\(model).swift")
        #expect(result.diagnostics.isEmpty, "\(result.diagnostics)")
        #expect(result.models.contains { $0.name.swift == model })
    }

    // MARK: Refused

    /// On the action: the message is at the mark.
    @Test func aStrongActionThatSendsToAMemberIsRefusedAtTheMark() throws {
        let source = Self.door(members: "    @Fair(.strong) " + Self.ring.dropFirst(4))
        let (diagnostic, text) = try Self.refusal(source, model: "Door")
        #expect(diagnostic.message == "`@Fair(.strong)` can't be kept for `ring`: it waits for room in `$chime`'s mailbox, "
            + "which another sender can take each time it frees. Use `@Fair`.")
        #expect(text == "@Fair(.strong)")
    }

    /// A send to one copy waits for room in that copy's mailbox, as a send to one member does.
    @Test func aStrongActionThatSendsToACopyIsRefusedAtTheMark() throws {
        let source = """
            @TLAModel
            struct Light {
                private(set) var on = false
                @Action mutating func toggle() { on.toggle() }
            }

            @TLAModel
            struct Hub {
                @Linked var lights: [MemberID<Light>: Light] = [:]
                @Action mutating func add(_ id: MemberID<Light>) throws {
                    try #when($lights[id] == nil)
                    $lights.insert(Light(), forKey: id)
                }
                @Fair(.strong) @Action mutating func toggle(_ id: MemberID<Light>) throws {
                    try $lights[id]?.send(.toggle)
                }
            }
            """
        let (diagnostic, text) = try Self.refusal(source, model: "Hub")
        #expect(diagnostic.message == "`@Fair(.strong)` can't be kept for `toggle`: it waits for room in `$lights`'s mailbox, "
            + "which another sender can take each time it frees. Use `@Fair`.")
        #expect(text == "@Fair(.strong)")
    }

    @Test func aStrongEachActionIsToldToUseEach() throws {
        let source = Self.door(members: """
                @Fair(.strong, .each) @Action mutating func ring(@In(1...2) times: Int) throws {
                    presses += times
                    try $chime.send(.hear)
                }
            """)
        let (diagnostic, _) = try Self.refusal(source, model: "Door")
        #expect(diagnostic.message.hasSuffix("Use `@Fair(.each)`."))
    }

    /// From the process: the step inherits the mark, so the message is at the step.
    @Test func aStrongProcessWhoseStepSendsIsRefusedAtTheStep() throws {
        let source = Self.door(members: """
                @Fair(.strong) @Process private mutating func run() async throws {
                    try await ping()
                }

                @Step private mutating func ping() throws {
                    try $chime.send(.hear)
                }
            """)
        let (diagnostic, text) = try Self.refusal(source, model: "Door")
        #expect(diagnostic.message == "`@Fair(.strong)` can't be kept for `ping`: it waits for room in `$chime`'s mailbox, "
            + "which another sender can take each time it frees. Remove `@Fair(.strong)` from its process: a process is "
            + "weakly fair already.")
        #expect(!text.contains("@Fair"))
        #expect(text.contains("ping"))
    }

    /// From the model: every step is under the mark, and the one that sends is named, at the step.
    @Test func aStrongModelWithAStepThatSendsIsRefusedAtTheStep() throws {
        let source = Self.door(modelMark: "@Fair(.strong)", members: Self.ring)
        let (diagnostic, text) = try Self.refusal(source, model: "Door")
        #expect(diagnostic.message.hasPrefix("`@Fair(.strong)` can't be kept for `ring`: it waits for room in `$chime`'s"))
        #expect(diagnostic.message.hasSuffix("Use `@Fair` on the model."))
        #expect(text.contains("func ring()"))
    }

    /// A `.strong` rule that names a step that sends.
    @Test func aStrongRuleOverAStepThatSendsIsRefused() throws {
        let source = Self.door(members: Self.ring + """

                @Action mutating func rest() { presses = 0 }
                @Fairness var progress: FairnessRule<Action> { .strong(anyOf: [.rest, .ring]) }
            """)
        let (diagnostic, text) = try Self.refusal(source, model: "Door")
        #expect(diagnostic.message == "`.strong` can't be kept for `ring`: it waits for room in `$chime`'s mailbox, "
            + "which another sender can take each time it frees. Use `.weak`.")
        #expect(text.contains(".strong(anyOf:"))
    }

    /// A send on a required link: its owner binds it to a mailbox other senders share.
    @Test func aStrongActionThatSendsOnARequiredLinkIsRefused() throws {
        let source = """
            @TLAModel struct NumberService {
                private(set) var stored = 0
                @Action mutating func submit(@In(1...3) value: Int) { stored = value }
            }
            @TLAModel struct NumberClient {
                @Linked var endpoint: NumberService
                @Fair(.strong) @Action mutating func request() throws {
                    try $endpoint.send(.submit(value: 1))
                }
            }
            """
        let (diagnostic, text) = try Self.refusal(source, model: "NumberClient")
        #expect(diagnostic.message.hasPrefix("`@Fair(.strong)` can't be kept for `request`: it waits for room in `$endpoint`'s"))
        #expect(text == "@Fair(.strong)")
    }

    /// An awaited call's request goes to the service's mailbox.
    @Test func aStrongProcessThatAwaitsALinkedCallIsRefused() throws {
        let source = """
            @TLAModel struct TicketService {
                private(set) var supplied = false
                @Action mutating func reserve() -> Bool {
                    let accepted = !supplied
                    supplied = true
                    return accepted
                }
            }
            @TLAModel struct TicketClient {
                @Linked var service: TicketService
                private(set) var accepted = false
                @Fair(.strong) @Process private mutating func request() async throws {
                    accepted = try await service.reserve()
                }
            }
            """
        let (diagnostic, _) = try Self.refusal(source, model: "TicketClient")
        #expect(diagnostic.message.contains("it waits for room in `$service`'s mailbox"))
    }

    // MARK: Accepted

    /// A member's own outputs go to its holder's mailbox for it, which only it fills: strong fairness holds.
    @Test func aStrongActionThatOnlySaysItsOutputsIsAccepted() throws {
        try Self.accepted(Self.door(hear: "@Fair(.strong)", members: Self.ring), model: "Door")
    }

    /// A strong step that sends nothing beside one that sends.
    @Test func aStrongActionThatSendsNothingIsAccepted() throws {
        try Self.accepted(Self.door(members: Self.ring + """

                @Fair(.strong) @Action mutating func rest() throws {
                    try #when(presses > 0)
                    presses = 0
                }
            """), model: "Door")
    }

    /// A strong process whose steps send nothing, in a model with a link.
    @Test func aStrongProcessThatSendsNothingIsAccepted() throws {
        try Self.accepted(Self.door(members: Self.ring + """

                @Fair(.strong) @Process private mutating func run() async throws {
                    try await count()
                }

                @Step private mutating func count() { presses += 1 }
            """), model: "Door")
    }
}
