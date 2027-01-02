import Crypto
import Foundation
import SwiftTLACheckedModel
import enum SwiftTLACompiler.ModelSourceCompiler
import enum SwiftTLACompiler.SwiftBackend
import SwiftTLACompilerSupport
import SwiftTLAExport
import SwiftTLAFormalStrings
import SwiftTLAGateCore
import SwiftTLAModelExpansion

// Reads Swift files, and for every `@TLAModel` writes `<Name>.tla`, `<Name>.cfg` and `<Name>.names.json`, the Swift
// name behind each TLA+ variable and action.
//
//     swifttla-export --output Exported Sources/MyModels
//     swifttla-export --check --output Exported Sources/MyModels
//     swifttla-export --set size=3 --set "members=[.a, .b]" --output Exported Sources/MyModels
//
// `--set name=value` gives the model's `let name` its value for the exported configuration. `--copies name=count` bounds a
// property that holds copies of a member, as `#check(..., copies: [\.name: count])` does.
// This way of passing values is provisional.
//
// `--emit-swift <file> --module <name>` emits the bound operations and reduction
// plans consumed by authored values. Comparison targets also request the checked IR.
//
// The files are meant to be committed. `--check` writes nothing and fails when a committed file
// differs from what the sources give now, which is what CI runs.

func digest(_ data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
}

var staging: URL?

@MainActor func fail(_ message: String, status: Int32 = 2) -> Never {
    if let staging { try? FileManager.default.removeItem(at: staging) }
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(status)
}

var arguments = Array(CommandLine.arguments.dropFirst())
var checkOnly = false
var replaceTarget = false
var output: URL?
var inputs: [URL] = []
var libraryInputs: [(module: String, file: String)] = []
var values: [String: String] = [:]
var copies: [String: Int] = [:]
var bindings: URL?
var comparisonRoot: URL?
var module: String?
/// The public header folders of the C modules the target's dependencies bring, for `#check`'s purity scan.
var cIncludes: [String] = []
while !arguments.isEmpty {
    let argument = arguments.removeFirst()
    switch argument {
    case "--replace-target": replaceTarget = true
    case "--check": checkOnly = true
    case "--output":
        guard !arguments.isEmpty else { fail("--output needs a folder") }
        output = URL(fileURLWithPath: arguments.removeFirst())
    case "--module":
        guard let name = arguments.first, !name.isEmpty, name.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" })
        else { fail("--module needs the Swift module name") }
        module = arguments.removeFirst()
    case "--emit-swift":
        guard !arguments.isEmpty else { fail("--emit-swift needs a file") }
        bindings = URL(fileURLWithPath: arguments.removeFirst())
    case "--comparison-root":
        guard !arguments.isEmpty else { fail("--comparison-root needs the consuming project directory") }
        comparisonRoot = URL(fileURLWithPath: arguments.removeFirst(), isDirectory: true)
    case "--c-include":
        guard !arguments.isEmpty else { fail("--c-include needs a folder") }
        cIncludes.append(arguments.removeFirst())
    case "--library-source":
        guard arguments.count >= 2 else { fail("--library-source needs a module and a Swift file") }
        libraryInputs.append((arguments.removeFirst(), arguments.removeFirst()))
    case "--set":
        guard !arguments.isEmpty, let equals = arguments[0].firstIndex(of: "=") else { fail("--set needs name=value") }
        let pair = arguments.removeFirst()
        values[String(pair[..<equals])] = String(pair[pair.index(after: equals)...])
    case "--copies":
        // `--copies lights=3`, as `#check(..., copies: [\.lights: 3])`.
        guard !arguments.isEmpty, let equals = arguments[0].firstIndex(of: "="),
            let size = Int(arguments[0][arguments[0].index(after: equals)...]), size >= 0 else { fail("--copies needs name=count") }
        let pair = arguments.removeFirst()
        copies[String(pair[..<equals])] = size
    default: inputs.append(URL(fileURLWithPath: argument))
    }
}
guard let output, !inputs.isEmpty else { fail("usage: swifttla-export [--check] --output <folder> <file or folder>...") }

