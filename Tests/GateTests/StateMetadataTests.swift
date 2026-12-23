import SwiftTLAExport
import SwiftTLAGateCore
import Testing

struct StateMetadataTests {
    @Test func aPreferredStartAndViewDoNotRestrictTheDefaultSearch() throws {
        let model = try GateTests.model("""
            @TLAModel struct Levels {
                private(set) var level: Int = #anyOf(0...2)
                private(set) var enabled = false
                static var initial: State { .init(level: 1) }
                @TLAName("Projected") @StateView var view: Int { level }
                @Action mutating func reset() { level = 0 }
            }
            """)
        #expect(model.fields.allSatisfy { $0.preferred != nil })
        let exported = try model.exported()
        #expect(exported.tla.contains("level \\in 0..2"))
        #expect(exported.tla.contains("Projected == level"))
        #expect(!exported.configuration.contains("VIEW "))
        let view = try #require(exported.checks.views.first)
        #expect(try exported.checks.selecting([], checkDeadlock: false, view: view).contains("VIEW Projected"))
        #expect(throws: ExportedConfiguration.SelectionError.self) {
            _ = try exported.checks.selecting([], checkDeadlock: false, view: exported.checks.next)
        }
    }

    @Test(arguments: [".init()", ".init(level: true)", ".init(other: 2)", ".init(level: 0, level: 1)", ".init(level: level)"])
    func aPreferredStartNeedsOneClosedValueForEachChoice(_ expression: String) {
        let result = Gate.check(source: """
            @TLAModel struct M {
                private(set) var level: Int = #anyOf(0...2)
                static var initial: State { \(expression) }
            }
            """, file: "Levels.swift")
        #expect(!result.diagnostics.isEmpty)
        #expect(result.models.isEmpty)
    }

    @Test func anExplicitFiniteListWorksWithoutCaseIterable() throws {
        let model = try GateTests.model("""
            @TLAModel struct M {
                enum Node: String, FiniteTLAValueDomain {
                    case left, right
                    static var defaultValue: Self { .left }
                    static let finiteValues: [Node] = [.left, .right]
                }
                private(set) var node: Node = .left
                @Action mutating func move() { node = .right }
            }
            """)
        #expect(try model.exported().tla.contains("node' = \"right\""))
    }

    @Test func aGuardAfterAnOutputChecksTheOtherMemberBeforeWriting() throws {
        let result = Gate.check(source: #"""
            @TLAModel struct Sender {
                @Outputs enum Output { case log, flush }
                private(set) var sent = false
                @Action mutating func send() { sent = true; outputs.log(); outputs.flush() }
            }
            @TLAModel struct Receiver {
                private(set) var count = 0
                @Action mutating func flush() throws { try #when(count == 0); count += 1 }
            }
            @TLAModel struct Link {
                @Outputs enum Output { case log, flush }
                @Owned private(set) var sender = Sender()
                @Owned private(set) var receiver = Receiver()
                @Action mutating func start() throws { try sender.send() }
                @Outputs(of: \Self.sender)
                private mutating func handle(_ event: Sender.Output) throws {
                    switch event {
                    case .log: outputs.log()
                    case .flush: try receiver.flush()
                    }
                }
            }
            """#, file: "Link.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let link = try #require(result.models.first { $0.name.swift == "Link" })
        guard case .when = link.actions.first?.body.first else { Issue.record("Missing receiver check"); return }
        #expect(try link.exported().tla.contains("receiver.count = 0"))
    }
}
