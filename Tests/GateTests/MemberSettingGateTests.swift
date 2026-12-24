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
}
