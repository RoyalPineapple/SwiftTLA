import SwiftTLACompilerSupport
import SwiftParser
import SwiftSyntax
import SwiftTLA
import struct SwiftTLACheckedModel.Expr
import typealias SwiftTLACheckedModel.FieldID

extension SwiftEmitter {
    /// The `Property` enum and what the checker and reports read about each case: its name in TLC's output, the name a
    /// report shows, the author's Swift getter and where an invariant is written.
    func propertyIdentityDeclarations() throws -> [DeclSyntax] {
        /// The entries of a dictionary literal from each property to `value`, leaving out the properties without one.
        func entries(_ value: (ModelProperty) -> String?) -> [String] {
            properties.compactMap { property in value(property).map { ".\(property.identifier): \($0)" } }
        }
        func dictionary(_ entries: [String]) -> String {
            entries.isEmpty ? "[:]" : "[" + entries.joined(separator: ",\n") + "]"
        }
        let swiftNames = model.surface.authoredStruct?.claimSwiftNames ?? [:]
        let cases = properties.map { "case \($0.identifier)" }.joined(separator: "\n")
        let locations = entries { property in
            property.kind == .invariant ? model.surface.invariantLocations[property.name] : nil
        }
        var declarations = try nativeDeclarations("""
        public enum Property: Hashable, CaseIterable, Sendable {
            \(cases)
        }
        public static var formalPropertyNames: [Property: \(nativeStringType)] {
            \(dictionary(entries { String(reflecting: $0.formalName) }))
        }
        public static var propertyDisplayNames: [Property: \(nativeStringType)] {
            \(dictionary(entries { String(reflecting: $0.displayName) }))
        }
        public static var claimSwiftNames: [Property: \(nativeStringType)] {
            \(dictionary(entries { swiftNames[$0.name].map { String(reflecting: $0) } }))
        }
        """)
        declarations += try valueSymmetryDeclarations()
        if !locations.isEmpty {
            declarations += try nativeDeclarations("""
            public static var authoredInvariantLocations: [Property: SwiftTLA.AuthoredBranchLocation] {
                \(dictionary(locations))
            }
            """)
        }
        return declarations
    }

    /// Swaps are justified by the bound declaration, including types and extensions in other files.
    private func valueSymmetryDeclarations() throws -> [DeclSyntax] {
        guard model.surface.authoredStruct != nil else { return [] }
        let settings = hasSettings ? "try configuration.formalParameters()" : "nil"
        return try nativeDeclarations("""
        public func _valueSymmetryFacts() throws -> SwiftTLA.ValueSymmetryModelFacts<Property> {
            guard let proof = Self._swiftTLAValueSymmetry else { return .unknown }
            return proof.facts(properties: Self.formalPropertyNames, swiftNames: Self.claimSwiftNames, settings: \(settings))
        }
        """)
    }

    /// The positions in the formal state of the fields a view lists as a tuple, `(a, b)`, when it reads nothing else:
    /// the check then keys a state by those fields of its formal projection, without evaluating the view.
    private func viewSlots(_ value: SwiftTLACheckedModel.Expr, positions: [FieldID: Int]) -> [Int]? {
        guard case .record(let parts) = value.kind, case .record(let declared) = value.type, declared.isTuple else { return nil }
        let slots = parts.compactMap { part -> Int? in
            guard case .field(let id) = part.kind else { return nil }
            return positions[id]
        }
        return slots.count == parts.count ? slots : nil
    }

