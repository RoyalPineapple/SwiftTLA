import SwiftParser
import SwiftSyntax
import Testing
@testable import SwiftTLA
@testable import SwiftTLANativeCompiler

/// The diagnostic the compiler gives for `source`, or nil when it compiles.
private func diagnostic(_ source: String) throws -> CompilationDiagnostic? {
    do {
        _ = try TLASpecVerifier.parseAndVerify(try modelDeclaration(source))
        return nil
    } catch let diagnostic as CompilationDiagnostic {
        return diagnostic
    }
}

/// The message the compiler gives for `source`, from either kind of source diagnostic.
private func rejection(_ source: String) throws -> String? {
    do {
        _ = try TLASpecVerifier.parseAndVerify(try modelDeclaration(source))
        return nil
    } catch let diagnostic as CompilationDiagnostic {
        return diagnostic.description
    } catch let diagnostic as SourceParseDiagnostic {
        return diagnostic.message
    } catch {
        return String(describing: error)
    }
}

/// A model may take a key type parameter. Inside the model a key supports equality, set membership, use
/// as a dictionary key and use as a sequence element, and nothing that depends on what the keys are or
/// on the order of a set or dictionary of keys.
@Suite("A model's key type parameter")
struct KeyTypeParameterTests {
    @Test("a model generic over Hashable & Sendable keys type-checks, and its state holds the key type")
    func genericModelTypeChecks() throws {
        let compiled = try TLASpecVerifier.parseAndVerify(try modelDeclaration(keyedVisitSource))
        let types = Dictionary(uniqueKeysWithValues: compiled.program.layout.variables.map {
            ($0.declaration.name, compiled.program.variableTypes[$0.id])
        })
        #expect(types["seen"] == .set(.parameter("Key")))
        #expect(types["last"] == .array(.parameter("Key")))
    }

    @Test("over three model values the model has the states counted by hand")
    func stateCountOverThreeModelValues() throws {
        // Each state is a sequence of distinct keys: 1 + 3 + 6 + 6.
        #expect(keyedVisitStateCount(keys: 3) == 16)
        let compiled = try TLASpecVerifier.parseAndVerify(try modelDeclaration(keyedVisitSource))
        // The renderer writes `CONSTANT Key` and the emitter writes `Machine<Key>` in the next steps.
        // Then this check runs the generated machine over three model values and TLC over {k1, k2, k3}.
        withKnownIssue("the TLA+ renderer and the Swift emitter do not yet write a generic model") {
            _ = try compiled.program.renderModule()
            _ = try SwiftNativeCompiler.members(for: compiled)
        }
    }

    @Test("a key used as a dictionary key and compared for equality type-checks")
    func dictionaryOfKeysTypeChecks() throws {
        let source = try keyedVisit(replacing: "var last: [Key] = []", with: "var last: [Key: Int] = [:]")
            .replacingOccurrences(of: "Assign(state.last, to: state.last.appending(key))",
                                  with: "Guard(state.seen.allSatisfy { other in other != key })")
            .replacingOccurrences(of: "state.last.count == state.seen.count", with: "state.last.count == 0")
        let message = try rejection(source)
        #expect(message == nil, "\(message ?? "")")
    }

    @Test("filtering and quantifying over a set of keys type-checks: none depends on order")
    func setOperationsOverKeysTypeCheck() throws {
        let source = try keyedVisit(replacing: "Guard(!state.seen.contains(key))", with: """
            Guard(!state.seen.contains(key) && !config.keys.filter { other in other != key }.contains(key)
                && config.keys.allSatisfy { other in other == key || other != key })
            """)
        let message = try rejection(source)
        #expect(message == nil, "\(message ?? "")")
    }

    @Test("a type parameter must be Hashable & Sendable and nothing more",
          arguments: [
            ("<Key: Hashable>", "Hashable & Sendable"),
            ("<Key>", "Hashable & Sendable"),
            ("<Key: Hashable & Sendable & Comparable>", "no order"),
            ("<Key: Comparable & Hashable & Sendable>", "no order"),
            ("<Key: Hashable & Sendable & Numeric>", "equality only"),
            ("<Key: Hashable & Sendable> where Key: Comparable", "where clause")
          ])
    func parameterConstraints(clause: String, rule: String) throws {
        let source = try keyedVisit(replacing: "<Key: Hashable & Sendable>", with: clause)
        let message = try #require(try rejection(source), "\(clause)")
        #expect(message.contains(rule), "\(message)")
    }

    @Test("ordering keys is rejected: a key has no order",
          arguments: ["state.last[1] < key", "key >= key", "state.last[1] <= state.last[2]"])
    func orderingRejected(comparison: String) throws {
        let source = try keyedVisit(replacing: "Guard(!state.seen.contains(key))",
                                    with: "Guard(!state.seen.contains(key) && \(comparison))")
        let found = try #require(try diagnostic(source), "\(comparison)")
        #expect(found.code == .unsupportedTypeParameterOperation, "\(found)")
        #expect(found.actual.contains("type parameter Key supports equality only"), "\(found)")
    }

    @Test("arithmetic on keys is rejected: a key is not a number",
          arguments: ["key + 1 == 2", "state.last[1] - key == 0"])
    func arithmeticRejected(expression: String) throws {
        let source = try keyedVisit(replacing: "Guard(!state.seen.contains(key))",
                                    with: "Guard(!state.seen.contains(key) && \(expression))")
        let found = try #require(try diagnostic(source), "\(expression)")
        #expect(found.code == .unsupportedTypeParameterOperation, "\(found)")
        #expect(found.actual.contains("type parameter Key supports equality only"), "\(found)")
    }

    @Test("an order made by iterating a set of keys with CHOOSE is rejected: the order is the set's, which the keys do not have")
    func chooseOverKeysRejected() throws {
        let source = try keyedVisit(
            replacing: "Assign(state.last, to: state.last.appending(key))",
            with: "Assign(state.last, to: state.last.appending(Select(from: config.keys) { other in !state.seen.contains(other) }))")
        let found = try #require(try diagnostic(source))
        #expect(found.code == .orderDependentTypeParameterUse, "\(found)")
        #expect(found.actual.contains("CHOOSE over a set of Key"), "\(found)")
    }

    @Test("a random element of a set of keys is rejected: the draw depends on the set's iteration order")
    func randomElementOfKeysRejected() throws {
        let source = try keyedVisit(replacing: "Assign(state.last, to: state.last.appending(key))",
                                    with: "Assign(state.last, to: state.last.appending(RandomElement(from: config.keys)))")
        let found = try #require(try diagnostic(source))
        #expect(found.code == .orderDependentTypeParameterUse, "\(found)")
        #expect(found.actual.contains("RandomElement over a set of Key"), "\(found)")
    }

    @Test("CHOOSE and RandomElement over a set of numbers still type-check in a generic model")
    func choiceOverNumbersTypeChecks() throws {
        let source = try keyedVisit(replacing: "var last: [Key] = []", with: "var last: [Int] = []")
            .replacingOccurrences(of: "Assign(state.last, to: state.last.appending(key))", with: """
                Assign(state.last, to: state.last.appending(RandomElement(from: Set<Int>([1, 2])))
                    .appending(Select(from: Set<Int>([1, 2])) { number in number > 1 }))
                """)
            .replacingOccurrences(of: "state.last.count == state.seen.count", with: "state.last.count == 2 * state.seen.count")
        let message = try rejection(source)
        #expect(message == nil, "\(message ?? "")")
    }
}
