import SwiftSyntax

extension Gate {
    /// Both the model macro and the build plugin see the declaration as Swift tokens.
    /// Ignore formatting and comments. Keep token boundaries and the enclosing Swift names.
    package struct Record: Sendable {
        package let name: String
        package let digest: String
        package let key: String

        /// The record's member that says the gate accepted `model`, a name with its enclosing types (`Outer.Inner`).
        package static func judgedName(module: String, model: String) -> String {
            "_judged_" + module + "_" + model.replacingOccurrences(of: ".", with: "_")
        }

        package init(_ model: StructDeclSyntax, file: String, enclosing: [String]) {
            name = (enclosing + [model.name.text]).joined(separator: ".")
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

    /// The opening lines of the record file the build plugin compiles into a gated target. The plugin cannot see a
    /// target's settings, but this file is compiled with them. Without MemberImportVisibility, a member that any module
    /// imported by any file of the target adds to a standard type (`extension Array { var isEmpty }`) is visible in every
    /// file, also in a model's file that imports only SwiftTLA, and the gate, which reads only the target, would read the
    /// standard word where Swift calls that member.
    package static func recordGuard(module: String) -> String {
        """
        #if !hasFeature(MemberImportVisibility)
        #error("SwiftTLAGate: add .enableUpcomingFeature(\\"MemberImportVisibility\\") to the swiftSettings of the target of \
        module \(module) (Swift 6.1 or later). Without it, a member another module adds to a standard type, such as \
        `extension Array { var isEmpty }`, replaces the standard one in every file of the target, also in a model's file that \
        does not import that module, and the gate reads the standard meaning.")
        #endif
        """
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
