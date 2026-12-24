import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftSyntaxMacros
import enum SwiftTLAGateCore.Gate

/// `@Service var payments: any PaymentProcessor`: the property has only a getter. Swift type-checks the process's awaited
/// calls against it, and the machine runs each as a step that asks the app's gateway. A request answered in place calls
/// the getter: the app's gateway, or in a check a value whose requests give every reply.
public protocol ServiceExpansion: AccessorMacro, PeerMacro {}

extension ServiceExpansion {
    public static func expansion(of node: AttributeSyntax, providingAccessorsOf declaration: some DeclSyntaxProtocol,
                                 in context: some MacroExpansionContext) throws -> [AccessorDeclSyntax] {
        guard let variable = declaration.as(VariableDeclSyntax.self), variable.bindings.count == 1,
              let binding = variable.bindings.first, binding.initializer == nil, binding.accessorBlock == nil,
              let type = binding.typeAnnotation?.type, type.is(SomeOrAnyTypeSyntax.self) else {
            throw ServicePropertyError()
        }
        guard let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text else { throw ServicePropertyError() }
        if let standIn = Gate.StandIn.type(of: variable) {
            // An app asks its gateway: the one connected to the struct, else the run's. A check, which has no gateway,
            // runs the author's code on the stand-in the struct holds, `_\(name)`.
            let requirement = type.as(SomeOrAnyTypeSyntax.self)?.constraint.trimmedDescription ?? type.trimmedDescription
            let onGateway = "_swiftTLAConnected_\(name) || SwiftTLA._inPlaceGateway((any \(requirement)).self) != nil"
            return ["""
                _read {
                    if \(raw: onGateway) {
                        yield _swiftTLAGateway_\(raw: name)
                    } else {
                        yield _\(raw: name)
                    }
                }
                """, """
                _modify {
                    if \(raw: onGateway) {
                        yield &_swiftTLAGateway_\(raw: name)
                    } else {
                        var _standIn: any \(raw: requirement) = _\(raw: name)
                        yield &_standIn
                        // swiftlint:disable:next force_cast
                        _\(raw: name) = _standIn as! \(raw: standIn)
                    }
                }
                """]
        }
        // The app's gateway: the one connected to the struct, else the run's (a struct rebuilt during the run). In a
        // check, every reply of each request answered in place.
        return ["""
            _read {
                // The gateway is lent to the call, not copied: a request costs what a call on a stored property costs.
                yield _swiftTLAGateway_\(raw: name)
            }
            """,
            // A request that changes the service, such as a stand-in's `mutating func admit`, changes it in place.
            "_modify { yield &_swiftTLAGateway_\(raw: name) }"]
    }
}

extension ServiceExpansion {
    /// A stand-in's state, which a check holds as a member: `_model`, where an `@Owned` member keeps its own.
    public static func expansion(of node: AttributeSyntax, providingPeersOf declaration: some DeclSyntaxProtocol,
                                 in context: some MacroExpansionContext) throws -> [DeclSyntax] {
        guard let variable = declaration.as(VariableDeclSyntax.self), let standIn = Gate.StandIn.type(of: variable),
              let name = variable.bindings.first?.pattern.as(IdentifierPatternSyntax.self)?.identifier.text else { return [] }
        return ["private var _\(raw: name) = \(raw: standIn)()"]
    }
}

struct ServicePropertyError: Error, CustomStringConvertible {
    var description: String {
        "A @Service property is `var name: any Protocol`, with a protocol the model declares, and no value: the app's "
            + "gateway answers its calls."
    }
}
