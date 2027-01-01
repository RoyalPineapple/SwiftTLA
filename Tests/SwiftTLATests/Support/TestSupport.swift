import SwiftTLACompilerSupport
@testable import SwiftTLACompiler
import Foundation
import SwiftBasicFormat
import SwiftSyntax
@testable import SwiftTLA

func generatedMemberSource(for compilation: MacroCompilation) throws -> String {
    try AuthoredSwiftSource.withCompilerStack {
        try SwiftBackend.members(for: compilation).map { $0.formatted().description }.joined(separator: "\n")
    }
}

private let externalPackageBuildLock = NSLock()

func packageRoot() -> URL {
    var directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    while !FileManager.default.fileExists(atPath: directory.appendingPathComponent("Package.swift").path) {
        directory.deleteLastPathComponent()
    }
    return directory
}

private let testSourceRoot = packageRoot().appendingPathComponent("Tests/SwiftTLATests")

/// This test target's sources, which sit in one folder per compiler phase.
private let testSourceFiles: [String: URL] = {
    let root = testSourceRoot
    var files: [String: URL] = [:]
    let walk = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)
    while let file = walk?.nextObject() as? URL {
        guard file.pathExtension == "swift" else { continue }
        precondition(files.updateValue(file, forKey: file.lastPathComponent) == nil, "two test sources named \(file.lastPathComponent)")
    }
    return files
}()

/// The test source file named `name`, whichever phase folder holds it.
/// A relative path, such as `../../Sources/...`, is read from the test target's root.
func testSourceFile(_ name: String) -> URL {
    if name.contains("/") { return testSourceRoot.appendingPathComponent(name).standardizedFileURL }
    guard let file = testSourceFiles[name] else { preconditionFailure("no test source named \(name)") }
    return file
}

func withSerializedExternalPackageBuild<Value>(_ body: () throws -> Value) rethrows -> Value {
    externalPackageBuildLock.lock()
    defer { externalPackageBuildLock.unlock() }
    return try body()
}

/// The products of the external consumer package that need the strict settings its manifest gives them.
private let strictExternalConsumers: Set<String> = ["GeneratedTypedSurface", "InvalidEffectSessionTransfer"]

/// Compiles one product of the external consumer package against this test run's own build of SwiftTLA.
/// The clean build of that package from outside, through SwiftPM, runs once in CI's portable job.
private func compileExternalConsumer(_ product: String, run: Bool, arguments: [String] = []) throws -> (status: Int32, output: String) {
    let directory = externalConsumerPackage.appendingPathComponent("Sources/\(product)")
    var inputs = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        .filter { $0.pathExtension == "swift" }.sorted { $0.path < $1.path }
    // A target the package builds with the gate plugin goes through the gate, as it does in a client's package; the
    // others are built without it, as the package builds them.
    var gate: (bindings: URL?, refusals: String) = (nil, "")
    let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("external-consumer-gate-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: scratch) }
    if try externalConsumerGatedTargets().contains(product) {
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: false)
        gate = try generatedBindings(for: inputs, module: product, in: scratch)
        if let bindings = gate.bindings { inputs.append(bindings) }
    }
    let compiled = try compileAgainstTestProducts(
        // Each product is top-level code, as SwiftPM compiles an executable target without `@main`.
        inputs: inputs, moduleName: product, parseAsLibrary: false,
        strict: strictExternalConsumers.contains(product),
        packageInternal: false, run: run, arguments: arguments)
    return withRefusals(gate.refusals, compiled)
}

/// A failed build shows the gate plugin's refusals first, as a package's build does, ahead of the compiler's
/// follow-on errors. A build that compiles keeps its own output: some clients here compile macro-expanded source,
/// which no package hands the gate, and the gate's view of it is not what the test asks.
private func withRefusals(_ refusals: String, _ compiled: (status: Int32, output: String)) -> (status: Int32, output: String) {
    compiled.status == 0 ? compiled : (compiled.status, refusals + compiled.output)
}

