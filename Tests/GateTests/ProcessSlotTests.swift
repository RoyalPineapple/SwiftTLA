import Foundation
import SwiftTLACheckedModel
import SwiftTLAExport
import SwiftTLAGateCore
import Testing

@Suite struct ProcessSlotTests {
    @Test func aProgressAliasSuppliesOnlyControl() throws {
        func checked(_ field: String) -> Gate.Result {
            Gate.check(source: """
                @TLAModel struct RetryStep {
                    typealias Retry = SwiftTLA.Progress<Void>
                    private(set) var waiting = true
                    \(field)
                    @Process private static func run() async throws { try await poll() }
                    @Step private mutating func poll() -> Retry {
                        if waiting {
                            waiting = false
                            return .pending
                        } else {
                            return .completed()
                        }
                    }
                }
                """, file: "RetryStep.swift")
        }
        let accepted = checked("")
        try #require(accepted.diagnostics.isEmpty, "\(accepted.diagnostics)")
        let model = try #require(accepted.models.first)
        #expect(model.processes.count == 1)
        _ = try model.exported()

        let stored = checked("private(set) var value: Retry = .pending")
        #expect(stored.models.isEmpty)
        #expect(stored.diagnostics.contains { $0.message.contains("`Retry` is not in the subset") }, "\(stored.diagnostics)")
    }

    @Test(arguments: ["Bakery", "Boulanger"])
    func keepsTheOriginalPerMemberFields(_ example: String) throws {
        let directory = ProcessGateTests.folder.deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Examples/Sources/UpstreamPorts/Bakery")
        let url = directory.appendingPathComponent(example + ".swift")
        let result = Gate.check(source: try String(contentsOf: url, encoding: .utf8), file: url.path)
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let model = try #require(result.models.first)
        let plan = try #require(model.processes.first?.plan)
        #expect(plan.locals.isEmpty)
        #expect(!plan.storesFrames)
        let fields = ["numbers", "choosing", "unchecked", "maxima", "nextMembers"]
        let locals = example == "Bakery" ? [] : ["previous"]
        #expect(model.fields.map(\.name.swift) == fields + locals + ["position"])
        let forwarded: Set<String> = example == "Bakery" ? ["nextMembers"] : []
        #expect(Set(plan.forwarded.values) == forwarded)
        _ = try model.exported()
    }

    private func checked(
        writer: String = "values[id] = 3", between: String = "", consumer: String = "", extra: String = "", dictionary: Bool = false
    ) throws -> Model {
        let initial = dictionary ? "[0: 0, 1: 0]" : "TotalMap(keys: 0...1, repeating: 0)"
        let lookup = dictionary ? "values[id]!" : "values[id]"
        let source = """
        @TLAModel struct Transfer {
            static let people: Set<Int> = Set(0...1)
            private(set) var values = \(initial)
            private(set) var seen = 0
            @Process private static func run(@In(people) id: Int) async throws {
                try await start(id)
                let value = try await produce(id)
                \(between)
                try await consume(id, value)
            }
            @Step private mutating func start(_ id: Int) { \(writer) }
            @Step private func produce(_ id: Int) -> Int { \(lookup) }
            @Step private mutating func consume(_ id: Int, _ value: Int) -> Progress<Void> {
                \(consumer)
                seen = value
                return .completed()
            }
            \(extra)
        }
        """
        let result = Gate.check(source: source, file: "Transfer.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        return try #require(result.models.first)
    }

    @Test func onlyAStableEntryCanStandInForTheReturnedValue() throws {
        let stable = try checked()
        #expect(stable.fields.map(\.name.swift) == ["values", "seen", "position"])
        let output = try stable.exported().tla
        let definition = try #require(output.split(separator: "\n").first { $0.hasPrefix("produce_defined ==") })
        #expect(definition.contains("DOMAIN values"))
        let dictionary = try checked(dictionary: true)
        #expect(dictionary.fields.map(\.name.swift) == stable.fields.map(\.name.swift))
        let models = try [
            checked(writer: "values[1] = nil", dictionary: true),
            checked(writer: "values[1] = 3"),
            checked(writer: "values = TotalMap(keys: 0...1, repeating: 3)"),
            checked(consumer: "if values[id] == 3 { values[id] = 4; return .pending }"),
            checked(between: "try await change(id)", extra: "@Step private mutating func change(_ id: Int) { values[id] = 4 }"),
            checked(extra: "@Action mutating func interfere() { values[1] = 4 }")
        ]
        for model in models {
            #expect(model.fields.last?.name.swift == "process.value")
            #expect(model.processes.first?.plan?.forwarded.isEmpty == true)
        }
    }
}
