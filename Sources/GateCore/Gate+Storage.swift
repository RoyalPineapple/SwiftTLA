import struct SwiftTLACheckedModel.Name
import SwiftSyntax

extension Gate {
    /// An explicit receiver bypasses a local binding with the field's name.
    package static func explicitField(_ expression: ExprSyntax) -> TokenSyntax? {
        guard let member = expression.as(MemberAccessExprSyntax.self), member.declName.argumentNames == nil,
              let base = member.base?.as(DeclReferenceExprSyntax.self), base.baseName.tokenKind == .keyword(.self) else { return nil }
        return member.declName.baseName
    }

    package struct LinkWidths: Sendable {
        package var inbox = 1
        package var outbox = 1
        package init() {}
    }

    /// Resolve ownership and the optional queue bound before looking up the
    /// held type. A required link inherits its capacity from its owner.
    package enum MemberRole: Sendable {
        case owned
        case linked(LinkWidths?)

        package var isLinked: Bool {
            if case .linked = self { return true }
            return false
        }

        package var bound: LinkWidths? {
            if case .linked(let value) = self { return value }
            return nil
        }

        init?(_ variable: VariableDeclSyntax) throws(HeaderError) {
            let owned = variable.attributes.has(Vocabulary.owned)
            guard let mark = variable.attributes.attribute(Vocabulary.linked) else {
                guard owned else { return nil }
                self = .owned
                return
            }
            guard !owned else {
                throw HeaderError(message: "A member is @Owned or @Linked, not both.", source: mark)
            }
            guard let arguments = mark.argumentList, !arguments.isEmpty else {
                self = .linked(nil)
                return
            }
            var widths = LinkWidths()
            var inbox = false
            var outbox = false
            for argument in arguments {
                if argument.expression.is(KeyPathExprSyntax.self) {
                    throw HeaderError(message: "A capacity read from the model's Configuration is not supported yet. "
                        + "Write the capacity as a number: capacity: 2.", source: argument)
                }
                guard let literal = argument.expression.as(IntegerLiteralExprSyntax.self),
                      let value = Int(literal.literal.text.filter { $0 != "_" }), value > 0 else {
                    throw HeaderError(message: "Write `@Linked(capacity: n)` with a positive number.", source: argument)
                }
                switch argument.label?.text {
                case "capacity" where !inbox && !outbox:
                    widths.inbox = value
                    widths.outbox = value
                    inbox = true
                case "outboxCapacity" where !outbox:
                    widths.outbox = value
                    outbox = true
                default:
                    throw HeaderError(message: "Write `@Linked(capacity: n)` with a positive number.", source: argument)
                }
            }
            self = .linked(widths)
        }
    }

    struct MemberDeclarations: Sendable {
        var roles: [Int: MemberRole] = [:]
        /// Actual owned types passed to the holder at initialization. Keep the
        /// argument syntax and owner scope until concrete binding.
        var supplied: [Int: IdentifierTypeSyntax] = [:]
        var targets: [String: HandlerTarget] = [:]
        var linkedNames: Set<String> = []
        var handlers: [Int: OutputHandler] = [:]
        var isSystem: Bool { !handlers.isEmpty || !roles.isEmpty }
    }
}

extension Gate {
    /// A stored property has a single role, even when a sibling type is unavailable
    /// to the attached macro. The initializer, state loader and exporter share it.
    package enum Storage {
        case state
        case setting
        case constant(ExprSyntax)

        package init?(_ variable: VariableDeclSyntax, _ binding: PatternBindingSyntax) {
            guard binding.accessorBlock == nil, !variable.attributes.has(Vocabulary.service) else { return nil }
            if variable.bindingSpecifier.tokenKind == .keyword(.let), let value = binding.initializer?.value {
                self = .constant(value)
                return
            }
            guard !variable.modifiers.contains(where: { $0.name.tokenKind == .keyword(.static) }) else { return nil }
            self = variable.bindingSpecifier.tokenKind == .keyword(.var) ? .state : .setting
        }
    }
}

