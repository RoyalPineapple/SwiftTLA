import Foundation

// Writes a Swift file listing each visible source file and the declarations it names with a TLA attribute.
// A real driver would parse these with SwiftSyntax and compile the models; the probe only proves visibility.
let arguments = CommandLine.arguments.dropFirst()
guard let output = arguments.first else { exit(1) }
var entries: [String] = []
for path in arguments.dropFirst().sorted() {
    let text = (try? String(contentsOfFile: path, encoding: .utf8)) ?? ""
    let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
    var attributed: [String] = []
    for (index, line) in lines.enumerated() where line.trimmingCharacters(in: .whitespaces).hasPrefix("@TLA") {
        if index + 1 < lines.count { attributed.append(lines[index + 1].trimmingCharacters(in: .whitespaces)) }
    }
    let name = URL(fileURLWithPath: path).lastPathComponent
    entries.append("    (\(String(reflecting: name)), \(attributed.map { String(reflecting: $0) }))")
}
let source = "let visibleSources: [(file: String, tlaDeclarations: [String])] = [\n" + entries.joined(separator: ",\n") + "\n]\n"
try source.write(toFile: output, atomically: true, encoding: .utf8)
