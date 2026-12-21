import CompilerComparison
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

extension DeclTable {
    func testVariableID(named name: String) -> VariableID? {
        variables.first { $0.declaration.name == name }?.id
    }
}

extension CompiledActionCatalog {
    func testActionID(named name: String) -> ActionID? {
        first { $0.declaration.name == name }?.id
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
private let compilerExternalConsumers: Set<String> = ["ConfiguredPopulationConsumer"]

/// Compiles one product of the external consumer package against this test run's own build of SwiftTLA.
/// The clean build of that package from outside, through SwiftPM, runs once in CI's portable job.
private func compileExternalConsumer(_ product: String, run: Bool, arguments: [String] = []) throws -> (status: Int32, output: String) {
    let directory = externalConsumerPackage.appendingPathComponent("Sources/\(product)")
    let inputs = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        .filter { $0.pathExtension == "swift" }.sorted { $0.path < $1.path }
    return try compileAgainstTestProducts(
        // Each product is top-level code, as SwiftPM compiles an executable target without `@main`.
        inputs: inputs, moduleName: product, parseAsLibrary: false,
        strict: strictExternalConsumers.contains(product),
        usingCompiler: compilerExternalConsumers.contains(product), packageInternal: false, run: run, arguments: arguments)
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

func runExternalGeneratedConsumer(_ source: String, packageInternal: Bool = false, usingCompiler: Bool = false) throws -> (status: Int32, output: String) {
    try runExternalGeneratedConsumer(files: [("GeneratedConsumer.swift", source)], packageInternal: packageInternal,
        usingCompiler: usingCompiler)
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
                                  usingCompiler: Bool = false, run: Bool = true,
                                  linkedLibrary: (module: String, plugin: String)? = nil,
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
    let inputs = try files.map { file in
        let input = directory.appendingPathComponent(file.name)
        try file.source.write(to: input, atomically: true, encoding: .utf8)
        return input
    }
    return try compileAgainstTestProducts(
        inputs: inputs, moduleName: "GeneratedConsumer", parseAsLibrary: true, strict: true,
        usingCompiler: usingCompiler, packageInternal: packageInternal, run: run, linkedLibrary: linkedLibrary,
        benchmark: benchmark, recordBuild: recordBuild)
}

private func compileAgainstTestProducts(
    inputs: [URL], moduleName: String, parseAsLibrary: Bool, strict: Bool,
    usingCompiler: Bool, packageInternal: Bool, run: Bool,
    arguments: [String] = [], linkedLibrary: (module: String, plugin: String)? = nil,
    benchmark: ExternalConsumerBenchmark? = nil,
    recordBuild: ((ExternalConsumerBuildMeasurement) -> Void)? = nil
) throws -> (status: Int32, output: String) {
    try withSerializedExternalPackageBuild {
        let fm = FileManager.default
        #if os(macOS)
        let products = Bundle(for: ExternalConsumerBundleAnchor.self).bundleURL.deletingLastPathComponent()
        #else
        let products = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath().deletingLastPathComponent()
        #endif
        let classicModules = products.appendingPathComponent("Modules")
        let modules = fm.fileExists(atPath: classicModules.path) ? classicModules : products
        let linksSwiftTLA = benchmark?.linksSwiftTLA != false
        var names = linksSwiftTLA ? ["SwiftTLAMacros", "SwiftTLADeclarations", "SwiftTLAStandardLibraries", "SwiftTLA",
                     "SwiftTLAOutputGraph", "SwiftTLAFormalStrings", "TLAPlusSyntaxBuilder", "TLAPlusParserDiagnostics",
                     "TLAPlusBasicFormat", "TLAPlusDiagnostics",
                     "TLAPlusParser", "TLAPlusSyntax", "Crypto"] : []
        #if os(Linux)
        if linksSwiftTLA { names.append("CryptoBoringWrapper") }
        #endif
        if usingCompiler {
            names += ["SwiftTLACompiler", "SwiftTLACompilerSupport", "SwiftTLAGateCore", "SwiftTLACheckedModel",
                      "SwiftTLAIntegerEncoding", "SwiftOperators", "SwiftBasicFormat", "SwiftDiagnostics",
                      "SwiftParser", "SwiftParserDiagnostics", "SwiftSyntaxBuilder", "SwiftSyntax",
                      "SwiftSyntax509", "SwiftSyntax510", "SwiftSyntax600", "SwiftSyntax601", "SwiftSyntax602"]
        }
        var plugins = linksSwiftTLA && benchmark?.loadsModelPlugins != false
            ? ["SwiftTLADeclarationPlugin", "SwiftTLAModelPlugin"] : []
        if let linkedLibrary {
            names.append(linkedLibrary.module)
            plugins.append(linkedLibrary.plugin)
        }
        let swiftLinkInputs = try names.flatMap {
            try externalConsumerObjects($0, products: products, usesSwift: true)
        }
        let pluginArguments = try plugins.flatMap { name in
            guard let executable = [name, name + "-tool"].map({ products.appendingPathComponent($0) })
                .first(where: { fm.isExecutableFile(atPath: $0.path) }) else { throw CocoaError(.fileNoSuchFile) }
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
        // The syntax libraries' C shims ship as checkout headers plus one object each.
        let shims = (linksSwiftTLA ? [("TLAPlusSyntax", "_TLAPlusSyntaxCShims")] : [])
            + (usingCompiler ? [("swift-syntax", "_SwiftSyntaxCShims")] : [])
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

private func runExternalConsumerProcess(_ command: [String]) throws -> (status: Int32, output: String) {
    let output = Pipe()
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
    process.arguments = command
    process.standardOutput = output
    process.standardError = output
    try process.run()
    let outputData = output.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return (process.terminationStatus, String(data: outputData, encoding: .utf8) ?? "")
}

extension CompiledModel {
    /// Legacy source fixtures exercise internal lowering without using the public authoring boundary.
    init<D: DeclGroupSyntax & NamedDeclSyntax>(fixtureDeclaration: D, fileName: String = "<source>",
        fileID: String? = nil, linked: [any TLALinked.Type] = TLAStandardLibrary.linked
    ) throws {
        do {
            try ModelSourceCompiler.requireStructAuthoring(fixtureDeclaration)
        } catch {
            try self.init(uncheckedDeclaration: fixtureDeclaration, fileName: fileName, fileID: fileID, linked: linked)
            return
        }
        try self.init(declaration: fixtureDeclaration, fileName: fileName, fileID: fileID, linked: linked)
    }

    init(fixtureSource source: String, declarationNamed name: String, fileName: String = "<source>",
        fileID: String? = nil, linked: [any TLALinked.Type] = TLAStandardLibrary.linked
    ) throws {
        self = try AuthoredSwiftSource.withCompilerStack {
            let declaration = try Self.sourceDeclaration(in: source, named: name)
            return try Self(fixtureDeclaration: declaration, fileName: fileName, fileID: fileID, linked: linked)
        }
    }

    init(fixtureContentsOf file: URL, declarationNamed name: String,
        fileID: String? = nil, linked: [any TLALinked.Type] = TLAStandardLibrary.linked
    ) throws {
        try self.init(fixtureSource: String(contentsOf: file, encoding: .utf8), declarationNamed: name,
            fileName: file.path, fileID: fileID, linked: linked)
    }
}

func compiledFixture<Model>(_ model: Model.Type, in path: String) throws -> CompiledModel {
    let source = testSourceFile(path)
    return try CompiledModel(fixtureContentsOf: source, declarationNamed: String(describing: model))
}

/// The compilation a fixture model's generated machine was built from: the syntax parser's
/// reading of the model, not the runtime value of `Model.spec`.
func syntaxSpecification<Model>(_ model: Model.Type, in path: String) throws -> LoweredModule {
    try compiledFixture(model, in: path).specification
}

/// The specification the syntax parser read from a fixture model: the value the generated
/// machine was compiled from, not the runtime value of `Model.spec`.
func syntaxSource<Model>(_ model: Model.Type, in path: String) throws -> TLASpec {
    try compiledFixture(model, in: path).parsedSpecification
}

extension LoweredModule {
    /// The product export of a specification built at run time: the resolved program renders it,
    /// as `CompiledModel.render(validation:linking:)` does for a model read from source.
    ///
    /// `CompiledModel` reads the model's Swift types from its source. A specification built at
    /// run time has none, so a test names the finite domains its state and processes use.
    func productExport(registering domains: [any FiniteTLAValueDomain.Type] = []) throws -> RenderedSpecification {
        try productExport(sourceEnums: domains.map { registeredDomain($0) })
    }

    /// The same export for a specification parsed from source text with these enum declarations.
    func productExport(sourceEnums: [SourceEnum]) throws -> RenderedSpecification {
        let metadata = SourceTypeMetadata(enums: sourceEnums)
        return try IRProgram(inputs: SourceTypeResolver(metadata: metadata).resolve(in: self)).render(validation: nil)
    }
}

private func registeredDomain<Domain: FiniteTLAValueDomain>(_ domain: Domain.Type) -> SourceEnum {
    SourceEnum(typeName: String(describing: domain),
        cases: domain.finiteValues.map { (name: String(describing: $0), value: $0.tlaValue) },
        isFiniteDomain: true)
}