// A failed build must never leave the old operation implementations in place.
let header = "// Generated SwiftTLA operation bindings."
if comparisonRoot != nil && bindings == nil { fail("--comparison-root needs --emit-swift") }
if let bindings {
    guard module != nil else { fail("--emit-swift needs --module") }
    if !checkOnly, FileManager.default.fileExists(atPath: bindings.path) {
        do {
            let previous = try String(contentsOf: bindings, encoding: .utf8)
            guard previous.hasPrefix(header) else { fail("will not overwrite \(bindings.path) with Swift bindings") }
            try FileManager.default.removeItem(at: bindings)
        } catch { fail("cannot clear \(bindings.path): \(error)") }
    }
}

// Only Gate owns a whole output folder. Ordinary CLI exports can share a
// directory with project files and must never prune it.
if replaceTarget {
    guard let bindings, output.lastPathComponent == "Exported",
          output.standardizedFileURL.deletingLastPathComponent().path == bindings.standardizedFileURL.deletingLastPathComponent().path,
          bindings.lastPathComponent.hasPrefix("SwiftTLABindings"), bindings.pathExtension == "swift"
    else { fail("--replace-target requires the plugin's private Exported folder beside its bindings") }
    if !checkOnly {
        let scratch = output.deletingLastPathComponent().appendingPathComponent(".Exported-\(UUID().uuidString)")
        do {
            if FileManager.default.fileExists(atPath: output.path) {
                try FileManager.default.removeItem(at: output)
            }
            try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
            staging = scratch
        } catch { fail("cannot stage \(output.path): \(error)") }
    }
}

var libraries: [String: [(file: String, source: String)]] = [:]
for (module, path) in libraryInputs {
    guard let source = try? String(contentsOfFile: path, encoding: .utf8) else { fail("cannot read \(path)") }
    libraries[module, default: []].append((path, source))
}
var sources: [URL] = []
for input in inputs {
    var isDirectory: ObjCBool = false
    guard FileManager.default.fileExists(atPath: input.path, isDirectory: &isDirectory) else { fail("\(input.path) does not exist") }
    if isDirectory.boolValue {
        let found = FileManager.default.enumerator(at: input, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? []
        sources += found.filter { $0.pathExtension == "swift" }
    } else {
        sources.append(input)
    }
}
// A fixed order, so two runs print and write the same.
sources.sort { $0.path < $1.path }

var refused = 0
var stale: [String] = []
var written = 0
var expected = Set<String>()
var outputs: [String: [String: String]] = [:]

@MainActor func emit(_ data: Data, at file: URL) -> String {
    let base = output.standardizedFileURL.pathComponents
    let parts = file.standardizedFileURL.pathComponents
    guard parts.starts(with: base), parts.count > base.count else { fail("invalid export path \(file.path)") }
    let name = parts.dropFirst(base.count).joined(separator: "/")
    guard expected.insert(name).inserted else { fail("duplicate output \(name)") }
    let destination = staging?.appendingPathComponent(name) ?? file
    if staging == nil, (try? Data(contentsOf: file)) == data { return name }
    if checkOnly {
        stale.append(file.path)
    } else {
        do {
            try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: destination, options: .atomic)
            written += 1
        } catch { fail("cannot write \(destination.path): \(error)") }
    }
    return name
}

var seen: [String: String] = [:]
let target = sources.map { source -> (file: String, source: String) in
    guard let text = try? String(contentsOf: source, encoding: .utf8) else { fail("cannot read \(source.path)") }
    return (source.path, text)
}
let result = Gate.check(sources: target, values: values, copies: copies, libraries: libraries,
                        attachedImports: ModelSourceCompiler.standardImports)
