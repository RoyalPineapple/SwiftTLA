import Foundation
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
var libraries: [String: [(file: String, source: String)]] = [:]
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
        let module = arguments.removeFirst()
        let path = arguments.removeFirst()
        guard let source = try? String(contentsOfFile: path, encoding: .utf8) else { fail("cannot read \(path)") }
        libraries[module, default: []].append((path, source))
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
let result = Gate.check(sources: target, values: values, copies: copies, libraries: libraries)
for diagnostic in result.diagnostics {
    print(diagnostic)
    refused += 1
}
for model in result.models {
    let source = URL(fileURLWithPath: model.span.file)
    let name = model.name.tla ?? model.name.swift
    if let earlier = seen[name] { fail("two models are named \(name): \(earlier) and \(source.path)") }
    seen[name] = source.path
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
        let target = output.appendingPathComponent(file)
        let current = try? String(contentsOf: target, encoding: .utf8)
        if current == content { continue }
        if checkOnly {
            stale.append(target.path)
        } else {
            do {
                try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
                try content.write(to: target, atomically: true, encoding: .utf8)
                written += 1
            } catch { fail("cannot write \(target.path): \(error)") }
        }
    }
}
if refused > 0 { exit(1) }
if checkOnly {
    for path in stale { print("\(path): error: out of date; run swifttla-export without --check and commit the result") }
    if !stale.isEmpty { exit(1) }
    print("\(seen.count) model(s): exported files are up to date")
} else {
    print("\(seen.count) model(s), \(written) file(s) written to \(output.path)")
}
if let record {
    guard let module else { fail("--record needs --module") }
    let names = result.models.map(\.name.swift).sorted().map { String(reflecting: $0) }.joined(separator: ", ")
    let text = """
        // Written by swifttla-export: every Swift file of this target passed the gate.
        import SwiftTLA
        extension SwiftTLAGateRecord {
            var _record_\(module): [Swift.String] { [\(names)] }
        }

        """
    do { try text.write(to: record, atomically: true, encoding: .utf8) } catch { fail("cannot write \(record.path): \(error)") }
}
