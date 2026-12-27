import Foundation
import Testing

/// A model no read has judged builds only when a `KnownGateGaps.swift` names it, and only test fixtures may be named:
/// a model in Sources or Demo is judged by the gate or does not build.
struct KnownGateGapsTests {
    // The record is an identifier prefix. An action named judged also has generated domain helpers.
    private func namesRecord(_ source: String) -> Bool {
        source.contains("_judged_") && source.range(of: #"\b_judged_"#, options: .regularExpression) != nil
    }

    @Test func recordNameBoundary() {
        #expect(namesRecord("static var _judged_Module_Model: Bool { true }"))
        #expect(namesRecord("Self.`_judged_Module_Model`"))
        #expect(!namesRecord("func _swiftTLADomain_judged_0()"))
    }

    @Test("Only a test target's KnownGateGaps.swift names models as known gaps")
    func onlyTestFixturesAreKnownGaps() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        // The plugin's record writer and the macro build the name; nothing else may.
        let writers: Set<String> = ["Sources/swifttla-export/main.swift", "Sources/GateCore/GateRecord.swift",
            "Sources/ModelExpansion/ModelExpansion.swift"]
        var naming: [String] = []
        for folder in ["Sources", "Demo", "Tests"] {
            let base = root.appendingPathComponent(folder)
            let files = FileManager.default.enumerator(at: base, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? []
            for file in files where file.pathExtension == "swift" && !file.path.contains("/.build/") {
                let path = String(file.path.dropFirst(root.path.count + 1))
                guard !writers.contains(path), namesRecord(try String(contentsOf: file, encoding: .utf8)) else { continue }
                naming.append(path)
            }
        }
        let allowed = naming.filter { $0.hasPrefix("Tests/") && $0.hasSuffix("/KnownGateGaps.swift") }
        #expect(Set(naming).subtracting(allowed).subtracting(["Tests/GateTests/KnownGateGapsTests.swift",
            "Tests/SwiftTLATests/Frontend/UnjudgedModelTests.swift"]).isEmpty, "\(naming)")
    }
}
