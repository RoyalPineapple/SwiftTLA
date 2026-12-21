import Foundation
import SwiftTLAExport
import SwiftTLAGateCore
import Testing

struct ValidationMetadataTests {
    @Test func comparisonHelpersStayOutsideTheModel() throws {
        let directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Sources/UpstreamParity/ValidationModels")
        let sources = try ["CheckSelectionModels.swift", "LabelledPropertyClaims.swift"].map { file in
            (file, try String(contentsOf: directory.appendingPathComponent(file), encoding: .utf8))
        }
        let result = Gate.check(sources: sources)
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        #expect(result.models.count == 3)
        for model in result.models {
            #expect(!model.helpers.contains { $0.name.swift == "scenarios" })
            let module = try model.exported()
            #expect(!module.tla.contains("CheckRequest"))
        }
        let labelled = try #require(result.models.first { $0.name.swift == "LabelledPropertyClaims" })
        let names = labelled.claims.map(\.name) + labelled.temporals.map(\.name)
        #expect(Set(names.map(\.swift)) == ["safe", "reachable", "always", "eventually", "recurring", "stable", "response"])
        #expect(names.allSatisfy { $0.displayLabel == "Safety / progress" && $0.tla == nil })
        #expect(try !labelled.exported().tla.contains("Safety / progress"))
    }

    @Test func anInlineFunctionIsCheckedRegardlessOfItsName() {
        let result = Gate.check(source: """
            @TLAModel struct Counter {
                private(set) var count = 0
                @Action mutating func add() { count += 1 }
                static func scenarios() -> [CheckRequest<Machine>] { [] }
            }
            """, file: "Counter.swift")
        #expect(result.models.isEmpty)
        #expect(result.diagnostics.contains { $0.message.contains("CheckRequest") })
    }

    @Test func aFormalNameAndADisplayLabelCanAppearInEitherOrder() throws {
        let result = Gate.check(source: """
            @TLAModel struct Counter {
                @TLAName(label: "Count now") @TLAName("total") private(set) var count = 0
                @Action mutating func add() { count += 1 }
                @TLAName("Valid") @TLAName(label: "Current count") @Invariant var valid: Bool { count >= 0 }
            }
            """, file: "Counter.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let model = try #require(result.models.first)
        #expect(model.fields.first?.name.displayLabel == "Count now")
        #expect(model.claims.first?.name.displayLabel == "Current count")
        #expect(try model.exported().tla.contains("Valid == total >= 0"))
    }

    @Test(arguments: [
        #"@TLAName(label: "")"#,
        #"@TLAName(label: "Count \(count)")"#,
        #"@TLAName(label: "A") @TLAName(label: "B")"#,
        #"@TLAName("A") @TLAName("B")"#
    ])
    func invalidNamesAreRefused(_ marks: String) {
        let result = Gate.check(source: """
            @TLAModel struct Counter {
                private(set) var count = 0
                @Action mutating func add() { count += 1 }
                \(marks) @Invariant var valid: Bool { count >= 0 }
            }
            """, file: "Counter.swift")
        #expect(result.models.isEmpty)
        #expect(result.diagnostics.count == 1)
    }
}
