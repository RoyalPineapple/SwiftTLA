import Foundation
import SwiftTLACheckedModel
import SwiftTLAExport
import SwiftTLAGateCore
import Testing

/// A holder reads a held member's setting as the fixed value its constructor gave, and the member type's own
/// `static let`. TLC's verdicts on the same
/// source are in `CheckedOutputTLCTests.aHolderReadsItsMembersSettings`.
struct MemberSettingGateTests {
    static func source(
        claim: String = "meter.limit == limit && self.meter.limit == limit && meter.count <= meter.limit && meter.count <= SettingMeter.cap"
    )
        -> String {
        """
        @TLAModel struct SettingMeter {
            static let cap = 3
            let limit: Int
            private(set) var count = 0
            init(limit: Int) { self.limit = limit }
            @Action mutating func tick() throws {
                try #when(count < limit)
                count += 1
            }
        }

        @TLAModel struct SettingPanel {
            let limit: Int
            @Owned private(set) var meter: SettingMeter
            init(limit: Int) {
                self.limit = limit
                meter = SettingMeter(limit: limit)
            }
            @Action mutating func push() throws {
                try #when(meter.limit > meter.count)
                try meter.tick()
            }
            @Invariant var withinLimit: Bool { \(claim) }
        }
        """
    }

    static func panel(_ source: String = source()) throws -> Model {
        let result = Gate.check(source: source, file: "SettingPanel.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        return try #require(result.models.first { $0.name.swift == "SettingPanel" })
    }

    @Test("A claim and a condition read a member's setting and its type's constant")
    func readsTheConstructedSetting() throws {
        let tla = try Self.panel().exported().tla
        #expect(tla.contains("meter_limit == limit"))
        let claim = "withinLimit == meter_limit = limit /\\ meter_limit = limit /\\ meter.count <= meter_limit"
        #expect(tla.contains(claim + " /\\ meter.count <= SettingMeter_cap"), "\(tla)")
        #expect(tla.contains("SettingMeter_cap == 3"))
    }

    @Test func onlyOwnedPublicGettersAreVisible() throws {
        func read(_ role: String, _ visibility: String, _ expression: String) -> Gate.Result {
            Gate.check(source: """
                @TLAModel struct Meter {
                    private(set) var count = 0
                    \(visibility) var empty: Bool { count == 0 }
                    @Action mutating func tick() { count += 1 }
                }
                @TLAModel struct Panel {
                    @\(role) private(set) var meter = Meter()
                    private(set) var ready = false
                    @Action mutating func start() { ready = true }
                    @Invariant var observesMeter: Bool { \(expression) }
                }
                """, file: "Panel.swift")
        }
        for source in ["meter.empty", "self.meter.empty"] {
            let result = read("Owned", "public", source)
            try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
            let panel = try #require(result.models.first { $0.name.swift == "Panel" })
            let claim = try #require(panel.claims.first { $0.name.swift == "observesMeter" })
            guard case .call(let id, let arguments) = claim.condition.kind else {
                Issue.record("The observation lost its checked getter.")
                continue
            }
            #expect(arguments.isEmpty)
            #expect(panel.helpers[id.index].name.swift == "meter.empty")
        }
        for (result, reason) in [
            (read("Owned", "private", "meter.empty"), "`Meter` has no stored property `empty`."),
            (read("Owned", "public", "let meter = 0; return meter.empty"), "`.empty` on int is not in the subset.")
        ] {
            #expect(result.diagnostics.contains { $0.message == reason }, "\(result.diagnostics)")
            #expect(!result.models.contains { $0.name.swift == "Panel" })
        }
        // A linked member runs on its own, so even its public getter is out of reach, and the refusal says so.
        let linked = read("Linked", "public", "meter.empty")
        #expect(linked.diagnostics.map(\.rule) == [.linkedRead], "\(linked.diagnostics)")
        #expect(linked.diagnostics.map(\.line) == [10])
        #expect(!linked.models.contains { $0.name.swift == "Panel" })
    }
}
