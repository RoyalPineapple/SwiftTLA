import SwiftParser
import SwiftSyntax
import SwiftTLA
@testable import SwiftTLACompiler
import Testing

/// A domain that is exactly `Set.all(subsetsOf: members)` is tested with `isSubset(of: members)`, not by building
/// every subset; any other form keeps the collection's own `contains`.
struct SubsetDomainMembershipTests {
    private func members(ofGetter body: String) -> String? {
        StructModelSyntax.subsetsMembers(of: Parser.parse(source: body).statements)
    }

    @Test("the subset rule reads the members of an exact Set.all(subsetsOf:)", arguments: [
        ("Set<Int>.all(subsetsOf: 1..<nodeCount + 1)", "1..<nodeCount + 1"),
        ("Set.all(subsetsOf: resources)", "resources"),
        ("return Set.all(subsetsOf: [a, b])", "[a, b]"),
    ])
    func readsMembers(_ body: String, _ expected: String) {
        #expect(members(ofGetter: body) == expected)
    }

    @Test("any other form keeps the collection's own contains", arguments: [
        "Set.all(subsetsOf: resources).filter { !$0.isEmpty }",
        "Array.all(of: resources, counts: 0..<3)",
        "let all = Set.all(subsetsOf: resources)\nreturn all",
        "Dictionary.all(from: keys, to: values)",
    ])
    func keepsContains(_ body: String) {
        #expect(members(ofGetter: body) == nil)
    }

    @Test("isSubset(of:) agrees with membership in every subset", arguments: [0, 1, 2, 3, 4])
    func agreesWithEnumeration(_ count: Int) {
        let members = [1, 2, 2, 3].prefix(count)
        let every = Set<Int>.all(subsetsOf: members)
        for candidate in Set<Int>.all(subsetsOf: 0..<5) {
            #expect(every.contains(candidate) == candidate.isSubset(of: members))
        }
    }
}