    /// The machine's check hooks: its views, its fairness groups, its starts and its public-action expectations, each
    /// selected by position. The library's one `CheckRequest` calls them; nothing scenario-shaped is generated.
    mutating func validationDeclarations() throws -> [DeclSyntax] {
        guard model.namespace else { return [] }
        let hasConfiguration = hasSettings
        // A projection lists its entries by formal name, so a view reads a field at its place in that order.
        let projectionSlots = Dictionary(uniqueKeysWithValues: projectedFields.sorted {
            formalName(of: $0).utf8.lexicographicallyPrecedes(formalName(of: $1).utf8)
        }.enumerated().compactMap { slot, field in field.checkedField.map { ($0, slot) } })
        var viewVisits: [String] = []
        var viewProjections: [String] = []
        var viewDeclarations: [String] = []
        var viewNames: [String] = []
        // A view is the author's property: the check keys a state by its value, and writes its formal value.
        for (index, view) in checked.helpers.filter(\.isStateView).enumerated() {
            let property = view.name.unescapedSwift
            guard let type = model.surface.authoredStruct?.viewTypes[property] else {
                throw unsupported("the checked state view \(property) has no Swift type")
            }
            viewNames.append(property)
            // Search and replay ask the same getter about the supplied snapshot.
            let parameters = hasConfiguration ? ", " + machineParameters : ""
            let arguments = hasConfiguration ? ", " + machineArguments : ""
            viewDeclarations.append("""
            private static func _readView\(index)(_ state: Self\(parameters)) throws -> \(type) {
                \(authoredModelRead("_model.`\(property)`"))
            }
            """)
            let settings = hasConfiguration ? ", configuration: machine.configuration" : ""
            let identity = "try Self._readView\(index)(machine.snapshot\(settings))"
            let project: String
            if let slots = viewSlots(view.value, positions: projectionSlots) {
                viewDeclarations.append("private static let __swifttlaViewSlots\(index): [\(nativeIntType)] = \(slots)")
                project = "{ _ in .tupleFields(Self.__swifttlaViewSlots\(index)) }"
            } else {
                // The evaluated VIEW writes its formal value through the same typed walk as a state.
                var sink = "__SwiftTLAProjectionSink"
                while type.contains(sink) { sink += "_" }
                viewDeclarations.append("""
                private struct __SwiftTLAViewValue\(index): SwiftTLA._NativeFormalValue {
                    let value: \(type)
                    func _visitFormalValue<\(sink): SwiftTLA._NativeProjectionSink>(into sink: inout \(sink)) throws {
                        try (\(formalWrite(view.value.type)))(value, &sink)
                    }
                }
                """)
                project = "{ identity in .evaluated(__SwiftTLAViewValue\(index)(value: identity)) }"
            }
            viewVisits.append("""
            case \(index):
                try visitor.visit(identity: { machine, level in \(identity) }, project: \(project))
            """)
            viewProjections.append("""
            case \(index):
                let _view = try Self._readView\(index)(snapshot\(arguments))
                return try SwiftTLA._nativeFormalProjection([
                    .init(token: SwiftTLA.TLAStateProjection.Token(validating: "View")!,
                          value: try SwiftTLA._nativeFormalArgument(_view, \(formalWrite(view.value.type))))])
            """)
        }
        let configurationType = hasConfiguration ? "Configuration" : "SwiftTLA.EmptyModelConfiguration"
        let configurationArgument = hasConfiguration ? "configuration: configuration" : ""
        let profiles = checked.fairnessProfiles
        let fairnessNames = profiles.map(\.name.unescapedSwift)
        let formalFairnessNames = profiles.map { $0.name.tla ?? $0.name.unescapedSwift }
        var hooks: [String] = ["""
        public static var _modelDeclarationName: \(nativeStringType) { \(String(reflecting: model.typeName)) }
        public static var _compilationIdentity: \(nativeStringType) { \(String(reflecting: model.identity.value)) }
        public static func _starts(configuration: \(configurationType), sampled _: \(nativeBoolType))
            throws -> [Self] {
            try Self.initialMachines(\(configurationArgument))
        }
        """]
        if !profiles.isEmpty {
            hooks.append("""
            public static var _fairnessGroupNames: [\(nativeStringType)] { \(fairnessNames) }
            public static var _formalFairnessGroupNames: [\(nativeStringType)] { \(formalFairnessNames) }
            public func _fairnessGroupConditions(_ group: \(nativeIntType)) throws -> [SwiftTLA.MachineFairnessCondition<Self, Action>] {
                switch group {
                \(profiles.indices.map { "case \($0): return try _fairnessProfile\($0)Conditions()" }.joined(separator: "\n"))
                default: throw SwiftTLA.ExplorationError.unknownFairnessGroup(group)
                }
            }
            """)
        }
        if !viewVisits.isEmpty {
            let operators = model.formalNames.views.map(\.text)
            if operators != viewNames {
                hooks.append("public static var _formalViewNames: [\(nativeStringType)] { \(operators) }")
            }
            hooks.append("""
            public static var _viewNames: [\(nativeStringType)] { \(viewNames) }
            public static func _visitView(_ view: \(nativeIntType), _ visitor: some SwiftTLA._ViewVisitor<Self>) throws {
                switch view {
                \(viewVisits.joined(separator: "\n"))
                default: throw SwiftTLA.ExplorationError.unknownView(view)
                }
            }
            public func _viewProjection(_ view: \(nativeIntType), of snapshot: Self, atLevel level: \(nativeIntType))
                throws -> SwiftTLA.TLAStateProjection {
                switch view {
                \(viewProjections.joined(separator: "\n"))
                default: throw SwiftTLA.ExplorationError.unknownView(view)
                }
            }
            """)
        }
        if model.supportsPublicActions {
            // Each public field is written from the author's stored value by its checked type.
            let publicFields = model.api.variables.map { field in
                let name = model.formalName(of: field.id)
                let type = checked.fields[field.id.index].type
                return "try sink.field(SwiftTLA._nativeFormalProjectionToken(validating: \(String(reflecting: name)))!, "
                    + "state.\(stateMemberNames[field.id]!), \(formalWrite(type)))"
            }.joined(separator: "\n")
            hooks.append("""
            private static func __swifttlaInteractionProjection(_ state: Self) throws -> SwiftTLA.TLAStateProjection {
                \(publicFields.isEmpty ? "let" : "var") sink = SwiftTLA._NativeProjectionCollector()
                \(publicFields)
                return try sink.projection()
            }
            public static func _interactionProjection(_ state: Self) throws -> SwiftTLA.TLAStateProjection {
                try Self.__swifttlaInteractionProjection(state)
            }
            public static func _interactionCall(for action: Action) throws -> SwiftTLA.FormalActionCall {
                try Self._formalCall(for: action)
            }
            public static func _interactionMachine(_ state: Self, configuration: \(configurationType)) throws -> Self {
                try Self(validating: state\(hasConfiguration ? ", configuredWith: configuration" : ""))
            }
            """)
        }
        return try nativeDeclarations((viewDeclarations + hooks).joined(separator: "\n"))
    }
}
