import Foundation
import Testing

struct GeneratedMachineDocumentationTests {
    @Test("README examples match the sources in the documentation package")
    func readmeClockExamplesMatchCompilingFixtures() throws {
        let root = packageRoot()
        let readme = try String(
            contentsOf: root.appendingPathComponent("README.md"),
            encoding: .utf8
        )

        for (identifier, file) in readmeExampleSources {
            let fixture = try String(
                contentsOf: root.appendingPathComponent(file),
                encoding: .utf8
            )
            #expect(
                swiftSnippet(id: identifier, in: readme) == fixture.trimmingCharacters(in: .newlines),
                "README snippet does not match fixture: \(identifier)"
            )
        }
    }

    @Test("Generated machine guide examples match compiling fixtures")
    func guideExamplesMatchCompilingFixtures() throws {
        let root = packageRoot()
        let guide = try String(
            contentsOf: root.appendingPathComponent("Documentation/GeneratedMachines.md"),
            encoding: .utf8
        )

        for (identifier, file) in completeExampleSources {
            let fixture = try String(
                contentsOf: root.appendingPathComponent(file),
                encoding: .utf8
            )
            #expect(
                swiftSnippet(id: identifier, in: guide) == fixture.trimmingCharacters(in: .newlines),
                "Guide snippet does not match fixture: \(identifier)"
            )
        }
    }

    @Test("Generated machine guide links resolve to documents and headings")
    func guideLinksResolve() throws {
        let root = packageRoot()
        let guideURL = root.appendingPathComponent("Documentation/GeneratedMachines.md")
        let guide = try String(contentsOf: guideURL, encoding: .utf8)

        for destination in localLinkDestinations(in: guide) {
            let components = destination.split(separator: "#", maxSplits: 1).map(String.init)
            let documentURL = destination.hasPrefix("#")
                ? guideURL
                : guideURL.deletingLastPathComponent().appendingPathComponent(components[0])
            #expect(FileManager.default.fileExists(atPath: documentURL.path), "Missing linked document: \(destination)")

            if destination.contains("#") {
                let anchor = destination.hasPrefix("#") ? String(destination.dropFirst()) : components[1]
                let document = try String(contentsOf: documentURL, encoding: .utf8)
                #expect(
                    headingAnchors(in: document).contains(anchor),
                    "Missing linked heading: \(destination)"
                )
            }
        }
    }

    private var completeExampleSources: [String: String] {
        [
            "generated-machine-bounded-model":
                "Tests/Fixtures/GeneratedMachineDocumentation/Sources/GeneratedMachineDocumentation/BoundedCounter.swift",
            "generated-machine-direct-action":
                "Tests/Fixtures/GeneratedMachineDocumentation/Sources/GeneratedMachineDocumentation/DirectAction.swift",
            "generated-machine-swiftui":
                "Tests/Fixtures/GeneratedMachineDocumentation/Sources/GeneratedMachineDocumentation/CounterView.swift",
            "generated-machine-actor":
                "Tests/Fixtures/GeneratedMachineDocumentation/Sources/GeneratedMachineDocumentation/ActorAccess.swift",
            "generated-machine-testing":
                "Tests/Fixtures/GeneratedMachineDocumentation/Sources/GeneratedMachineDocumentation/GeneratedMachineTests.swift"
        ]
    }

    private var readmeExampleSources: [String: String] {
        [
            "readme-sequential-counter":
                "Tests/Fixtures/GeneratedMachineDocumentation/Sources/GeneratedMachineDocumentation/SequentialCounter.swift",
            "readme-clock-model":
                "Tests/Fixtures/GeneratedMachineDocumentation/Sources/GeneratedMachineDocumentation/READMEClockModel.swift",
            "readme-clock-swiftui":
                "Tests/Fixtures/GeneratedMachineDocumentation/Sources/GeneratedMachineDocumentation/READMEClockView.swift"
        ]
    }

    private func swiftSnippet(id: String, in guide: String) -> String {
        guard let identifier = guide.range(of: "**Example ID:** `\(id)`"),
              let opening = guide.range(of: "```swift", range: identifier.upperBound..<guide.endIndex),
              let closing = guide.range(of: "```", range: opening.upperBound..<guide.endIndex)
        else {
            Issue.record("Missing Swift snippet for \(id)")
            return ""
        }
        return String(guide[opening.upperBound..<closing.lowerBound])
            .trimmingCharacters(in: .newlines)
    }

    private func localLinkDestinations(in markdown: String) -> [String] {
        markdown.split(separator: "\n").compactMap { line in
            guard let opening = line.range(of: "]("),
                  let closing = line[opening.upperBound...].firstIndex(of: ")")
            else {
                return nil
            }
            let destination = String(line[opening.upperBound..<closing])
            return destination.hasPrefix("http") ? nil : destination
        }
    }

    private func headingAnchors(in markdown: String) -> Set<String> {
        Set(markdown.split(separator: "\n").compactMap { line in
            let title = line.drop(while: { $0 == "#" }).trimmingCharacters(in: .whitespaces)
            guard line.hasPrefix("#"), !title.isEmpty else { return nil }
            return title.lowercased().filter { $0.isLetter || $0.isNumber || $0 == " " || $0 == "-" }
                .replacingOccurrences(of: " ", with: "-")
        })
    }
}