extension Gate {
    /// Keep the original declarations for Swift's type aliases, access modifiers and defaults.
    /// Full initializers interleave state and settings in the order written by the author.
    package struct StoredProperty {
        package let member: MemberBlockItemSyntax
        package let variable: VariableDeclSyntax
        package let binding: PatternBindingSyntax
        package let identifier: TokenSyntax
        package let setting: Bool
        package var name: String { Name.unescaped(identifier.text) }

        package var isMember: Bool { variable.attributes.has(Vocabulary.owned) || variable.attributes.has(Vocabulary.linked) }
        /// A setting with an `@In` domain: the generated `Configuration` initializer checks it, so it throws.
        package var hasDomain: Bool { variable.attributes.has(Vocabulary.domain) }

        /// A concrete client supplies the projection label. Only the declaring
        /// module can read a non-public field or name its stored type.
        package var boundFieldVisit: String? {
            guard !setting, !isMember, !variable.modifiers.contains(where: { $0.name.text == "public" }) else { return nil }
            return "_swiftTLAVisit_" + name
        }

        package var backingName: String {
            isMember ? "_" + name : binding.initializer == nil ? name : "_swiftTLAState_" + name
        }

        /// Validate storage before binding handlers. A malformed collection
        /// must not be mistaken for a singleton with a one-argument handler.
        func checkedCopies() throws(HeaderError) -> TypeSyntax? {
            let type = binding.typeAnnotation?.type
            let initial = binding.initializer?.value
            guard type?.is(DictionaryTypeSyntax.self) == true || type?.is(ArrayTypeSyntax.self) == true
                || initial?.is(DictionaryExprSyntax.self) == true || initial?.is(ArrayExprSyntax.self) == true else { return nil }
            guard let model = Gate.copyModel(in: binding), let empty = initial?.as(DictionaryExprSyntax.self),
                  empty.content.is(TokenSyntax.self) else {
                throw HeaderError(message: "Hold many copies of one model in a dictionary keyed by the ids the app makes, starting empty: "
                    + "`@Owned private(set) var \(name): [MemberID<Device>: Device] = [:]`.", source: variable)
            }
            return model
        }

        package init?(_ member: MemberBlockItemSyntax) {
            guard let variable = member.decl.as(VariableDeclSyntax.self), let binding = variable.bindings.first,
                  let token = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier else { return nil }
            switch Storage(variable, binding) {
            case .state: setting = false
            case .setting: setting = true
            case .constant, nil: return nil
            }
            self.member = member
            self.variable = variable
            // An optional `var` with no value starts as nil, as Swift says: read it as `= nil`.
            self.binding = Self.startsNil(variable, binding)
                ? binding.with(\.initializer, InitializerClauseSyntax(value: NilLiteralExprSyntax())) : binding
            self.identifier = token
        }

        /// A stored `var` of optional type written with no value and no accessors, which Swift starts as nil.
        static func startsNil(_ variable: VariableDeclSyntax, _ binding: PatternBindingSyntax) -> Bool {
            guard variable.bindingSpecifier.tokenKind == .keyword(.var), binding.initializer == nil,
                  binding.accessorBlock == nil else { return false }
            return binding.typeAnnotation?.type.is(OptionalTypeSyntax.self) == true
        }
    }

    /// The fields to copy when resuming an existing machine. The process counter
    /// and saved values belong to the machine, outside the author's State.
    package struct NativeStorage {
        /// Where one process stands, as the author's struct stores it. One process stores it in `_swiftTLAPosition` of
        /// type `Position`; with several, each stores its own, `_swiftTLAPosition_coordinator` of type
        /// `CoordinatorPosition`.
        package struct Position {
            /// Empty for one process; `_coordinator` for the process `coordinator` among several. Every generated name
            /// that belongs to one process ends with it.
            package let suffix: String
            /// The process's position enum.
            package let type: String
            /// The author's spelling of a family key, including type aliases.
            package let family: TypeSyntax?
            /// The loading initializer's argument label and the storage's name.
            package var label: String { "position" + suffix }
            package var storage: String { "_swiftTLAPosition" + suffix }

            package init(_ process: FunctionDeclSyntax, several: Bool) {
                suffix = Self.suffix(of: process.name.text, several: several)
                type = several ? ProcessReader.positionType(of: Name(process.name.text)) : "Position"
                family = process.signature.parameterClause.parameters.first?.type
            }

            package static func suffix(of process: String, several: Bool) -> String {
                several ? "_" + Name.unescaped(process) : ""
            }

            /// The stored type: one position, or one for each member of a family.
            package var storedType: String {
                family.map { "[\($0.trimmedDescription): \(type)]" } ?? type
            }
        }

        package let state: [String]
        package let initialized: Set<String>

        package func storedName(_ name: String) -> String {
            initialized.contains(name) ? "_swiftTLAState_" + name : name
        }

        package let settings: [String]
        /// The model's processes in reading order.
        package let positions: [Position]
        package let hasMachine: Bool
        package let hasActions: Bool

        package init(_ declaration: StructDeclSyntax, checked: DeclarationResult) {
            let fields = declaration.memberBlock.members.compactMap(StoredProperty.init)
            initialized = Set(fields.filter { $0.binding.initializer != nil }.map(\.name))
            let processes = checked.header?.processes.map(\.function) ?? []
            positions = processes.map { Position($0, several: processes.count > 1) }
            if let model = checked.model {
                let end = checked.processes.first?.position.index ?? model.fields.count
                state = model.fields.prefix(end).compactMap { field in
                    field.storage == .effects ? nil : Name.unescaped(field.name.swift)
                }
                settings = model.settings.map { Name.unescaped($0.name.swift) }
                hasActions = !model.actions.isEmpty
                hasMachine = !model.fields.isEmpty || hasActions
                return
            }

            // An adjacent type may be unavailable to a single-declaration macro.
            // Collect only stored names. Swift supplies their types at the call site.
            state = fields.filter { !$0.setting }.map(\.name)
            settings = fields.filter(\.setting).map(\.name)
            let action = declaration.memberBlock.members.contains { member in
                member.decl.as(FunctionDeclSyntax.self)?.attributes.has(Vocabulary.action) == true
            }
            hasActions = action || !processes.isEmpty
            hasMachine = hasActions || !state.isEmpty
                || checked.header?.output != nil
        }
    }
}
