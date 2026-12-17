import SwiftParser
import SwiftSyntax
import Testing

/// Source text of a pair: an asker and a helper nested in the declaration that wires them.
enum PairedModelSourceFixture {
    static let asker = """
        @TLAModel(effects: AskerEffects.self)
        struct Asker {
            var pending: Int = 0
            var answers: Int = 0

            @Action("ask") mutating func ask() throws {
                try require(pending == 0)
                pending = 1
                effects.request()
                effects.log()
            }

            @Action("answered") mutating func answered() throws {
                try require(pending == 1)
                pending = 0
                answers += 1
            }
        }
        """

    static let helper = """
        @TLAModel(effects: HelperEffects.self)
        struct Helper {
            var served: Int = 0

            @Action("serve") mutating func serve() throws {
                try require(served < 2)
                served += 1
                effects.reply()
            }
        }
        """

    /// The same pair with a phase in each model. Both enums are named `Phase` and have different cases.
    static let phasedAsker = """
        @TLAModel(effects: AskerEffects.self)
        struct Asker {
            enum Phase: String, CaseIterable, FiniteTLAValueDomain {
                case idle, waiting
                static var defaultValue: Self { .idle }
                static let finiteValues = allCases
            }

            var phase: Phase = .idle

            @Action("ask") mutating func ask() throws {
                try require(phase == .idle)
                phase = .waiting
                effects.request()
            }

            @Action("answered") mutating func answered() throws {
                try require(phase == .waiting)
                phase = .idle
            }
        }
        """

    static let phasedHelper = """
        @TLAModel(effects: HelperEffects.self)
        struct Helper {
            enum Phase: String, CaseIterable, FiniteTLAValueDomain {
                case free, busy
                static var defaultValue: Self { .free }
                static let finiteValues = allCases
            }

            var phase: Phase = .free

            @Action("serve") mutating func serve() throws {
                try require(phase == .free)
                phase = .busy
            }

            @Action("finish") mutating func finish() throws {
                try require(phase == .busy)
                phase = .free
                effects.reply()
            }
        }
        """

    /// A sender whose effect carries an integer. It takes the asker's place in a pair.
    static let counter = """
        @TLAModel(effects: AskerEffects.self)
        struct Asker {
            var sent: Int = 0

            @Action("send") mutating func send() throws {
                try require(sent < 2)
                sent += 1
                effects.note(count: sent)
            }
        }
        """

    static let wires = """
        Deliver(asker.effects.request, to: helper, as: .serve)
        Deliver(helper.effects.reply, to: asker, as: .answered, unaccepted: .discard)
        """

    static let pairParameters = "asker: MachineInPair<Asker>, helper: MachineInPair<Helper>, link: PairLink"

    /// A pair declaration with the given nested models and method body.
    static func pairSource(members: [String] = [asker, helper], capacity: String? = nil,
                           parameters: String = pairParameters, body: String = wires) -> String {
        let size = capacity.map { "static let queueCapacity = \($0)" } ?? ""
        return """
            @TLAModel
            struct AskAndServe {
            \(members.joined(separator: "\n"))
                \(size)
                @PairBuilder
                static func pair(\(parameters)) -> [any PairComponent] {
            \(body)
                }
            }
            """
    }

    static func pair(members: [String] = [asker, helper], capacity: String? = nil,
                     parameters: String = pairParameters, body: String = wires) throws -> StructDeclSyntax {
        let file = Parser.parse(source: pairSource(members: members, capacity: capacity, parameters: parameters, body: body))
        try #require(!file.hasError)
        return try #require(file.statements.first?.item.as(StructDeclSyntax.self))
    }
}
