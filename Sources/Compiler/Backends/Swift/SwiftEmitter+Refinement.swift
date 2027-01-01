import SwiftSyntax
import SwiftTLA

extension SwiftEmitter {
    func parameterlessRefinementTarget() throws -> [DeclSyntax] {
        let hidden = program.layout.variables.filter { !$0.exposesPublicState }
        if hidden.isEmpty {
            return try nativeDeclarations("public typealias Configuration = SwiftTLA.EmptyModelConfiguration")
        }
        // The machine stores the family's positions as the author's struct does, so the target takes them as given.
        guard hidden.count == 1, let pc = hidden.first.flatMap({ model.field(of: $0.id) }),
              case .position(let ordinal)? = processFields[pc],
              authoredProcesses[ordinal].family != nil, let type = try processFieldType(pc) else {
            throw unsupported("refinement target requires a mapping for every hidden variable")
        }
        return try nativeDeclarations("""
        public typealias Configuration = SwiftTLA.EmptyModelConfiguration
        static func _machineForRefinement(_ state: Self, position: \(type)) throws -> Self {
            Self._binding(_value: state, \(variable(pc)): position)
        }
        """)
    }

    mutating func refinementDeclarations() throws -> [DeclSyntax] {
        var checks: [String] = []
        for refinement in program.generatedRefinements {
            let property = propertyCases[refinement.id]!
            guard let getter = model.surface.refinementGetters[refinement.name] else {
                throw unsupported("refinement '\(refinement.name)' without its getter")
            }
            // The author's getter builds the target: call it on each state instead of compiling its body again. A family
            // target built with `position:` takes the positions the getter wrote; any other carries this model's storage.
            let storage = refinement.state.contains(where: { $0.fieldName == "position" }) ? ""
                : model.carriesStorage ? "{ (source: Self) in source._swiftTLACarried }, " : "{ (_: Self) in () }, "
            checks.append("""
            if checking.contains(.\(property)) {
                try \(refinement.target)._swiftTLAProjectAuthored(\(storage){ (state: Self) in state.\(getter) }, from: self,
                    { initial, mapping in
                        try visitor.visit(.\(property), initialMachines: initial,
                            abstractBehavior: .\(refinement.behavior.rawValue), mapping: mapping)
                    })
            }
            """)
        }
        let body = checks.joined(separator: "\n")
        let set = swiftCollectionName("Set")
        let checking = "checking: \(set)<Property> = \(set)(Property.allCases)"
        return try nativeDeclarations("""
        public static var refinementProperties: [Property] {
            [\(try program.generatedRefinements.map { ".\(try propertyCase($0.id))" }.joined(separator: ", "))]
        }
        public func _visitRefinements(\(checking), _ visitor: some SwiftTLA._RefinementVisitor<Self>) throws {
            \(body)
        }
        """)
    }
}
