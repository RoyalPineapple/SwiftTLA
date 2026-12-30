import Foundation
import SwiftTLACheckedModel
import SwiftTLAExport
import SwiftTLAGateCore
import Testing

/// A step that may send waits until each queue it sends to has room for the most it can add there (Alex, 23 Dec 2026).
/// The gate counts those messages in the body it reads, so a send it cannot count must not get through uncounted.
struct RoomFirstGateTests {
    static let chime = """
        @TLAModel
        struct Chime {
            @Outputs
            enum Output: Hashable, Sendable {
                case chimed
            }

            private(set) var heard = false

            @Action mutating func hear() throws {
                heard = true
                outputs.chimed()
            }
        }

        """

    /// A door whose press runs `press`, with a linked chime of room `capacity`.
    static func door(capacity: Int = 1, members: String = "", press: String) -> String {
        chime + """
            @TLAModel
            struct Door {
                @Linked(capacity: \(capacity)) var chime = Chime()
                private(set) var presses = 0
                private(set) var answers = 0
            \(members)
                @Action mutating func press() throws {
                    try #when(presses < 1)
                    presses += 1
            \(press)
                }

                @Outputs(of: \\Self.$chime)
                private mutating func chimeSaid(_ output: Chime.Output) {
                    switch output {
                    case .chimed: answers += 1
                    }
                }
            }
            """
    }

    static func line(of diagnostic: Diagnostic, in source: String) -> String {
        String(decoding: Array(source.utf8)[diagnostic.span.utf8], as: UTF8.self)
    }

    /// Two sends in a row: the press waits for room for two.
    @Test func twoSendsWaitForRoomForTwo() throws {
        let result = Gate.check(source: Self.door(capacity: 2, press: """
                    try $chime.send(.hear)
                    try $chime.send(.hear)
            """), file: "Door.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let model = try #require(result.models.first { $0.name.swift == "Door" })
        let tla = try model.exported().tla
        #expect(tla.contains("Len(chime_inbox) <= 0"), "\(tla)")
        #expect(result.warnings.isEmpty, "\(result.warnings)")
    }

    /// A helper's sends are the step's own: the helper is read into the body, and its two sends are counted.
    @Test func sendsInAHelperAreCounted() throws {
        let source = Self.door(capacity: 2, members: """
                private mutating func ringTwice() throws {
                    try $chime.send(.hear)
                    try $chime.send(.hear)
                }

            """, press: "        try ringTwice()")
        let result = Gate.check(source: source, file: "Door.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let model = try #require(result.models.first { $0.name.swift == "Door" })
        let tla = try model.exported().tla
        #expect(tla.contains("Len(chime_inbox) <= 0"), "\(tla)")
    }

    /// A loop in a step is outside the subset, with or without a send in it, so no send in a loop goes uncounted. A
    /// queue has no name an author can write, so a send is only ever a `send` statement the gate counts.
    @Test(arguments: [
        "        for _ in 0..<2 { try $chime.send(.hear) }",
        "        while answers < 2 { try $chime.send(.hear) }",
        "        try [1, 2].forEach { _ in try $chime.send(.hear) }"
    ])
    func aSendInALoopIsRefused(_ loop: String) throws {
        let source = Self.door(capacity: 2, press: loop)
        let result = Gate.check(source: source, file: "Door.swift")
        #expect(!result.models.contains { $0.name.swift == "Door" })
        let diagnostic = try #require(result.diagnostics.first, "nothing was refused")
        #expect(diagnostic.message == "This kind of statement is not in the subset.")
        #expect(loop.contains(Self.line(of: diagnostic, in: source)))
    }

    /// A process loop awaits a step in each iteration, so each iteration is a turn of its own: a send in it is counted
    /// in its turn, once.
    @Test func aSendInAProcessLoopIsOnePerTurn() throws {
        let source = Self.chime + """
            @TLAModel
            struct Ringer {
                @Linked var chime = Chime()
                private(set) var answers = 0

                @Process private mutating func run() async throws {
                    for i in 0..<2 {
                        try $chime.send(.hear)
                        try await rest()
                    }
                }

                @Step private mutating func rest() {}

                @Outputs(of: \\Self.$chime)
                private mutating func chimeSaid(_ output: Chime.Output) {
                    switch output {
                    case .chimed: answers += 1
                    }
                }
            }
            """
        let result = Gate.check(source: source, file: "Ringer.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let tla = try #require(result.models.first { $0.name.swift == "Ringer" }).exported().tla
        #expect(tla.contains("Len(chime_inbox) <= 0"), "\(tla)")
        #expect(!tla.contains("+ 2 <="), "\(tla)")
        #expect(result.warnings.isEmpty, "\(result.warnings)")
    }

    /// An impossible reservation is visible at its source, before running a check.
    @Test func moreSendsThanTheLinkHoldsIsAWarning() throws {
        let source = Self.door(capacity: 1, press: """
                    try $chime.send(.hear)
                    try $chime.send(.hear)
            """)
        let result = Gate.check(source: source, file: "Door.swift")
        #expect(result.diagnostics.isEmpty, "\(result.diagnostics)")
        #expect(result.models.contains { $0.name.swift == "Door" })
        let warning = try #require(result.warnings.first, "no warning")
        #expect(result.warnings.count == 1)
        #expect(warning.severity == .warning)
        #expect(warning.message == "`press` can add 2 messages to `$chime.inbox`, which holds 1: "
            + "the batch never fits, even when empty.")
        #expect(Self.line(of: warning, in: source).contains("func press()"))
        #expect(warning.description.contains(": warning: "))
    }

    @Test(arguments: [1, 2, 3])
    func impossibleDeliveriesNameOnlyTheBlockedInputs(_ room: Int) throws {
        let source = """
            @TLAModel
            struct Chime {
                @Outputs enum Output: Hashable, Sendable { case chimed }

                @Action mutating func twice() {
                    outputs.chimed()
                    outputs.chimed()
                }
                @Action mutating func once() { outputs.chimed() }
                @Action mutating func thrice() {
                    outputs.chimed()
                    outputs.chimed()
                    outputs.chimed()
                }
            }

            @TLAModel
            struct Door {
                @Linked(capacity: 3, outboxCapacity: \(room)) var chime = Chime()
                private(set) var answers = 0

                @Action mutating func press() throws {
                    try $chime.send(.once)
                    try $chime.send(.twice)
                    try $chime.send(.thrice)
                }

                @Outputs(of: \\Self.$chime)
                private mutating func chimeSaid(_ output: Chime.Output) {
                    switch output {
                    case .chimed: answers += 1
                    }
                }
            }
            """
        let result = Gate.check(source: source, file: "Door.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        try #require(result.models.contains { $0.name.swift == "Door" })
        let expected = [("twice", 2), ("thrice", 3)].filter { $0.1 > room }
        #expect(result.warnings.count == expected.count)
        for (input, count) in expected {
            let warning = try #require(result.warnings.first { $0.message.contains("`\(input)`") })
            #expect(warning.severity == .warning)
            #expect(warning.message.contains("`$chime.receive`"))
            #expect(warning.message.contains("\(count) messages to `$chime.outbox`, which holds \(room)"))
        }
    }
}
