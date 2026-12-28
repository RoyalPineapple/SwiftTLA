import SwiftSyntax

extension Gate {
    /// Both the model macro and the build plugin see the declaration as Swift tokens.
    /// Ignore formatting and comments. Keep token boundaries and the enclosing Swift names.
    package struct Record: Sendable {
        package let name: String
        package let digest: String
        package let key: String

        /// The target record lives in a separate source file and has no
        /// specialization parameters for an open generic declaration.
        let canNameMachine: Bool

        package static func namesMachine(_ declaration: some SyntaxProtocol) -> Bool {
            let item = Syntax(declaration)
            guard item.is(StructDeclSyntax.self) || item.is(EnumDeclSyntax.self) else { return true }
            guard item.as(StructDeclSyntax.self)?.genericParameterClause == nil,
                  item.as(EnumDeclSyntax.self)?.genericParameterClause == nil else { return false }
            return item.asProtocol(WithModifiersSyntax.self)?.modifiers.contains {
                $0.name.text == "private" || $0.name.text == "fileprivate"
            } != true
        }

        /// The record's member that says the gate accepted `model`, a name with its enclosing types (`Outer.Inner`).
        package static func judgedName(module: String, model: String) -> String {
            "_judged_" + module + "_" + model.replacingOccurrences(of: ".", with: "_")
        }

        /// A missing operation selects a process turn. A missing link selects ordinary outputs.
        /// Encode the components separately so role paths and escaped names cannot alias.
        package func demandName(module: String, operation: String?, link: String?) -> String {
            "_demand_" + fieldKey([module, name, digest, operation, link])
        }

        package func enabledName(module: String) -> String {
            "_enabled_" + fieldKey([module, name, digest])
        }

        private func fieldKey(_ parts: [String?]) -> String {
            func component(_ text: String?) -> String {
                guard let text else { return "n" }
                return "s" + text.utf8.map { String(Int($0), radix: 16) }.map {
                    $0.count == 1 ? "0" + $0 : $0
                }.joined()
            }
            return parts.map(component).joined(separator: "_")
        }

        package init(_ model: StructDeclSyntax, file: String, enclosing: [String]) {
            name = (enclosing + [model.name.text]).joined(separator: ".")
            canNameMachine = sequence(first: Syntax(model), next: \.parent)
                .allSatisfy { Self.namesMachine($0) }
            let filename = file.split(separator: "/").last ?? ""
            // A stable FNV-1a checksum for stale build products. Swift.Hasher changes between processes.
            var checksum: UInt64 = 0xcbf2_9ce4_8422_2325
            for token in model.tokens(viewMode: .sourceAccurate) {
                for byte in token.text.utf8 {
                    checksum = (checksum ^ UInt64(byte)) &* 0x0000_0100_0000_01b3
                }
                checksum &*= 0x0000_0100_0000_01b3
            }
            digest = String(checksum, radix: 16)
            key = "\(filename):\(name):\(digest)"
        }
    }

    /// Models a target says no read can judge yet: each is named by hand in the target as
    /// `extension SwiftTLAGateRecord { static var _judged_<module>_<model>: Bool { true } }`, so it builds although the
    /// gate has not read it. The models of a file whose models are all named are left unread; the module-wide rules
    /// still read the file. Each name is a gap in the gate, and the list only shrinks.
    package struct KnownGaps: Sendable {
        package let models: [String]
        package let files: Set<String>
        package let problems: [String]

        package init(sources: [(file: String, source: String)], module: String) {
            var named: Set<String> = []
            var byFile: [String: [String]] = [:]
            for (file, source) in sources {
                let tree = Gate.parse(source)
                for item in tree.statements {
                    if let ext = item.item.as(ExtensionDeclSyntax.self), ext.extendedType.trimmedDescription == "SwiftTLAGateRecord" {
                        for member in ext.memberBlock.members {
                            guard let variable = member.decl.as(VariableDeclSyntax.self) else { continue }
                            for binding in variable.bindings {
                                guard let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text else { continue }
                                let prefix = Record.judgedName(module: module, model: "")
                                if name.hasPrefix(prefix) { named.insert(String(name.dropFirst(prefix.count))) }
                            }
                        }
                    }
                }
                func collect(_ items: [DeclSyntax], enclosing: [String]) {
                    for decl in items {
                        guard let group = decl.asProtocol(DeclGroupSyntax.self), let named = decl.asProtocol(NamedDeclSyntax.self) else { continue }
                        let path = enclosing + [named.name.text]
                        if decl.is(StructDeclSyntax.self), group.attributes.contains(where: {
                            $0.as(AttributeSyntax.self)?.attributeName.trimmedDescription.contains("TLAModel") == true
                        }) {
                            byFile[file, default: []].append(path.joined(separator: "_"))
                        }
                        collect(group.memberBlock.members.map(\.decl), enclosing: path)
                    }
                }
                collect(tree.statements.compactMap { $0.item.as(DeclSyntax.self) }, enclosing: [])
            }
            var files: Set<String> = []
            var problems: [String] = []
            for (file, models) in byFile where models.contains(where: named.contains) {
                if models.allSatisfy(named.contains) {
                    files.insert(file)
                } else {
                    let rest = models.filter { !named.contains($0) }.joined(separator: ", ")
                    problems.append("\(file): error: name every model of this file as a known gap, or none: \(rest) is not named")
                }
            }
            let declared = Set(byFile.values.joined())
            for model in named.sorted() where !declared.contains(model) {
                problems.append("error: the known gap \(model) is not a model of \(module)")
            }
            self.models = named.sorted()
            self.files = files
            self.problems = problems
        }
    }
}
