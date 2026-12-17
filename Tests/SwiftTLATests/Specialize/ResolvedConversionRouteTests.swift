import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler

/// A value enters a union through one alternative, which type checking chooses. The program carries that choice,
/// and publication rejects a choice that the value's type does not support. The expected routes are written by hand.
struct ResolvedConversionRouteTests {
    private static let number = CompiledValueType.int
    private static let slot = CompiledValueType.oneOf(.int, .bool)
    private static let mixed = CompiledValueType.finite([.integer(1), .boolean(true)])
    private static let one = CompiledValueType.finite([.integer(1)])
    private static let yes = CompiledValueType.finite([.boolean(true)])

    /// The step stores an integer, or a value that is 1 or TRUE, in a variable that holds an integer or a Boolean.
    private func storage(source: CompiledValueType) throws -> IRProgram.Storage {
        let model = TLASpec(name: "ConversionRoute", variables: [
            .init(name: "source", initialization: .value(.int(1)), resolvedValueType: source, origin: .source),
            .init(name: "slot", initialization: .value(.int(0)), resolvedValueType: Self.slot, origin: .source)
        ], actions: [.init(name: "store", body: .and(.assign(.named("slot"), .variable("source")), .unchanged(.named("source"))))],
            invariants: [])
        let inputs = try SourceTypeResolver().resolve(in: model.compile())
        var checker = try TypeChecker(inputs: inputs)
        return try specialize(checker.checkProgram(), inputs: inputs)
    }

    private func expectRejected(_ storage: IRProgram.Storage, from source: CompiledValueType) {
        do {
            _ = try IRProgram(sealing: storage)
            Issue.record("Published a conversion by a route its type does not support")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.path == "expression.conversion")
            #expect(diagnostic.actual == "no valid route from \(source.swiftType) to \(Self.slot.swiftType)")
        } catch {
            Issue.record(error)
        }
    }

    @Test("An integer enters the integer alternative, and publication rejects each other route")
    func singleAlternative() throws {
        let original = try storage(source: Self.number)
        let pair = ResolvedProjectionPair(source: Self.number, target: Self.slot)
        #expect(original.projections[pair] == .union(.alternative(0)))
        _ = try IRProgram(sealing: original)
        let altered: [ResolvedReadProjection?] = [
            .union(.alternative(1)), .union(.alternative(2)), .union(.members), .standard, .rejected, nil
        ]
        for route in altered {
            var changed = original
            changed.projections[pair] = route
            expectRejected(changed, from: Self.number)
        }
    }

    @Test("Each member of a finite type enters its own alternative, and publication rejects one member sent to the other")
    func memberAlternatives() throws {
        let original = try storage(source: Self.mixed)
        #expect(original.projections[.init(source: Self.mixed, target: Self.slot)] == .union(.members))
        #expect(original.projections[.init(source: Self.one, target: Self.slot)] == .union(.alternative(0)))
        #expect(original.projections[.init(source: Self.yes, target: Self.slot)] == .union(.alternative(1)))
        _ = try IRProgram(sealing: original)
        var changed = original
        changed.projections[.init(source: Self.yes, target: Self.slot)] = .union(.alternative(0))
        expectRejected(changed, from: Self.yes)
    }

    @Test("A checked view keeps the alternative of a nested record and reads its fields by name")
    func checkedViewRoutes() throws {
        let types = try CompiledTypeContext(enums: .init(), formalNames: [:])
        let source = CompiledValueType.record([.init(name: "from", type: .string), .init(name: "to", type: .int)])
        let reordered = CompiledValueType.nominalRecord("Transfer", [.init(name: "to", type: .int), .init(name: "from", type: .string)])
        let target = CompiledValueType.union([.int, reordered])
        var routes = CheckedProjectionRoutes()
        var checks: [ResolvedProjectionPair: ResolvedReadProjection] = [:]
        routes.resolve(source, to: target, in: types, checks: &checks)
        #expect(routes.unions == [.init(source: source, target: target): .route(.alternative(1))])
        #expect(routes.recordFields == [.init(source: source, target: reordered): [1, 0]])
        var unmatched = CheckedProjectionRoutes()
        unmatched.resolve(.set(.int), to: Self.slot, in: types, checks: &checks)
        #expect(unmatched.unions == [.init(source: .set(.int), target: Self.slot): .unmatched])
    }
}
