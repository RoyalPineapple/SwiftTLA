import Foundation
import SwiftTLACheckedModel
import SwiftTLAExport
import SwiftTLAGateCore
import Testing

struct OwnedEnabledSiteTests {
    private static let leaf = """
        @TLAModel struct Receiver {
            private(set) var finished = false
            @Action mutating func clear() { finished = false }
            @Process private static func run() async throws { try await deliver() }
            @Step private mutating func deliver() { finished = true }
        }
        @TLAModel struct ForwardingBox {
            @Owned private(set) var room = Receiver()
        }
        """

    private func probe(_ holders: String, local: String = "") -> Gate.Result {
        let candidate = Self.leaf + """

            @TLAModel struct Control {
                \(holders)
                private(set) var value = false
                @Action mutating func observe() throws {
                    try #when(isEnabled(.action(.deliver)))
                    value = true
                }
                \(local)
                @Invariant var admissible: Bool { isEnabled(.action(.deliver)) || !value }
            }
            """
        return Gate.check(source: candidate, file: "Control.swift")
    }

    private func assertTarget(_ result: Gate.Result, role: [String]) throws {
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let model = try #require(result.models.first { $0.name.swift == "Control" })
        let observer = try #require(model.actions.first { $0.name.unescapedSwift == "observe" })
        let query = try #require(model.claims.first { $0.name.unescapedSwift == "admissible" })
        let target = try #require(query.condition.queriedActions.first)
        #expect(observer.queriedActions == [target])
        #expect(query.condition.queriedActions == [target])
        let process = try #require(model.processes.first { $0.steps.contains(target) })
        #expect(!process.linked && process.path.count == role.count)
        let targetName = model.actions[target].name
        #expect(targetName.unescapedSwift == (role + ["deliver"]).joined(separator: "."))
        let exported = try model.exported()
        let formal = targetName.tla ?? targetName.unescapedSwift
        #expect(exported.tla.contains("ENABLED " + formal))
    }

    @Test(arguments: ["room", "depot"])
    func roleProjectionFollowsTheCheckedSlot(_ role: String) throws {
        try assertTarget(probe("@Owned private(set) var \(role) = Receiver()"), role: [role])
    }

    @Test func wrappingCarriesTheLeafAndItsControlPoint() throws {
        try assertTarget(probe("@Owned private(set) var depot = ForwardingBox()"), role: ["depot", "room"])
    }

    @Test func aLocalTurnShadowsBothChildren() throws {
        let selected = probe("@Owned private(set) var left = Receiver()\n@Owned private(set) var right = Receiver()", local: """
            @Process private static func own() async throws { try await deliver() }
            @Step private mutating func deliver() { value = false }
            """)
        try assertTarget(selected, role: [])
        #expect(selected.enabledDeclarations(module: "Test").isEmpty)
    }

    @Test func unguardedInputDoesNotQuerySiblingProcesses() throws {
        let source = Self.leaf + """

            @TLAModel struct Pair {
                @Owned private(set) var left = Receiver()
                @Owned private(set) var right = Receiver()
                private(set) var value = false
                @Action mutating func enter() { value = true }
            }
            """
        let result = Gate.check(source: source, file: "Pair.swift")
        #expect(result.diagnostics.isEmpty)
        let pair = try #require(result.models.first { $0.name.swift == "Pair" })
        let enter = try #require(pair.actions.first { $0.name.unescapedSwift == "enter" })
        #expect(enter.queriedActions.isEmpty)
        #expect(result.enabledDeclarations(module: "Test").isEmpty)
    }

    @Test(arguments: [false, true])
    func duplicateRolesAreAmbiguousInEitherOrder(_ reverse: Bool) {
        let fields = ["@Owned private(set) var room = Receiver()", "@Owned private(set) var depot = Receiver()"]
        let result = probe((reverse ? Array(fields.reversed()) : fields).joined(separator: "\n"))
        #expect(!result.models.contains { $0.name.swift == "Control" })
        #expect(result.diagnostics.contains { $0.message.contains("depot.deliver, room.deliver") })
    }

    @Test func aLinkedSiblingCannotStealTheVisibleSite() throws {
        try assertTarget(probe("@Linked(capacity: 1) var remote = Receiver()\n@Owned private(set) var room = Receiver()"), role: ["room"])
    }

    @Test func deliveryCannotSelectAcrossALink() {
        let result = probe("@Linked(capacity: 1) var sender = Receiver()")
        #expect(!result.models.contains { $0.name.swift == "Control" })
        #expect(result.diagnostics.contains { $0.message == "Select a generated Action case of this model." })
    }

    @Test func aMemberQueryMustPrecedeTheWriteThatEnablesIt() throws {
        func check(_ body: String) -> Gate.Result {
            Gate.check(source: """
                @TLAModel struct Switch {
                    private(set) var armed = false
                    @Action mutating func arm() { armed = true }
                    @Action mutating func fire() throws { try #when(armed); armed = false }
                    public var canFire: Bool { isEnabled(.action(.fire)) }
                }
                @TLAModel struct Panel {
                    @Owned private(set) var child = Switch()
                    private(set) var seen = false
                    var available: Bool { child.canFire }
                    @Action mutating func move() { \(body) }
                }
                """, file: "Panel.swift")
        }
        let early = check("let ready = available; child.arm(); seen = ready")
        try #require(early.diagnostics.isEmpty, "\(early.diagnostics)")
        let panel = try #require(early.models.first { $0.name.swift == "Panel" })
        #expect(panel.memberOffers.map(\.name.swift) == ["fire"])
        #expect(panel.actions.map(\.name.swift) == ["move"])

        for read in ["child.canFire", "available"] {
            let late = check("child.arm(); seen = \(read)")
            #expect(!late.models.contains { $0.name.swift == "Panel" })
            #expect(late.diagnostics.contains { $0.severity == .error && $0.message.contains("half-made state") })
        }
    }
}
