import Crypto
import Foundation
import SwiftTLACheckedModel
import enum SwiftTLACompiler.SwiftBackend
import SwiftTLACompilerSupport
import SwiftTLAExport
import SwiftTLAGateCore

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
// `--record <file> --module <name>` writes a small Swift file when nothing was refused. The build plugin compiles it
// into the target, so the target carries the fact that all of its files went through the gate.
//
// The files are meant to be committed. `--check` writes nothing and fails when a committed file
// differs from what the sources give now, which is what CI runs.

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(2)
}

var arguments = Array(CommandLine.arguments.dropFirst())
var checkOnly = false
var output: URL?
var inputs: [URL] = []
var libraryInputs: [(module: String, file: String)] = []
var values: [String: String] = [:]
var copies: [String: Int] = [:]
var record: URL?
var module: String?
while !arguments.isEmpty {
    let argument = arguments.removeFirst()
    switch argument {
    case "--check": checkOnly = true
    case "--output":
        guard !arguments.isEmpty else { fail("--output needs a folder") }
        output = URL(fileURLWithPath: arguments.removeFirst())
    case "--module":
        guard let name = arguments.first, !name.isEmpty, name.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" })
        else { fail("--module needs the Swift module name") }
        module = arguments.removeFirst()
    case "--record":
        guard !arguments.isEmpty else { fail("--record needs a file") }
        record = URL(fileURLWithPath: arguments.removeFirst())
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

// Do not leave a successful record behind if a later build fails to read, check or export a model.
let recordHeader = "// Written by swifttla-export: every Swift file of this target passed the gate."
if let record {
    guard module != nil else { fail("--record needs --module") }
    if !checkOnly, FileManager.default.fileExists(atPath: record.path) {
        do {
            let previous = try String(contentsOf: record, encoding: .utf8)
            guard previous.hasPrefix(recordHeader) else { fail("will not overwrite \(record.path) with a gate record") }
            try FileManager.default.removeItem(at: record)
        } catch { fail("cannot clear \(record.path): \(error)") }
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
var seen: [String: String] = [:]
let target = sources.map { source -> (file: String, source: String) in
    guard let text = try? String(contentsOf: source, encoding: .utf8) else { fail("cannot read \(source.path)") }
    return (source.path, text)
}
let gaps = module.map { Gate.KnownGaps(sources: target, module: $0) }
for problem in gaps?.problems ?? [] {
    print(problem)
    refused += 1
}
if let gaps, !gaps.models.isEmpty {
    print("warning: \(module ?? ""): \(gaps.models.count) known gap(s) build although no read has judged them")
}
let result = Gate.check(sources: target, values: values, copies: copies, libraries: libraries, unread: gaps?.files ?? [])
for diagnostic in result.diagnostics {
    print(diagnostic)
    refused += 1
}
for warning in result.warnings { print(warning) }
// Independent models can share a formal name, as the fairness variants of a spec do.
// Keep them in separate plugin folders. A refinement needs an unambiguous module beside it.
let groups = Dictionary(grouping: result.declarations) { $0.model.name.tla ?? $0.model.name.swift }
let required = Set(result.models.flatMap { $0.refinements.map { $0.target.name.tla ?? $0.target.name.swift } })
for (model, identity) in result.declarations {
    let source = URL(fileURLWithPath: model.span.file)
    let name = model.name.tla ?? model.name.swift
    let separate = record != nil && groups[name, default: []].count > 1 && !required.contains(name)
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
    let main = [("\(name).tla", exported.tla), ("\(name).cfg", exported.configuration), ("\(name).names.json", exported.names)]
    let searches = exported.reachability.sorted { $0.key < $1.key }.map { ("\(name).reach.\($0.key).cfg", $0.value) }
    for (file, content) in main + searches {
        let target = folder.appendingPathComponent(file)
        let current = try? String(contentsOf: target, encoding: .utf8)
        if current == content { continue }
        if checkOnly {
            stale.append(target.path)
        } else {
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try content.write(to: target, atomically: true, encoding: .utf8)
                written += 1
            } catch { fail("cannot write \(target.path): \(error)") }
        }
    }
}
if refused > 0 { exit(1) }
if let record, let module {
    let names = result.declarations.map(\.record.key).sorted().map { String(reflecting: $0) }.joined(separator: ", ")
    // A client that reopens the sources must compare the exact inputs of this build.
    // Swift requires distinct basenames within each module, including imported libraries.
    var digests: [String: String] = [:]
    for (owner, files) in [(module, target)] + libraries.map({ ($0.key, $0.value) }) {
        for (file, source) in files {
            let key = owner + "/" + URL(fileURLWithPath: file).lastPathComponent
            guard digests[key] == nil else { fail("duplicate Swift source \(key)") }
            digests[key] = SHA256.hash(data: Data(source.utf8)).map { String(format: "%02x", $0) }.joined()
        }
    }
    let inputs = digests.sorted { $0.key < $1.key }.map { "\(String(reflecting: $0.key)): \(String(reflecting: $0.value))" }
        .joined(separator: ", ")
    // What each model proved about swapping its values, for a macro that read the model without the rest of the module.
    let symmetries = result.declarations.sorted { $0.record.key < $1.record.key }.map { model, record in
        "\(String(reflecting: record.key)): " + symmetryRecord(model)
    }.joined(separator: ",\n        ")
    // Each model the gate accepted. A model the macro could not read alone names its own, so a target without the
    // plugin cannot build it.
    let judged = Set(result.declarations.map(\.record.name) + result.memberRecords.map(\.name)).sorted().map {
        "nonisolated static var \(Gate.Record.judgedName(module: module, model: $0)): Swift.Bool { true }"
    }.joined(separator: "\n    ")
    let templates = Set(result.templateRecords.map(\.name)).sorted().map {
        "nonisolated static var \(Gate.Record.templateName(module: module, model: $0)): Swift.Bool { true }"
    }.joined(separator: "\n    ")
    // A concrete payload or owned receiver is judged by the client target.
    let machines: String
    do {
        machines = try SwiftBackend.machineBindings(result)
    } catch {
        fail("cannot bind the checked model in \(module): \(error)")
    }
    let bindings = result.bindings.sorted { $0.alias.key < $1.alias.key }
        .map { $0.source(in: module) }.joined(separator: "\n")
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
        \(recordHeader)
        import SwiftTLA
        extension SwiftTLAGateRecord {
            \([judged, templates].filter { !$0.isEmpty }.joined(separator: "\n    "))
            \(result.demandDeclarations(module: module))
            \(result.settingDeclarations(module: module))
            \(result.enabledDeclarations(module: module))
            nonisolated var _record_\(module): [Swift.String] { [\(names)] }
            nonisolated var _symmetry_\(module): [Swift.String: SwiftTLA.ValueSymmetryRecord] {
                [\(symmetries.isEmpty ? ":" : symmetries)]
            }
            package nonisolated var _inputs_\(module): [Swift.String: Swift.String] { [\(inputs.isEmpty ? ":" : inputs)] }
        }

        """ + result.publicationDeclarations() + (bindings.isEmpty ? "" : bindings + "\n") + values.joined()
            + (machines.isEmpty ? "" : "\n" + machines + "\n")
    if checkOnly {
        if (try? String(contentsOf: record, encoding: .utf8)) != text { stale.append(record.path) }
    } else {
        do { try text.write(to: record, atomically: true, encoding: .utf8) } catch { fail("cannot write \(record.path): \(error)") }
    }
}
if checkOnly {
    for path in stale { print("\(path): error: out of date; run swifttla-export without --check and commit the result") }
    if !stale.isEmpty { exit(1) }
    print("\(seen.count) model(s): exported files are up to date")
} else {
    print("\(seen.count) model(s), \(written) file(s) written to \(output.path)")
}

/// A model's `Model.valueSymmetries` as Swift source: claims by Swift name, settings by formal name.
func symmetryRecord(_ model: Model) -> String {
    func list<T>(_ values: some Sequence<T>, _ text: (T) -> String) -> String { values.map(text).joined(separator: ", ") }
    let enums = model.valueSymmetries.map { symmetry in
        let cases = list(symmetry.type.cases) { ".\($0.isModelValue ? "constant" : "string")(\(String(reflecting: $0.text)))" }
        let claims = symmetry.claims.map { key, cases -> (String, [Int]) in
            let name = switch key {
            case .claim(let index): model.claims[index].name
            case .temporal(let index): model.temporals[index].name
            }
            return (name.unescapedSwift, cases.sorted())
        }.sorted { $0.0 < $1.0 }
        let claimText = claims.isEmpty ? ":" : list(claims) { "\(String(reflecting: $0.0)): [\(list($0.1, String.init))]" }
        let settings = list(symmetry.settings) { String(reflecting: model.settings[$0].name.tla ?? model.settings[$0].name.unescapedSwift) }
        return ".init(cases: [\(cases)], fixed: [\(list(symmetry.fixed.sorted(), String.init))], claims: [\(claimText)], "
            + "choosesAmong: \(symmetry.choosesAmong), isSymmetric: \(symmetry.isSymmetric), settings: [\(settings)])"
    }
    let texts = model.valueTexts.map { "[\(list($0.sorted()) { String(reflecting: $0) })]" } ?? "nil"
    return ".init(enums: [\(enums.joined(separator: ", "))], texts: \(texts))"
}
