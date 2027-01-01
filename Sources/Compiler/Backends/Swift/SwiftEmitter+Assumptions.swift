import SwiftSyntax
import SwiftTLA

extension SwiftEmitter {
    /// A model with only settings and assumptions. Its check runs the author's own `@Assumption` getters on the
    /// author's struct, loaded from the configuration, so a Swift trap in them stops the check as it stops the app.
    mutating func assumptionMembers() throws -> [DeclSyntax] {
        let assumptions = model.surface.authoredStruct?.assumptions ?? []
        guard checked.claims.allSatisfy({ $0.role == .assumption }), checked.temporals.isEmpty, checked.refinements.isEmpty,
              !assumptions.isEmpty else {
            throw unsupported("assumption-only module with no state, actions, or selected state checks")
        }
        var declarations = try configurationDeclarations(includeStoredConfiguration: false)
        declarations += try valueTypeDeclarations()
        let configured = hasSettings
        let parameterArgument = configured ? "configuration: Configuration" : ""
        // The loading initializer the macro declares in an extension takes each setting as the author's struct
        // stores it, by the overload of `_assumedSetting` that the stored type selects.
        let load = configured ? "try Self(_swiftTLAAssuming: configuration)" : "Self(_swiftTLAAssuming: ())"
        let read = assumptions.map { "(\(String(reflecting: $0)), { _model.`\($0)` })" }.joined(separator: ", ")
        let names = assumptions.map { String(reflecting: $0) }.joined(separator: ", ")
        declarations += try nativeDeclarations("""
        public static func evaluateAssumptions(\(parameterArgument)) throws -> AssumptionEvaluation {
            let _model = \(load)
            return SwiftTLA._authoredAssumptions([\(read)])
        }
        @_documentation(visibility: internal)
        public static var _assumptionNames: [\(nativeStringType)] { [\(names)] }
        public static var _modelDeclarationName: String { \(String(reflecting: model.typeName)) }
        public static var _compilationIdentity: String { \(String(reflecting: model.identity.value)) }
        """)
        declarations += try sharedHelperDeclarations()
        return declarations
    }
}
