import Foundation

/// The purity scan: every function an untranslated action can run either has source here that the scan walks, or is
/// an exact signature on the approved list. Nothing passes by default.
///
/// - Instructions: a closed list. Anything else is refused.
/// - Builtins: a closed list of arithmetic, comparison and conversion builtins.
/// - Symbols: defined in this module (walked), or a Swift function that the demangler reads and the approved list
///   names. A symbol the demangler cannot read is not a Swift function and is refused.
/// - Types in a generic call's substitutions: a standard type, a type this module declares, or a generic parameter.
/// - Every conformance of every type this module declares is walked, since generic code may run any of it.
/// - Sets and Dictionaries: walking one in order is refused. Sorting needs a `<` the compiler wrote, hashing needs an
///   `==` and a hash the compiler wrote, through every field; a floating-point type has no lawful order.
///
/// The scan only refuses. It never changes what is checked.
public struct PurityScan {
    /// One reason the scan refuses, at the author's line when SIL names it.
    public struct Refusal: Hashable, Sendable, CustomStringConvertible {
        public let location: String?
        public let message: String
        public init(location: String?, message: String) {
            self.location = location
            self.message = message
        }
        public var description: String { (location.map { $0 + ": " } ?? "") + message }
    }

    public enum Kind: String, Sendable { case value, walks, sorts, hashes }

    let module: String
    let sil: SILModule
    let approved: [String: Kind]
    let demangled: [String: String]

    /// `demangle` reads a batch of symbols the way `swift-demangle --no-sugar` does, in order.
    public init(module: String, sil text: String, approved: [String: Kind], demangle: ([String]) throws -> [String]) rethrows {
        self.module = module
        self.sil = SILModule(text)
        self.approved = approved
        var symbols = Set(sil.functions.keys)
        for function in sil.functions.values {
            for line in function.body {
                guard line.contains("_ref @") || line.contains("global") || line.contains("keypath") else { continue }
                for match in line.matches(of: Self.symbolInstruction) { symbols.insert(String(match.2)) }
                if line.contains("keypath") { for match in line.matches(of: Self.keyPathSymbol) { symbols.insert(String(match.1)) } }
            }
        }
        for reqs in sil.tables.values { symbols.formUnion(reqs.values) }
        let names = symbols.sorted()
        let read = try demangle(names)
        demangled = Dictionary(uniqueKeysWithValues: zip(names, read + Array(repeating: "", count: max(0, names.count - read.count))))
        let demangled = self.demangled
        ownTypes = Self.ownTypes(of: sil) { demangled[$0].flatMap { $0.isEmpty ? nil : $0 } ?? $0 }
    }

    /// What a walk found: its refusals, and every function of the module it walked.
    public struct Walked: Sendable {
        public let refusals: [Refusal]
        public let functions: Set<String>
    }

    /// The refusals for everything the module's functions whose demangled signature `isRoot` accepts can run, with
    /// the standard-library conformances (`==`, `<`, `hash`, iteration) of every type the module declares, since
    /// generic code such as a Set's may run any of them.
    public func walk(from isRoot: (String) -> Bool) -> Walked {
        var walk = Walk(scan: self)
        for symbol in sil.functions.filter({ $0.value.isDefined }).keys.sorted() where isRoot(signature(symbol)) {
            walk.walk(symbol)
        }
        // Generic code such as a Set's may run the standard conformances of any of the module's types that the walked
        // code handles; a type it never names can't reach it. Walk those until no new type turns up.
        var reached: Set<String> = []
        while true {
            let named = ownTypes.subtracting(reached).filter { type in
                walk.walked.contains { symbol in sil.functions[symbol].map { Self.names($0, type) } ?? false }
            }
            if named.isEmpty { break }
            reached.formUnion(named)
            for (conformance, requirements) in sil.tables.sorted(by: { "\($0.key)" < "\($1.key)" })
            where conformance.proto != "Hashable" && named.contains(Self.lastWord(conformance.type)) {
                for witness in requirements.values.sorted() where isStandardWitness(witness) {
                    walk.judge(witness, at: nil, substitutions: "", in: nil)
                }
            }
        }
        for line in sil.cNames {
            walk.refuse(nil, "\(line.prefix { $0 != "\n" }) names a C function; the scan refuses calls by C name")
        }
        return Walked(refusals: walk.refusals, functions: walk.walked)
    }

