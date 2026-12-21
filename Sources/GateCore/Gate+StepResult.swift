import SwiftSyntax

extension Gate {
    package static func underlyingType(of written: TypeSyntax, in model: StructDeclSyntax?) throws(HeaderError) -> TypeSyntax {
        guard let model else { return written }
        var type = written
        var seen = Set<String>()
        while let identifier = type.as(IdentifierTypeSyntax.self),
              let alias = model.memberBlock.members.compactMap({ $0.decl.as(TypeAliasDeclSyntax.self) })
                .first(where: { $0.name.text == identifier.name.text }) {
            guard seen.insert(alias.name.text).inserted else {
                throw HeaderError(message: "A model type alias cannot refer to itself.", source: written)
            }
            if alias.genericParameterClause != nil || identifier.genericArgumentClause != nil { break }
            type = alias.initializer.value
        }
        return type
    }

    /// What an awaited turn hands back to the process function.
    package enum ProcessTurnKind: Equatable, Sendable {
        case unit
        case boolean
        case value
        case optional
        case progressUnit
        case progressBoolean
        case progressValue

        package var mayPend: Bool {
            switch self {
            case .progressUnit, .progressBoolean, .progressValue: true
            case .unit, .boolean, .value, .optional: false
            }
        }
    }

    package struct StepResult {
        package let payload: TypeSyntax?
        package let kind: ProcessTurnKind
        package var qualified = false

        package static var unit: Self { .init(payload: nil, kind: .unit) }

        package static func read(_ written: TypeSyntax?, in model: StructDeclSyntax?) throws(HeaderError) -> Self {
            guard let written else { return .unit }
            let type = try underlyingType(of: written, in: model)
            let arguments: GenericArgumentListSyntax?
            let qualified: Bool
            if let named = type.as(IdentifierTypeSyntax.self), named.name.text == "Progress" {
                qualified = false
                arguments = named.genericArgumentClause?.arguments
            } else if let member = type.as(MemberTypeSyntax.self), member.name.text == "Progress",
                      member.genericArgumentClause != nil {
                guard member.baseType.trimmedDescription == "SwiftTLA" else {
                    throw HeaderError(message: "Use `SwiftTLA.Progress` for pending or completed process turns.", source: written)
                }
                qualified = true
                arguments = member.genericArgumentClause?.arguments
            } else {
                if isUnit(type) { return .unit }
                if type.is(OptionalTypeSyntax.self) { return .init(payload: type, kind: .optional) }
                return .init(payload: type, kind: isBoolean(type) ? .boolean : .value)
            }
            guard let arguments, arguments.count == 1, case .type(let payload) = arguments.first?.argument else {
                throw HeaderError(message: "Progress takes one payload type, as in `SwiftTLA.Progress<Void>`.", source: written)
            }
            let result = try underlyingType(of: payload, in: model)
            let kind: ProcessTurnKind = isUnit(result) ? .progressUnit : (isBoolean(result) ? .progressBoolean : .progressValue)
            return .init(payload: result, kind: kind, qualified: qualified)
        }

        private static func isUnit(_ type: TypeSyntax) -> Bool {
            ["Void", "Swift.Void", "()"].contains(type.trimmedDescription)
        }

        private static func isBoolean(_ type: TypeSyntax) -> Bool {
            ["Bool", "Swift.Bool"].contains(type.trimmedDescription)
        }
    }
}