/// The targets of the external consumer package that name the SwiftTLAGate plugin in its manifest.
private func externalConsumerGatedTargets() throws -> Set<String> {
    let manifest = try String(contentsOf: externalConsumerPackage.appendingPathComponent("Package.swift"), encoding: .utf8)
    // Each target declaration runs from its `name:` to the next target's.
    let declarations = manifest.components(separatedBy: "Target(").dropFirst()
    return Set(declarations.compactMap { declaration -> String? in
        guard declaration.contains("SwiftTLAGate"), let start = declaration.range(of: "name: \""),
              let end = declaration[start.upperBound...].firstIndex(of: "\"") else { return nil }
        return String(declaration[start.upperBound..<end])
    })
}

func buildExternalConsumer(_ product: String) throws -> (status: Int32, output: String) {
    try compileExternalConsumer(product, run: false)
}

func runExternalConsumer(_ product: String, arguments: [String] = []) throws -> (status: Int32, output: String) {
    try compileExternalConsumer(product, run: true, arguments: arguments)
}

#if os(macOS)
private final class ExternalConsumerBundleAnchor: NSObject {}
#endif

private var externalConsumerProducts: URL {
    #if os(macOS)
    Bundle(for: ExternalConsumerBundleAnchor.self).bundleURL.deletingLastPathComponent()
    #else
    URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath().deletingLastPathComponent()
    #endif
}

private func macroPlugin(named name: String) throws -> URL {
    let products = externalConsumerProducts
    guard let executable = [name, name + "-tool"].map({ products.appendingPathComponent($0) })
        .first(where: { FileManager.default.isExecutableFile(atPath: $0.path) }) else { throw CocoaError(.fileNoSuchFile) }
    return executable
}

func runMacroPlugin(_ name: String, message: Data) throws -> (status: Int32, output: String) {
    let header = withUnsafeBytes(of: UInt64(message.count).littleEndian) { Data($0) }
    return try runExternalConsumerProcess([macroPlugin(named: name).path], input: header + message)
}

func runExternalGeneratedConsumer(_ source: String, packageInternal: Bool = false) throws -> (status: Int32, output: String) {
    try runExternalGeneratedConsumer(files: [("GeneratedConsumer.swift", source)], packageInternal: packageInternal)
}

struct ExternalConsumerBuildMeasurement {
    let wallTime: Duration
    let executableBytes: Int
    let maximumResidentBytes: UInt64?
}

/// Opt-in measurements of an isolated external client. Ordinary clients keep their existing compiler flags.
struct ExternalConsumerBenchmark {
    let optimized: Bool
    let executableOutput: URL?
    let silOutput: URL?
    var linksSwiftTLA = true
    var loadsModelPlugins = true
    var linkMapOutput: URL?
}

/// Source shared by the standalone timing clients. The process reads its input before timing.
let externalBenchmarkInput = #"""
import Foundation

