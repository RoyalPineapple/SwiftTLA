import Foundation
import SwiftTLAExport
import SwiftTLAGateCore
import Testing

struct LibraryAndTreeGateTests {
    private func source(_ model: String) throws -> String {
        let path = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Models/\(model).swift")
        return try String(contentsOf: path, encoding: .utf8)
    }

    @Test func aLibraryCanCallPrivateHelpersAndOtherLibrariesAcrossFiles() throws {
        let text = try source("SharedCounter")
        let start = try #require(text.range(of: "@TLAModel")).lowerBound
        let result = Gate.check(sources: [("Counter.swift", String(text[start...])), ("Counts.swift", String(text[..<start]))])
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let model = try #require(result.models.first)
        #expect(Set(model.helpers.map(\.name.swift)) == ["Counts.next", "Counts.plusOne", "Limits.canCount"])
        let tla = try model.exported().tla
        #expect(tla.contains("Counts_next(value) == Counts_plusOne(value)"))
        #expect(tla.contains("Limits_canCount(value, limit) == Counts_next(value) <= limit"))
    }

    @Test func aLibraryMustBeAnEnumWithoutCases() {
        for text in ["@TLALibrary enum Counts { case invalid }", "@TLALibrary struct Counts {}"] {
            let result = Gate.check(source: text, file: "Counts.swift")
            #expect(result.diagnostics.contains { $0.message.contains("@TLALibrary") })
        }
    }

    @Test func unmarkedEnumsCannotSupplyLibraryHelpers() throws {
        let text = try source("SharedCounter").replacingOccurrences(of: "@TLALibrary enum Counts", with: "enum Counts")
        let result = Gate.check(source: text, file: "SharedCounter.swift")
        #expect(result.models.isEmpty)
        #expect(!result.diagnostics.isEmpty)
    }

    @Test func anIndirectEnumChecksEachChildAndCallsItsHelperOnChildren() throws {
        let result = Gate.check(source: try source("KeyTree"), file: "KeyTree.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let model = try #require(result.models.first)
        let tla = try model.exported().tla
        #expect(tla.contains("RECURSIVE placing(_, _)"))
        #expect(tla.contains("RECURSIVE size(_)"))
        #expect(tla.contains("RECURSIVE IsRecursiveValue"))
        #expect(tla.contains(".values[1]"))
        #expect(tla.contains(".values[3]"))
    }

    @Test func aRecursiveCallMustUseASmallerTree() throws {
        let text = try source("KeyTree").replacingOccurrences(of: "size(left)", with: "size(branch)")
        let result = Gate.check(source: text, file: "KeyTree.swift")
        #expect(result.models.isEmpty)
        #expect(result.diagnostics.contains { $0.message.contains("`size` calls itself") })
    }
}

extension LibraryAndTreeGateTests {
    @Test func aNamedTagSharesItsRecordWithThePayload() throws {
        let source = """
            @TLAModel struct History {
                @TLATag("id") enum Event: Hashable {
                    @TLAName("top") case idle
                    @TLAName("l1") case acquire(owner: Int, left: Int)
                }
                private(set) var event: Event = .idle
                func owns(_ process: Int) -> Bool {
                    if case .acquire(process, _) = event { true } else { false }
                }
                @Action mutating func take() { event = .acquire(owner: 2, left: 1) }
                @Invariant var consistent: Bool { !owns(1) }
            }
            """
        let result = Gate.check(source: source, file: "History.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let module = try #require(result.models.first).exported()
        #expect(module.tla.contains(#"[id |-> "top"]"#))
        #expect(module.tla.contains(#"[id |-> "l1", owner |-> 2, left |-> 1]"#))
        #expect(module.tla.contains(#"event.id = "l1""#))
        #expect(module.tla.contains("event.owner = process"))
        let duplicate = source.replacingOccurrences(of: #"@TLATag("id")"#, with: #"@TLATag("owner")"#)
        #expect(Gate.check(source: duplicate, file: "Tag.swift").diagnostics.contains { $0.message.contains("different field names") })
    }
}

extension LibraryAndTreeGateTests {
    @Test func aCaseBindingShadowsAFieldOnlyOnSuccess() throws {
        let source = """
            @TLAModel struct History {
                @TLATag("kind") enum Event: Hashable { case idle, acquire(owner: Int, left: Int) }
                private(set) var event: Event = .idle
                private(set) var owner: Int = 0
                func actual() -> Int {
                    if case let .acquire(owner, _) = event { return owner }
                    return owner
                }
                func guarded() -> Int {
                    guard case .acquire(let owner, _) = event else { return owner }
                    return owner
                }
                @Action mutating func take() { event = .acquire(owner: 2, left: 1) }
                @Invariant var consistent: Bool { actual() == guarded() }
            }
            """
        let result = Gate.check(source: source, file: "History.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let module = try #require(result.models.first).exported()
        #expect(module.tla.contains("owner2 == event.owner"))
        #expect(module.tla.contains("owner3 == event.owner"))
        #expect(module.tla.contains("ELSE owner"))
    }
}
