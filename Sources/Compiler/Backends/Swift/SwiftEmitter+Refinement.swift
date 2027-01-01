import SwiftSyntax
import SwiftTLA
import SwiftTLACheckedModel

extension SwiftEmitter {
    func parameterlessRefinementTarget() throws -> [DeclSyntax] {
        let hidden = hiddenFields
        if hidden.isEmpty {
            return try nativeDeclarations("public typealias Configuration = SwiftTLA.EmptyModelConfiguration")
        }
        // The machine stores the family's positions as the author's struct does, so the target takes them as given.
        guard hidden.count == 1, case .process(let pc)? = hidden.first, case .position(let ordinal)? = processFields[pc],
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
        for refinement in checked.refinements {
            let name = refinement.name.tla ?? refinement.name.unescapedSwift
            let property = try propertyCase(named: name)
            guard let getter = model.surface.refinementGetters[name] else {
                throw unsupported("refinement '\(name)' without its getter")
            }
            // The author's getter builds the target: call it on each state instead of compiling its body again. A target
            // whose positions the author mapped with `position:` takes the positions the getter wrote; any other carries
            // this model's storage. The getter's type names the target, however the author qualified it.
            let storage = mapsPositions(refinement) ? ""
                : model.carriesStorage ? "{ (source: Self) in source._swiftTLACarried }, " : "{ (_: Self) in () }, "
            checks.append("""
            if checking.contains(.\(property)) {
                try type(of: self.\(getter))._swiftTLAProjectAuthored(\(storage){ (state: Self) in state.\(getter) }, from: self,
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
            \(propertyCases { $0.kind == .refinement })
        }
        public func _visitRefinements(\(checking), _ visitor: some SwiftTLA._RefinementVisitor<Self>) throws {
            \(body)
        }
        """)
    }

    /// Whether the author mapped the target's positions with `position:`, a table from this model's steps. Otherwise the
    /// target's position is this model's own, read as it is.
    private func mapsPositions(_ refinement: SwiftTLACheckedModel.Model.Refinement) -> Bool {
        refinement.target.processes.contains { process in
            guard process.path.isEmpty else { return false }
            if case .field = refinement.fields[process.position.index].kind { return false }
            return true
        }
    }
}