for diagnostic in result.diagnostics {
    print(diagnostic)
    refused += 1
}
for warning in result.warnings { print(warning) }
// `--set` names come from the command line, so check them against the settings the models declare: a misspelled name
// would otherwise export the default without a word.
if refused == 0 {
    let declared = Set(result.models.flatMap { $0.settings.map(\.name.swift) })
    for name in values.keys.sorted() where !declared.contains(name) {
        print("error: --set \(name): no model declares a setting `let \(name)`")
        refused += 1
    }
}
// Independent models can share a formal name, as the fairness variants of a spec do.
// Keep them in separate plugin folders. A refinement needs an unambiguous module beside it.
let groups = Dictionary(grouping: result.declarations) { $0.model.name.tla ?? $0.model.name.swift }
let required = Set(result.models.flatMap { $0.refinements.map { $0.target.name.tla ?? $0.target.name.swift } })
var resultsModules: [String: (path: String, actions: [String], methods: [String])] = [:]
for (model, identity) in result.declarations {
    let source = URL(fileURLWithPath: model.span.file)
    let name = model.name.tla ?? model.name.swift
    let separate = bindings != nil && groups[name, default: []].count > 1 && !required.contains(name)
    let folder = separate ? output.appendingPathComponent(source.lastPathComponent).appendingPathComponent(identity.name) : output
    let path = folder.appendingPathComponent(name).path
    if let earlier = seen[path] { fail("two models are named \(name): \(earlier) and \(source.path)") }
    seen[path] = source.path
    // A model whose action takes what its holder sends is written out inside its holder only.
    if model.checkedOnlyInHolder { continue }
    let exported: ExportedModule
    do { exported = try model.exported() } catch {
        // The gate accepted what the export cannot write: a defect in this tool.
        print("\(source.path): error: \(name) cannot be written yet: \(error.description)")
        refused += 1
        continue
    }
    var main = [("\(name).tla", exported.tla), ("\(name).cfg", exported.configuration), ("\(name).names.json", exported.names)]
    if let results = exported.results {
        let file = "\(UntranslatedResults.module(of: name)).tla"
        main.append((file, results))
        // `#check` fills the table in beside the module that reads it.
        resultsModules[identity.key] = (folder.appendingPathComponent(file).standardizedFileURL.path, exported.untranslatedActions,
                                        exported.untranslatedMethods)
    }
    let searches = exported.reachability.sorted { $0.key < $1.key }.map { ("\(name).reach.\($0.key).cfg", $0.value) }
    for (file, content) in main + searches {
        let data = Data(content.utf8)
        let path = emit(data, at: folder.appendingPathComponent(file))
        if comparisonRoot != nil { outputs[identity.key, default: [:]][path] = digest(data) }
    }
}
if refused > 0 { fail("target export refused", status: 1) }
if let bindings, let module {
    let owners = result.memberRecords
    guard Set(owners.map(\.key)).count == owners.count else { fail("duplicate owner in \(module)") }
    let models = Dictionary(uniqueKeysWithValues: result.declarations.map { ($0.record.key, $0.model) })
    var comparisons: [String: String] = [:]
    if let comparisonRoot {
        // Use the workspace selected by the build tool. It may be outside the
        // checkout. The consumer resolves only the relative name supplied by this build.
        let root = comparisonRoot.standardizedFileURL.pathComponents
        let folder = output.standardizedFileURL.pathComponents
        let common = zip(root, folder).prefix { $0 == $1 }.count
        let relative = Array(repeating: "..", count: root.count - common) + folder.dropFirst(common)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        var inputs: [String: String] = [:]
        for (owner, files) in [(module, target)] + libraries.map({ ($0.key, $0.value) }) {
            for (file, source) in files {
                let key = owner + "/" + URL(fileURLWithPath: file).lastPathComponent
                guard inputs[key] == nil else { fail("duplicate Swift source \(key)") }
                inputs[key] = digest(Data(source.utf8))
            }
        }
        let fingerprint = digest(try encoder.encode(inputs))
        for (model, owner) in result.declarations where owner.canNameMachine {
            var files = outputs[owner.key] ?? [:]
            var pending = model.refinements.map(\.target)
            while let dependency = pending.popLast() {
                let name = dependency.name.tla ?? dependency.name.swift
                let file = name + ".tla"
                if files[file] != nil { continue }
                guard let group = groups[name], group.count == 1, let info = group.first,
                      let checksum = outputs[info.record.key]?[file] else { fail("missing refinement module \(name)") }
                files[file] = checksum
                pending += dependency.refinements.map(\.target)
            }
            let artifact = ComparisonArtifact(declaration: owner.name, digest: owner.digest, inputs: fingerprint,
                outputs: files, model: model)
            let data = try encoder.encode(artifact)
            let path = output.appendingPathComponent("\(owner.name).checked.json")
            _ = emit(data, at: path)
            let name = (relative + [path.lastPathComponent]).joined(separator: "/")
            comparisons[owner.key] = ", comparison: (\(String(reflecting: name)), \(String(reflecting: digest(data))))"
        }
    }
    let reductions = owners.sorted { $0.key < $1.key }.map { owner in
        let symmetry = models[owner.key].map(Gate.symmetrySource) ?? "nil"
        let comparison = comparisons[owner.key] ?? ""
        let results = resultsModules[owner.key].map { entry in
            let methods = entry.methods.map { "\(owner.name).\($0)" }
            let sources = (sources + [bindings]).map(\.standardizedFileURL.path)
            return ", untranslated: .init(results: \(String(reflecting: entry.path)), actions: \(entry.actions), methods: \(methods), "
                + "module: \(String(reflecting: module)), sources: \(sources), includes: \(cIncludes))"
        } ?? ""
        return """
            nonisolated static func resolving(_ signature: \(owner.signature(module: module, parameter: true))) -> Self {
                Self(name: \(String(reflecting: owner.name)), digest: \(String(reflecting: owner.digest)), \
                     symmetry: \(symmetry)\(comparison)\(results))
            }
            """
    }.joined(separator: "\n")
    let imported: String
    do {
        imported = try MacroExpansionHost.importedMembers(result.importedModels, module: module,
                                                          libraries: result.importedFiles, siblings: result.siblingFiles)
    } catch { fail("cannot bind imported declarations in \(module): \(error)") }
    let keyed = result.declarations.compactMap { model, owner -> String? in
        guard !model.keyParameters.isEmpty, owner.canExtend else { return nil }
        return """
            extension \(owner.name) {
                @_documentation(visibility: internal)
                \(owner.witnessAccess)static var _swiftTLAReduction: SwiftTLA._ModelReduction<Self> {
                    guard let checked = Self._boundReduction else {
                        return .init(name: \(String(reflecting: owner.name)), digest: \(String(reflecting: owner.digest)), symmetry: nil)
                    }
                    return checked
                }
            }
            """
    }.joined(separator: "\n")
    // A concrete payload or owned receiver is judged by the client target.
    let machines: String
    do {
        machines = try SwiftBackend.machineBindings(result, clientModule: module)
    } catch {
        fail("cannot bind the checked model in \(module): \(error)")
    }
    let imports = Set(result.bindings.map(\.dependencyImport)).sorted().joined(separator: "\n")
    let values = result.storedFamilies.map { type, family, access in
        let shape = family.shape
        let cases = shape.cases.map { item in
            VariantValueMembers.Element(name: item.name, tag: item.text,
                labels: item.tuplePayload ? [] : item.fields.map(\.name), count: item.fields.count)
        }
        // The output queue uses a private envelope. A stored .Output
        // inside a publication uses the same case layout as a value enum.
        let tag = shape.tagged ? shape.tagField ?? VariantValueMembers.defaultTag : nil
        return VariantValueMembers.storedValue(type: type, elements: cases, tagField: tag,
            needsHash: family.needsHash, access: access)
    }
    let text = """
        \(header)
        import SwiftTLA
        \(imports)
        \(imported)
        \(keyed)
        \(result.demandDeclarations(module: module))
        \(result.settingDeclarations(module: module))
        \(result.enabledDeclarations(module: module))
        extension SwiftTLA._ModelReduction {
            \(reductions)
        }

        """ + result.publicationDeclarations() + values.joined()
            + (machines.isEmpty ? "" : "\n" + machines + "\n")
    if checkOnly {
        if (try? String(contentsOf: bindings, encoding: .utf8)) != text { stale.append(bindings.path) }
    } else {
        do {
            if let staging { try FileManager.default.moveItem(at: staging, to: output) }
            try text.write(to: bindings, atomically: true, encoding: .utf8)
        } catch {
            if staging != nil { try? FileManager.default.removeItem(at: output) }
            fail("cannot publish \(bindings.path): \(error)")
        }
    }
}
if checkOnly {
    if replaceTarget, FileManager.default.fileExists(atPath: output.path) {
        for name in try FileManager.default.subpathsOfDirectory(atPath: output.path) where !expected.contains(name) {
            let item = output.appendingPathComponent(name)
            if try item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory != true { stale.append(item.path) }
        }
    }
    for path in stale { print("\(path): error: out of date; run swifttla-export without --check and commit the result") }
    if !stale.isEmpty { exit(1) }
    print("\(seen.count) model(s): exported files are up to date")
} else {
    print("\(seen.count) model(s), \(written) file(s) written to \(output.path)")
}
