#if os(macOS) || os(Linux)
import Foundation
#if canImport(Darwin)
import MachO
#endif
import SwiftTLA
import SwiftTLAPurity
import Testing

/// Runs the purity scan over a model's untranslated actions before `#check` trusts what they do: it compiles the
/// model's module to SIL as the build did, and the scan walks everything those actions can run.
///
/// Nothing here can make a check pass. When the scan cannot run, or refuses anything, the check stops.
enum UntranslatedSwiftScan {
    struct Failure: Error, CustomStringConvertible {
        let description: String
    }

    /// The scan's refusals for the model's untranslated actions.
    ///
    /// The module is compiled twice, as a debug build (`DEBUG`, which the check runs) and as a release build, and both
    /// are scanned. A function the actions reach that compiles differently in the two is refused: the check would
    /// judge one build and the app ship the other. So is a line in a reached function that reads the platform, such
    /// as `#if`, `MemoryLayout` or an integer's width, which the compiler folds to one platform's constant before the
    /// scan sees it.
    static func refusals(_ untranslated: _UntranslatedSwift) throws(Failure) -> [PurityScan.Refusal] {
        let (debug, release) = try scans(of: untranslated)
        let roots = untranslated.methods.map { "\(untranslated.module).\($0)(" }
        // The checker runs the macro's copy of each action, the one that takes the choice script.
        let isRoot = { (signature: String) in
            roots.contains { signature.hasPrefix($0) } && signature.contains("_swiftTLAChoices:")
        }
        let walkedDebug = debug.walk(from: isRoot)
        let walkedRelease = release.walk(from: isRoot)
        var refusals = walkedDebug.refusals
        for refusal in walkedRelease.refusals where !refusals.contains(refusal) { refusals.append(refusal) }
        for function in walkedDebug.functions.union(walkedRelease.functions).sorted()
        where debug.body(of: function) != release.body(of: function) {
            refusals.append(.init(location: nil, message: "'\(debug.name(of: function))' compiles differently in a debug "
                + "and a release build, so the check would judge one build and the app run the other"))
        }
        let sources = Set(untranslated.sources)
        for (file, ranges) in debug.sourceLines(of: walkedDebug.functions).sorted(by: { $0.key < $1.key })
        where sources.contains(file) {
            guard let text = try? String(contentsOfFile: file, encoding: .utf8) else { continue }
            let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
            for number in Set(ranges.flatMap { Array($0) }).sorted() where number >= 1 && number <= lines.count {
                if let word = lines[number - 1].firstMatch(of: platformWords) {
                    refusals.append(.init(location: "\(file):\(number)", message: "`\(word.0)` reads the build or the "
                        + "platform, which the compiler fixes before the scan sees it; the app may run another value"))
                }
            }
        }
        return refusals
    }

    nonisolated(unsafe) private static let platformWords =
        /#if|#elseif|#else|MemoryLayout|\bbitWidth\b|\b(?:U?Int\d*)\.(?:max|min)\b|#filePath|#file\b|#fileID|#line\b|#column\b|#function\b/

    /// The module's scans as a debug and as a release build, read once for every check in this process: the build
    /// that made them does not change while its tests run.
    private static func scans(of untranslated: _UntranslatedSwift) throws(Failure) -> (PurityScan, PurityScan) {
        lock.lock()
        defer { lock.unlock() }
        if let both = scans[untranslated.module] { return both }
        let products = try productsFolder(module: untranslated.module)
        let debug = try scan(try compile(untranslated, products: products, debug: true), untranslated)
        let release = try scan(try compile(untranslated, products: products, debug: false), untranslated)
        scans[untranslated.module] = (debug, release)
        return (debug, release)
    }

