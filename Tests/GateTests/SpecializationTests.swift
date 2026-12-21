import Foundation
import SwiftTLACheckedModel
import SwiftTLAExport
import SwiftTLAGateCore
import Testing

struct SpecializationTests {
    @Test func eachCallSuppliesItsOwnConcreteElementType() throws {
        let result = Gate.check(source: """
            @TLAModel struct Values {
                private(set) var value = 0
                private static func first<T: Hashable>(_ items: [T]) -> T { items[0] }
                @Action mutating func add() {
                    let numbers = [2, 1]
                    let flags = [false, true]
                    value = Self.first(flags) ? 1 : Self.first(numbers)
                }
            }
            """, file: "Values.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let model = try #require(result.models.first)
        #expect(Set(model.helpers.map(\.value.type)) == [.bool, .int])
        let tla = try model.exported().tla
        #expect(tla.contains("first(flags)"))
        #expect(tla.contains("first_2(numbers)"))
    }

    @Test func anUnqualifiedGenericHelperTakesPrecedenceOverTheStandardFunction() throws {
        let result = Gate.check(source: """
            @TLAModel struct Shadow {
                private(set) var value = 0
                private static func min<T>(_ x: T, _ y: T) -> T { x }
                private static func test() -> Int { min(3, 1) }
                @Action mutating func mutate() { value = Self.test() + Self.min(4, 2) }
            }
            """, file: "Shadow.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let model = try #require(result.models.first)
        let tla = try model.exported().tla
        #expect(tla.contains("test == min(3, 1)"))
    }

    @Test func librarySpecializationsKeepTheirOwner() throws {
        let helpers = """
            @TLALibrary enum Lists {
                static func first<T>(of values: [T]) -> T { values[start()] }
                private static func start() -> Int { 0 }
            }
            """
        let source = """
            @TLAModel struct Values {
                private(set) var value = 0
                private static func start() -> Int { 1 }
                @Action mutating func add() {
                    let numbers = [2, 1]
                    value = Lists.first(of: numbers)
                }
            }
            """
        let result = Gate.check(sources: [("Values.swift", source), ("Lists.swift", helpers)])
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let model = try #require(result.models.first)
        let first = try #require(model.helpers.first { $0.name.swift == "Lists.first" })
        let calls = first.value.calledHelpers.map { model.helpers[$0].name.swift }
        #expect(calls == ["Lists.start"])
        let tla = try model.exported().tla
        #expect(tla.contains("Lists_first(numbers)"))
    }

    @Test func passingAFunctionUsesTheSuppliedBody() throws {
        let result = Gate.check(source: """
            @TLAModel struct Values {
                private(set) var value = 0
                private static func apply(_ value: Int, _ transform: (Int) -> Int) -> Int { transform(value) }
                private static func increment(_ n: Int) -> Int { n + 1 }
                private static func transform(_ n: Int) -> Int { n - 1 }
                private static func increase(_ n: Int) -> Int { apply(n, increment) }
                @Action mutating func add() { value = Self.increase(value) }
            }
            """, file: "Values.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let model = try #require(result.models.first)
        let apply = try #require(model.helpers.first { $0.name.swift == "apply" })
        guard case .call(let target, _) = apply.value.kind else {
            Issue.record("The function argument must resolve to a model helper.")
            return
        }
        #expect(model.helpers[target.index].name.swift == "increment")
        _ = try model.exported()
    }

    @Test func theFoldPassesTheSuffixAsTheSecondArgument() throws {
        let result = Gate.check(source: """
            @TLAModel struct Values {
                private(set) var value = 0
                private static func reduce<Element, Result>(
                    _ combine: (Element, Result) -> Result, _ rows: [Element], _ seed: Result
                ) -> Result {
                    rows.foldRight(seed) { row, rest in combine(row, rest) }
                }
                private static func result(_ rows: [Int]) -> Int {
                    reduce({ item, later in item - later }, rows, 0)
                }
                @Action mutating func run() { value = Self.result([5, 2, 1]) }
            }
            """, file: "Values.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let model = try #require(result.models.first)
        let tla = try model.exported().tla
        #expect(tla.contains("RECURSIVE reduce(_, _)"))
        #expect(tla.contains("reduce(SubSeq(rows, 2, Len(rows)), seed)"))
        #expect(tla.contains("item - later"))
    }

    @Test(arguments: [
        "private static func unused<T>(_ value: T) -> Int { unknown }",
        "private static func f<T>(_ value: T) -> Int { f(value) }; private static func run() -> Int { f(1) }",
        "private static func f<T>(_ x: T, _ y: T) -> T { y }; private static func run() -> Int { f(1, true) }",
        "private static func f<T>(_ x: T) -> Int { caller }; private static func run(_ caller: Int) -> Int { f(1) }"
    ])
    func unknownOrInconsistentTypesCannotHideBehindAGenericSignature(_ function: String) {
        let result = Gate.check(source: """
            @TLAModel struct Values {
                private(set) var value = 0
                \(function)
            }
            """, file: "Values.swift")
        #expect(result.models.isEmpty)
        #expect(!result.diagnostics.isEmpty)
    }

    @Test(arguments: ["KeyValueStore/KVsnap", "SpecifyingSystems/AdvancedExamples/InnerSerial"])
    func upstreamExamplesUseTheirOriginalStaticHelpers(_ example: String) throws {
        let path = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Examples/Sources/UpstreamPorts/" + example + ".swift")
        let result = Gate.check(source: try String(contentsOf: path, encoding: .utf8), file: path.path)
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let model = try #require(result.models.first)
        let tla = try model.exported().tla
        #expect(tla.contains("RECURSIVE "))
    }
}