func benchmarkSeed() -> Int {
    let value = ProcessInfo.processInfo.environment["SWIFTTLA_MEASUREMENT_SEED"] ?? "37"
    guard let seed = Int(value), (0...255).contains(seed) else {
        preconditionFailure("SWIFTTLA_MEASUREMENT_SEED must be an integer from 0 to 255")
    }
    return seed
}
"""#

/// Compiles the files as one module, in the given order. The driver type-checks each file in its own job,
/// so a declaration from one file is first seen from inside another.
func runExternalGeneratedConsumer(files: [(name: String, source: String)], packageInternal: Bool = false,
                                  run: Bool = true,
                                  benchmark: ExternalConsumerBenchmark? = nil,
                                  recordBuild: ((ExternalConsumerBuildMeasurement) -> Void)? = nil) throws -> (status: Int32, output: String) {
    if (recordBuild != nil || benchmark != nil), externalConsumerScratch == nil {
        throw CocoaError(.featureUnsupported, userInfo: [NSLocalizedDescriptionKey: "Measure through scripts/local-validation.sh."])
    }
    let fm = FileManager.default
    let directory = (externalConsumerScratch ?? fm.temporaryDirectory)
        .appendingPathComponent("generated-consumer-source-\(UUID().uuidString)")
    try fm.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? fm.removeItem(at: directory) }
    var inputs = try files.map { file in
        let input = directory.appendingPathComponent(file.name)
        try file.source.write(to: input, atomically: true, encoding: .utf8)
        return input
    }
    var refusals = ""
    // Only a target with a model runs the gate plugin; plain Swift beside the tests builds as Swift alone.
    if benchmark?.linksSwiftTLA != false, files.contains(where: { $0.source.contains("@TLAModel") }) {
        let gate = try generatedBindings(for: inputs, module: "GeneratedConsumer", in: directory)
        if let bindings = gate.bindings { inputs.append(bindings) }
        refusals = gate.refusals
    }
    let compiled = try compileAgainstTestProducts(
        inputs: inputs, moduleName: "GeneratedConsumer", parseAsLibrary: true, strict: true,
        packageInternal: packageInternal, run: run,
        benchmark: benchmark, recordBuild: recordBuild)
    return withRefusals(refusals, compiled)
}

/// The bindings the gate plugin compiles into a target, written by `swifttla-export` as the plugin runs it: a client
/// built here goes through the gate as a package's target does. When the gate refuses the sources there are no
/// bindings, and `refusals` is what the gate said, which a package's build shows; the compile then shows the macro's
/// own diagnostics after it.
private func generatedBindings(
    for inputs: [URL], module: String, in directory: URL
) throws -> (bindings: URL?, refusals: String) {
    let bindings = directory.appendingPathComponent("SwiftTLABindings.swift")
    let run = try runGate(on: inputs, module: module, bindings: bindings, in: directory)
    guard run.status == 0, FileManager.default.fileExists(atPath: bindings.path) else { return (nil, run.output) }
    return (bindings, "")
}

/// `swifttla-export` on `inputs`, as the gate plugin runs it on a target, writing the target's operation bindings.
private func runGate(
    on inputs: [URL], module: String, bindings: URL, in directory: URL, arguments: [String] = []
) throws -> (status: Int32, output: String) {
    let products = externalConsumerProducts
    let exporter = products.appendingPathComponent("swifttla-export")
    guard FileManager.default.isExecutableFile(atPath: exporter.path) else { throw CocoaError(.fileNoSuchFile) }
    let exported = directory.appendingPathComponent("Exported")
    return try runExternalConsumerProcess([exporter.path, "--output", exported.path, "--emit-swift", bindings.path,
                                           "--module", module] + arguments + inputs.map(\.path))
}

/// What the gate says of a client's target made of `files`, and the Swift it writes for it, as the gate plugin runs it.
func gateBindings(
    files: [(name: String, source: String)], module: String = "GeneratedConsumer", arguments: [String] = []
) throws -> (status: Int32, output: String, bindings: String) {
    let fm = FileManager.default
    let directory = fm.temporaryDirectory.appendingPathComponent("generated-consumer-gate-\(UUID().uuidString)")
    try fm.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? fm.removeItem(at: directory) }
    let inputs = try files.map { file in
        let input = directory.appendingPathComponent(file.name)
        try file.source.write(to: input, atomically: true, encoding: .utf8)
        return input
    }
    let bindings = directory.appendingPathComponent("SwiftTLABindings.swift")
    let run = try runGate(on: inputs, module: module, bindings: bindings, in: directory, arguments: arguments)
    return (run.status, run.output, (try? String(contentsOf: bindings, encoding: .utf8)) ?? "")
}

/// What the gate says of a client's files, as a package with the gate plugin would show it when it builds: the
/// refusals, each at its authored line, with `status` 0 only when the gate accepts every model. `arguments` go to
/// `swifttla-export` before the files, such as `--set name=value`.
func runGateOnly(files: [(name: String, source: String)], arguments: [String] = []) throws -> (status: Int32, output: String) {
    let run = try gateBindings(files: files, arguments: arguments)
    return (run.status, run.output)
}

private func compileAgainstTestProducts(
    inputs: [URL], moduleName: String, parseAsLibrary: Bool, strict: Bool,
    packageInternal: Bool, run: Bool,
    arguments: [String] = [],
    benchmark: ExternalConsumerBenchmark? = nil,
    recordBuild: ((ExternalConsumerBuildMeasurement) -> Void)? = nil
) throws -> (status: Int32, output: String) {
    try withSerializedExternalPackageBuild {
        let fm = FileManager.default
        let products = externalConsumerProducts
        let classicModules = products.appendingPathComponent("Modules")
        let modules = fm.fileExists(atPath: classicModules.path) ? classicModules : products
        let linksSwiftTLA = benchmark?.linksSwiftTLA != false
        let names = linksSwiftTLA ? ["SwiftTLAMacros", "SwiftTLADeclarations", "SwiftTLAStandardLibraries", "SwiftTLA",
                     "SwiftTLAFormalStrings", "TLAPlusSyntaxBuilder", "TLAPlusParserDiagnostics",
                     "TLAPlusBasicFormat", "TLAPlusDiagnostics",
                     "TLAPlusParser", "TLAPlusSyntax", "Crypto"] : []
        #if os(Linux)
        let objectModules = linksSwiftTLA ? names + ["CryptoBoringWrapper"] : []
        #else
        let objectModules = names
        #endif
        let plugins = linksSwiftTLA && benchmark?.loadsModelPlugins != false
            ? ["SwiftTLADeclarationPlugin", "SwiftTLAModelPlugin"] : []
        let swiftLinkInputs = try objectModules.flatMap {
            try externalConsumerObjects($0, products: products, usesSwift: true)
        }
        let pluginArguments = try plugins.flatMap { name in
            let executable = try macroPlugin(named: name)
            return ["-load-plugin-executable", executable.path + "#" + name]
        }
        let directory = (externalConsumerScratch ?? fm.temporaryDirectory)
            .appendingPathComponent("generated-consumer-\(UUID().uuidString)")
        try fm.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: directory) }
        let executable = directory.appendingPathComponent("observer")
        let linkMap = directory.appendingPathComponent("observer.linkmap")
        var driver = [ProcessInfo.processInfo.environment["SWIFT_EXEC"] ?? "swiftc"]
        #if os(macOS)
        #if arch(arm64)
        driver += ["-target", "arm64-apple-macos14.0"]
        #else
        driver += ["-target", "x86_64-apple-macos14.0"]
        #endif
        #endif
        #if os(Linux)
        var linkInputs = swiftLinkInputs
        let productContainer = products.deletingLastPathComponent()
        let buildRoot = productContainer.lastPathComponent == "Products"
            ? productContainer.deletingLastPathComponent().deletingLastPathComponent()
            : productContainer.deletingLastPathComponent()
        let checkout = buildRoot.appendingPathComponent("checkouts/swift-crypto/Sources")
        let cryptoTargets = linksSwiftTLA ? ["CCryptoBoringSSLShims", "CCryptoBoringSSL"] : []
        for target in cryptoTargets {
            linkInputs += try externalConsumerObjects(target, products: products, usesSwift: false)
            let headers = checkout.appendingPathComponent("\(target)/include")
            let moduleMap = headers.appendingPathComponent("module.modulemap")
            driver += ["-Xcc", "-I\(headers.path)", "-Xcc", "-fmodule-map-file=\(moduleMap.path)"]
        }
        var linkerFlags = linksSwiftTLA ? ["-lstdc++"] : []
        #else
        var linkInputs = swiftLinkInputs
        var linkerFlags: [String] = []
        #endif
        // TLAPlusSyntax ships its C shim as checkout headers plus one object.
        let shims = (linksSwiftTLA ? [("TLAPlusSyntax", "_TLAPlusSyntaxCShims")] : [])
        for (package, target) in shims {
            var directory = products
            let headers = "checkouts/\(package)/Sources/\(target)/include"
            while !fm.fileExists(atPath: directory.appendingPathComponent(headers + "/module.modulemap").path) {
                let parent = directory.deletingLastPathComponent()
                guard parent.path != directory.path else { throw CocoaError(.fileNoSuchFile) }
                directory = parent
            }
            driver += ["-I", directory.appendingPathComponent(headers).path]
            linkInputs += try externalConsumerObjects(target, products: products, usesSwift: false)
        }
        // SwiftPM derives the package-access identifier from the checkout identity.
        if packageInternal {
            let name = packageRoot().lastPathComponent.lowercased().map { $0.isLetter || $0.isNumber ? $0 : "_" }
            driver += ["-package-name", String(name)]
        } else {
            driver += ["-package-name", "ExternalConsumer"]
        }
        if parseAsLibrary { driver += ["-parse-as-library"] }
        if strict { driver += ["-warnings-as-errors", "-enable-experimental-feature", "StrictConcurrency"] }
        if benchmark?.optimized == true { driver.append("-O") }
        if benchmark?.linkMapOutput != nil {
            #if os(macOS)
            linkerFlags += ["-Xlinker", "-map", "-Xlinker", linkMap.path]
            #else
            linkerFlags += ["-Xlinker", "-Map", "-Xlinker", linkMap.path]
            #endif
        }
        let compile = driver + ["-swift-version", "5", "-module-name", moduleName, "-I", modules.path]
        let sources = inputs.map(\.path)
        let output = ["-o", executable.path] + pluginArguments + sources + linkInputs.map(\.path) + linkerFlags
        #if os(macOS)
        let timer = benchmark == nil ? [] : ["/usr/bin/time", "-lp"]
        let memoryMarker = "maximum resident set size"
        let memoryUnit: UInt64 = 1
        #elseif os(Linux)
        let memoryMarker = "SWIFTTLA_COMPILER_RSS_KIB"
        let memoryUnit: UInt64 = 1024
        let timer = benchmark != nil && fm.isExecutableFile(atPath: "/usr/bin/time")
            ? ["/usr/bin/time", "-f", "%M " + memoryMarker] : []
        #else
        let timer: [String] = []
        let memoryMarker = "maximum resident set size"
        let memoryUnit: UInt64 = 1
        #endif
        for destination in [benchmark?.executableOutput, benchmark?.silOutput, benchmark?.linkMapOutput].compactMap({ $0 }) {
            guard !fm.fileExists(atPath: destination.path) else {
                throw CocoaError(.fileWriteFileExists, userInfo: [NSFilePathErrorKey: destination.path])
            }
        }
        let started = ContinuousClock.now
        let build = try runExternalConsumerProcess(timer + compile + output)
        let wallTime = ContinuousClock.now - started
        if build.status == 0, let recordBuild {
            guard let bytes = try executable.resourceValues(forKeys: [.fileSizeKey]).fileSize else {
                throw CocoaError(.fileReadUnknown, userInfo: [NSFilePathErrorKey: executable.path])
            }
            let maximumResidentBytes = build.output.split(separator: "\n")
                .first { $0.contains(memoryMarker) }?
                .split(whereSeparator: \.isWhitespace).first.flatMap { UInt64($0) }.map { $0 * memoryUnit }
            recordBuild(.init(wallTime: wallTime, executableBytes: bytes, maximumResidentBytes: maximumResidentBytes))
        }
        guard build.status == 0, run else { return build }
        let result = try runExternalConsumerProcess([executable.path] + arguments)
        if result.status == 0, let benchmark {
            if let destination = benchmark.executableOutput { try fm.copyItem(at: executable, to: destination) }
            if let destination = benchmark.linkMapOutput { try fm.copyItem(at: linkMap, to: destination) }
            if let destination = benchmark.silOutput {
                let silFile = directory.appendingPathComponent("observer.sil")
                let sil = try runExternalConsumerProcess(compile + [
                    "-emit-sil", "-whole-module-optimization", "-o", silFile.path
                ] + pluginArguments + sources)
                guard sil.status == 0 else { return sil }
                try fm.copyItem(at: silFile, to: destination)
            }
        }
        return result
    }
}

private func externalConsumerObjects(_ target: String, products: URL, usesSwift: Bool) throws -> [URL] {
    let fm = FileManager.default
    for name in ["\(target).o", "lib\(target).a"] {
        let linkedProduct = products.appendingPathComponent(name)
        if fm.fileExists(atPath: linkedProduct.path) { return [linkedProduct] }
    }

    let classicBuild = products.appendingPathComponent("\(target).build")
    let map = classicBuild.appendingPathComponent("output-file-map.json")
    if usesSwift, fm.fileExists(atPath: map.path) {
        let outputs = try JSONDecoder().decode([String: [String: String]].self, from: Data(contentsOf: map))
        let objects = Set(outputs.values.compactMap { $0["object"] }).sorted()
        if !objects.isEmpty { return objects.map { URL(fileURLWithPath: $0, relativeTo: products) } }
    }

    let productContainer = products.deletingLastPathComponent()
    let directories: [URL]
    if productContainer.lastPathComponent == "Products" {
        let intermediates = productContainer.deletingLastPathComponent().appendingPathComponent("Intermediates.noindex")
        let packageBuilds = try fm.contentsOfDirectory(at: intermediates, includingPropertiesForKeys: nil)
        #if arch(arm64)
        let architecture = "arm64"
        #else
        let architecture = "x86_64"
        #endif
        directories = packageBuilds.filter { $0.pathExtension == "build" }.flatMap { packageBuild in
            ["\(target)-p.build", "\(target).build"].map { targetBuild in
                packageBuild.appendingPathComponent("\(products.lastPathComponent)/\(targetBuild)/Objects-normal/\(architecture)")
            }
        }
    } else {
        directories = [classicBuild]
    }
    let objects = directories.flatMap { directory in
        fm.enumerator(at: directory, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL }
            .filter { $0.pathExtension == "o" } ?? []
    }
    guard !objects.isEmpty else {
        throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: classicBuild.path])
    }
    return objects.sorted { $0.path < $1.path }
}

private var externalConsumerScratch: URL? {
    ProcessInfo.processInfo.environment["SWIFTTLA_VALIDATION_SCRATCH_PATH"].map { URL(fileURLWithPath: $0) }
}

private let externalConsumerPackage = packageRoot()
    .appendingPathComponent("Tests/Fixtures/ExternalConsumerContracts")

private func runExternalConsumerProcess(_ command: [String], input: Data? = nil) throws -> (status: Int32, output: String) {
    let output = Pipe()
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
    process.arguments = command
    let pipe = input.map { _ in Pipe() }
    if let pipe { process.standardInput = pipe }
    process.standardOutput = output
    process.standardError = output
    try process.run()
    if let input, let pipe {
        try pipe.fileHandleForWriting.write(contentsOf: input)
        try pipe.fileHandleForWriting.close()
    }
    let outputData = output.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return (process.terminationStatus, String(data: outputData, encoding: .utf8) ?? "")
}

extension CompiledModel {
    init(fixtureSource source: String, declarationNamed name: String, fileName: String = "<source>",
        fileID: String? = nil, linked: [any TLALinked.Type] = TLAStandardLibrary.linked
    ) throws {
        try self.init(source: source, declarationNamed: name, fileName: fileName, fileID: fileID, linked: linked)
    }
}

func compiledFixture<Model>(_ model: Model.Type, in path: String) throws -> CompiledModel {
    let source = testSourceFile(path)
    return try CompiledModel(contentsOf: source, declarationNamed: String(describing: model))
}

/// The compilation identity the generated machine of `model` reports in its `_compilationIdentity` member.
func generatedIdentity(of model: CompiledModel) throws -> CompilationIdentity {
    try generatedIdentity(in: model.nativeMembers().map(\.description).joined(separator: "\n"))
}

/// The compilation identity in generated member source: the string literal of its `_compilationIdentity` member.
func generatedIdentity(in swift: String) throws -> CompilationIdentity {
    struct MissingIdentity: Error {}
    guard let member = swift.range(of: "_compilationIdentity:") else { throw MissingIdentity() }
    let rest = swift[member.upperBound...]
    guard let open = rest.firstIndex(of: "\"") else { throw MissingIdentity() }
    let value = rest[rest.index(after: open)...]
    guard let close = value.firstIndex(of: "\"") else { throw MissingIdentity() }
    return CompilationIdentity(value: String(value[..<close]))
}