    /// A function's body without its source locations, scopes and comments: what it does, not where it came from.
    public func body(of symbol: String) -> String? {
        sil.functions[symbol].map { function in
            function.body.map { line in
                line.replacing(/, loc "[^"]*":\d+:\d+/, with: "").replacing(/, scope \d+/, with: "")
                    .replacing(/\s*\/\/.*$/, with: "")
            }.joined(separator: "\n")
        }
    }

    /// The source lines each walked function spans, by file, from its instructions' locations.
    public func sourceLines(of symbols: Set<String>) -> [String: [ClosedRange<Int>]] {
        var spans: [String: [ClosedRange<Int>]] = [:]
        for symbol in symbols.sorted() {
            guard let function = sil.functions[symbol] else { continue }
            var lines: [String: (Int, Int)] = [:]
            for line in function.body {
                for match in line.matches(of: /loc "([^"]+)":(\d+):\d+/) {
                    guard let number = Int(match.2) else { continue }
                    let file = String(match.1)
                    let known = lines[file] ?? (number, number)
                    lines[file] = (min(known.0, number), max(known.1, number))
                }
            }
            for (file, range) in lines { spans[file, default: []].append(range.0...range.1) }
        }
        return spans
    }

    /// Whether a function's SIL names the type (by its last name, as `$Set<M.Model.Member>` or `$Member`).
    private static func names(_ function: SILModule.Function, _ type: String) -> Bool {
        let marks = [".", "$", "<", " "].map { $0 + type }
        return ([Substring(function.head)] + function.body.map { Substring($0) }).contains { line in
            line.contains(type) && marks.contains { line.contains($0) }
        }
    }

    /// Whether a witness implements a standard-library protocol's requirement. Other protocols' requirements run only
    /// when called by name, and the walk judges every such call.
    func isStandardWitness(_ symbol: String) -> Bool {
        signature(symbol).firstMatch(of: /^protocol witness for (?:static )?Swift\./) != nil
    }

    /// A symbol's demangled name, or the symbol when the demangler cannot read it.
    public func name(of symbol: String) -> String { signature(symbol) }

    func signature(_ symbol: String) -> String {
        let text = demangled[symbol] ?? ""
        return text.isEmpty ? symbol : text
    }

    func isSwiftSymbol(_ symbol: String) -> Bool { symbol.hasPrefix("$s") && signature(symbol) != symbol }

    /// Types this module declares, and types whose conformances here are not the standard library's own.
    private(set) var ownTypes: Set<String> = []

    private static func ownTypes(of sil: SILModule, signature: (String) -> String) -> Set<String> {
        var names = Set(sil.declarations.keys)
        for (conformance, requirements) in sil.tables {
            let owner = requirements.values.compactMap { signature($0).firstMatch(of: #/in conformance (.+?) : /#)?.1 }.first
            if let owner, !owner.hasPrefix("Swift.") { names.insert(Self.lastWord(conformance.type)) }
        }
        return names
    }

    static func lastWord(_ type: String) -> String { String(type.split(separator: ".").last ?? Substring(type)) }

    nonisolated(unsafe) static let symbolInstruction =
        /\b(function_ref|dynamic_function_ref|prev_dynamic_function_ref|global_addr|global_value|alloc_global) @([^\s,:]+)/
    nonisolated(unsafe) static let keyPathSymbol = /\b(?:id|getter|setter|indices_equals|indices_hash|external) @([^\s,:)]+)/
}
