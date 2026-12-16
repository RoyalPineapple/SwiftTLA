import SwiftTLA
import SwiftTLACompiler

enum CheckingEffectsFixture {
    case ordered, branches

    private var name: String {
        switch self {
        case .ordered: "OrderedCheckingEffects"
        case .branches: "BranchCheckingEffects"
        }
    }

    /// The interpreter and emitters support these checking operations. The struct surface has no authoring API for them.
    func compile() throws -> MacroCompilation {
        let visits = CheckingRegisterReference(name: "visits")
        var registers: [CheckingRegisterDeclaration] = [.init(reference: visits, swiftType: "Int", initial: .int(0))]
        let fields: [String]
        let statements: [AlgorithmStatementModel]
        switch self {
        case .ordered:
            fields = ["value"]
            let observedLevel = CheckingRegisterReference(name: "observedLevel")
            registers.append(.init(reference: observedLevel, swiftType: "Int", initial: .int(0)))
            let selected = StateExpr.variable("selected")
            statements = [
                .when(.setCheckingRegister(observedLevel, .checkingLevel)),
                .with(variable: "selected", source: .integerRange(.int(1), .int(2)), [
                    .when(.setCheckingRegister(visits, .add(.multiply(.checkingRegister(visits), .int(10)), selected))),
                    .when(.equal(selected, .int(2))),
                    .set(target: .root("value"), value: .checkingRegister(visits))
                ])
            ]
        case .branches:
            fields = ["left", "right"]
            let left = StateExpr.variable("left")
            let right = StateExpr.variable("right")
            statements = [
                .either([
                    .set(target: .root("left"), value: .int(1)),
                    .set(target: .root("right"), value: .int(4))
                ], [
                    .set(target: .root("left"), value: .int(3)),
                    .set(target: .root("right"), value: .int(2))
                ]),
                .when(.setCheckingRegister(visits,
                    .add(.add(.multiply(.checkingRegister(visits), .int(100)), .multiply(left, .int(10))), right))),
                .when(.equal(left, .int(3)))
            ]
        }

        var specification = TLASpec(name: name, variables: fields.map { .init(name: $0, initial: .int(0)) },
            actions: [], invariants: [])
        specification.sourceAtomicSteps = [.init(model: .init(label: .init(name: "advance"), statements: statements), bindings: [])]
        specification.checkingRegisters = registers
        let program = try IRProgram(inputs: SourceTypeResolver().resolve(in: specification.compile()))
        var surface = GeneratedSurface(typeName: name)
        surface.namespace = true
        return try MacroCompilation(program: program, surface: surface)
    }
}