    private static func scan(_ sil: String, _ untranslated: _UntranslatedSwift) throws(Failure) -> PurityScan {
        do {
            return try PurityScan(module: untranslated.module, sil: sil, approved: PurityScan.approvedList, demangle: demangle)
        } catch let failure as Failure {
            throw failure
        } catch {
            throw Failure(description: "the scan could not read the symbols: \(error)")
        }
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var scans: [String: (PurityScan, PurityScan)] = [:]

    /// The folder holding the module's compiled interface and the macro plugins: the nearest folder at or above a
    /// loaded binary of this process with `<module>.swiftmodule` in it or in its `Modules` folder.
    private static func productsFolder(module: String) throws(Failure) -> URL {
        for image in loadedImages() {
            var folder = URL(fileURLWithPath: image).deletingLastPathComponent()
            for _ in 0..<6 {
                for candidate in [folder, folder.appending(path: "Modules")]
                where FileManager.default.fileExists(atPath: candidate.appending(path: "\(module).swiftmodule").path) {
                    return candidate
                }
                folder.deleteLastPathComponent()
            }
        }
        throw Failure(description: "could not find \(module).swiftmodule near the test's binaries")
    }

    private static func loadedImages() -> [String] {
        #if canImport(Darwin)
        return (0..<_dyld_image_count()).compactMap { _dyld_get_image_name($0).map { String(cString: $0) } }
        #else
        let maps = (try? String(contentsOfFile: "/proc/self/maps", encoding: .utf8)) ?? ""
        var seen = Set<String>()
        return maps.split(separator: "\n").compactMap { line in
            guard let slash = line.firstIndex(of: "/") else { return nil }
            let path = String(line[slash...])
            return seen.insert(path).inserted ? path : nil
        }
        #endif
    }

    /// The module's SIL as the build compiles it: `debug` adds `-D DEBUG`, as a debug build of a package does.
    private static func compile(_ untranslated: _UntranslatedSwift, products: URL, debug: Bool) throws(Failure) -> String {
        let root = products.lastPathComponent == "Modules" ? products.deletingLastPathComponent() : products
        var arguments = ["-emit-sil", "-wmo", "-g", "-Onone", "-parse-as-library", "-swift-version", "6",
                         "-module-name", untranslated.module, "-I", products.path, "-D", "SWIFT_PACKAGE"]
            + (debug ? ["-D", "DEBUG"] : [])
        for include in untranslated.includes { arguments += ["-Xcc", "-I\(include)"] }
        for plugin in ["SwiftTLADeclarationPlugin", "SwiftTLAModelPlugin"] {
            guard let path = [plugin, plugin + "-tool"].map({ root.appending(path: $0).path })
                .first(where: FileManager.default.isExecutableFile(atPath:)) else {
                throw Failure(description: "could not find the macro plugin \(plugin) in \(root.path)")
            }
            arguments += ["-Xfrontend", "-load-plugin-executable", "-Xfrontend", "\(path)#\(plugin)"]
        }
        let output = FileManager.default.temporaryDirectory.appending(path: "swifttla-\(UUID().uuidString).sil")
        defer { try? FileManager.default.removeItem(at: output) }
        let result = try run("swiftc", arguments + untranslated.sources + ["-o", output.path])
        guard result.status == 0, let sil = try? String(contentsOf: output, encoding: .utf8) else {
            throw Failure(description: "swiftc could not compile \(untranslated.module) to SIL:\n\(result.errors)")
        }
        return sil
    }

    private static func demangle(_ symbols: [String]) throws -> [String] {
        let result = try run("swift-demangle", ["--no-sugar"], input: symbols.joined(separator: "\n"))
        guard result.status == 0 else { throw Failure(description: "swift-demangle failed:\n\(result.errors)") }
        return result.output.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    }

    /// Runs a toolchain tool: through `xcrun` on macOS, from `PATH` elsewhere.
    private static func run(_ tool: String, _ arguments: [String], input: String? = nil) throws(Failure)
        -> (status: Int32, output: String, errors: String) {
        let process = Process()
        #if os(macOS)
        process.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        process.arguments = [tool] + arguments
        #else
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = [tool] + arguments
        #endif
        let stdin = Pipe(), stdout = Pipe(), stderr = Pipe()
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = stderr
        do { try process.run() } catch { throw Failure(description: "could not run \(tool): \(error)") }
        // Write and read on separate threads: either side can fill its pipe first.
        let writer = Thread {
            if let input { stdin.fileHandleForWriting.write(Data(input.utf8)) }
            try? stdin.fileHandleForWriting.close()
        }
        writer.start()
        nonisolated(unsafe) var errors = Data()
        let reader = Thread { errors = stderr.fileHandleForReading.readDataToEndOfFile() }
        reader.start()
        let output = stdout.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        while reader.isExecuting || !reader.isFinished { usleep(1000) }
        return (process.terminationStatus, String(decoding: output, as: UTF8.self), String(decoding: errors, as: UTF8.self))
    }
}
/// Runs the check again in fresh children, each with its own hash seed, and compares what the untranslated actions
/// did. Swift that leans on the order of a Set or a Dictionary, or on a hash, can give another result under another
/// seed; the purity scan refuses what it can see of that, and these runs sample the rest.
func sampleOrder(_ untranslated: _UntranslatedSwift, model: String, first: CheckReport, location: SourceLocation,
                 checking: @Sendable () async -> ExitTest.Result?) async throws(CheckReportUnavailable) -> Int {
    let runs = 5
    // Every run inherits this process's environment. With deterministic hashing they would all use one seed.
    if ProcessInfo.processInfo.environment["SWIFT_DETERMINISTIC_HASHING"] != nil {
        Issue.record(Comment(rawValue: "\(model) runs Swift the export cannot translate, and its runs need a fresh hash "
            + "seed each, which SWIFT_DETERMINISTIC_HASHING turns off. Unset it to check this model."), sourceLocation: location)
        throw CheckReportUnavailable(model: model)
    }
    let results = URL(fileURLWithPath: untranslated.results)
    let expected = try? String(contentsOf: results, encoding: .utf8)
    for run in 2...runs {
        guard let checked = await checking() else { throw CheckReportUnavailable(model: model) }
        let written = checked.exitStatus == .exitCode(CheckChildExit.reported.rawValue)
            ? ReportOutput.report(in: checked.standardOutputContent) : nil
        let table = try? String(contentsOf: results, encoding: .utf8)
        guard let written, written.outcome == first.outcome, written.distinctStates == first.distinctStates,
              written.transitions == first.transitions, table == expected, expected != nil else {
            Issue.record(Comment(rawValue: "\(model) runs Swift the export cannot translate, and run \(run) of the check, "
                + "with another hash seed, gave different results than the first. Some of that Swift leans on the order "
                + "of a Set or a Dictionary, or on a hash."), sourceLocation: location)
            throw CheckReportUnavailable(model: model)
        }
    }
    return runs
}
#endif
