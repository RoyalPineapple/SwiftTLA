import SwiftTLACheckedModel
import Testing

struct SharedDefinitionInstanceExportTests {
    @Test("a generic identity is specialized at each of its two argument types")
    func identityAtTwoTypes() throws {
        let turn = try CheckedTurn(source: """
            @TLAModel struct Shared {
                private(set) var count = 0
                private(set) var flag = false
                private static func Pick<T>(_ input: T) -> T { input }
                @Action mutating func advance() {
                    count = Self.Pick(count)
                    flag = Self.Pick(flag)
                }
            }
            """, declaration: "Shared")
        #expect(turn.checked.helpers.map { $0.value.type } == [.int, .bool])
        #expect(try turn.definition("Pick") == "input")
        #expect(try turn.definition("Pick_2") == "input")
        let advance = try turn.definition("advance")
        #expect(advance.contains("count' = Pick(count)"))
        #expect(advance.contains("flag' = Pick_2(flag)"))
        #expect(!turn.bundle.tla.contains("resolvedFunction"))
    }

    @Test("nested specializations call the matching inner definitions")
    func nestedInstances() throws {
        let turn = try CheckedTurn(source: """
            @TLAModel struct Nested {
                private(set) var count = 0
                private(set) var flag = false
                private static func Pick<T>(_ input: T) -> T { input }
                private static func Twice<T>(_ x: T) -> T { Pick(Pick(x)) }
                @Action mutating func advance() {
                    count = Self.Twice(count)
                    flag = Self.Twice(flag)
                }
            }
            """, declaration: "Nested")
        #expect(turn.checked.helpers.map { $0.value.type } == [.int, .int, .int, .bool, .bool, .bool])
        for name in ["Pick", "Pick_2", "Pick_3", "Pick_4"] {
            #expect(try turn.definition(name) == "input")
        }
        #expect(try turn.definition("Twice") == "Pick_2(Pick(x))")
        #expect(try turn.definition("Twice_2") == "Pick_4(Pick_3(x))")
        let advance = try turn.definition("advance")
        #expect(advance.contains("count' = Twice(count)"))
        #expect(advance.contains("flag' = Twice_2(flag)"))
        #expect(!turn.bundle.tla.contains("resolvedFunction"))
    }

    @Test("the least integer and least string use distinct orders and report empty choices")
    func keepsInstancesWithDifferentText() throws {
        let turn = try CheckedTurn(source: """
            @TLAModel struct Ordered {
                private(set) var count = 0
                private(set) var word = "a"
                private static func Least<T: Hashable>(_ members: Set<T>) -> T {
                    #choose(from: members) { member in true }
                }
                @Action mutating func advance() {
                    count = Self.Least(Set([1, 2]))
                    word = Self.Least(Set(["a", "b"]))
                }
            }
            """, declaration: "Ordered")
        #expect(try turn.definition("Least") == #"SwiftMin({member \in members : TRUE})"#)
        let string = try turn.definition("Least_2")
        #expect(string.contains(#"{member2 \in members : TRUE}"#))
        #expect(string.contains("CHOOSE ") && string.contains("\\A "))
        #expect(string.contains("SwiftUTF8("))
        #expect(!string.contains("SwiftMin("))
        let advance = try turn.definition("advance")
        #expect(advance.contains("count' = Least({1, 2})"))
        #expect(advance.contains(#"word' = Least_2({"a", "b"})"#))
        #expect(try turn.definition("Least_defined") == #"{member \in members : TRUE} /= {}"#)
        #expect(try turn.definition("Least_2_defined") == #"{member2 \in members : TRUE} /= {}"#)
        #expect(try turn.definition(turn.safety("advance")) == #"Least_defined({1, 2}) /\ Least_2_defined({"a", "b"})"#)
        let failure = try turn.definition(turn.failure("advance"))
        #expect(failure.contains("Least_defined({1, 2})"))
        #expect(failure.contains("Least_failure") && failure.contains("Least_2_failure"))
        #expect(turn.bundle.tla.contains(#"<<"noSatisfyingChoice", <<>>>>"#))
        #expect(!turn.bundle.tla.contains("resolvedFunction"))
    }

    @Test("a process step uses the matching type at each call")
    func sharesDefinitionBesideAnAlgorithm() throws {
        let turn = try CheckedTurn(source: """
            @TLAModel struct SharedSteps {
                private(set) var count = 0
                private(set) var flag = false
                private static func Same<T>(_ input: T) -> T { input }
                @TLAName("SharedSteps") @Process private static func run() async throws { try await advance() }
                @Step private mutating func advance() {
                    count = Self.Same(count)
                    flag = Self.Same(flag)
                }
            }
            """, declaration: "SharedSteps")
        #expect(turn.checked.helpers.map { $0.value.type } == [.int, .bool])
        #expect(try turn.definition("Same") == "input")
        #expect(try turn.definition("Same_2") == "input")
        let advance = try turn.definition("advance")
        #expect(advance.contains("count' = Same(count)"))
        #expect(advance.contains("flag' = Same_2(flag)"))
        #expect(!turn.bundle.tla.contains("resolvedFunction"))
    }

    @Test("calls to the same concrete helper share a single definition")
    func repeatedCallsShareDefinition() throws {
        let turn = try CheckedTurn(source: """
            @TLAModel struct Shared {
                private(set) var count = 0
                private func One() -> Int { 1 }
                private func Two() -> Int { One() + One() }
                @Action mutating func advance() { count = Two() }
            }
            """, declaration: "Shared")
        #expect(turn.checked.helpers.count == 2)
        #expect(try turn.definition("One") == "1")
        #expect(try turn.definition("Two") == "One + One")
        #expect(try turn.definition("advance") == "count' = Two")
    }
}
