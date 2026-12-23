import Foundation
import SplitGenCore

// split-gen <system dir>: reads every .swift file in the folder (not Split/), finds the walls of the top model and
// writes the stand-in, the holder's side and the harness of each into <system dir>/Split/.
let arguments = CommandLine.arguments.dropFirst()
guard arguments.count == 1, let directory = arguments.first else {
    FileHandle.standardError.write(Data("usage: split-gen <system dir>\n".utf8))
    exit(2)
}
let folder = URL(fileURLWithPath: directory)
let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
var sources: [SourceFile] = []
for name in names.sorted() where name.hasSuffix(".swift") {
    let text = try String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8)
    sources.append(SourceFile(name: name, text: text))
}
let walls = SplitGen.generate(sources)
if walls.isEmpty {
    FileHandle.standardError.write(Data("split-gen: no wall `@Linked var m = M()` in a top model in \(directory)\n".utf8))
    exit(1)
}
var refused = false
let output = folder.appendingPathComponent("Split")
for wall in walls {
    switch wall.outcome {
    case .generated(let files):
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        for file in files {
            try file.text.write(to: output.appendingPathComponent(file.name), atomically: true, encoding: .utf8)
            print("wrote Split/\(file.name)")
        }
    case .refused(let refusal):
        refused = true
        FileHandle.standardError.write(Data(("split-gen: refused the wall \(wall.holder).\(wall.member) (\(wall.model)); "
            + "nothing written, check it in full:\n  \(refusal.message)\n").utf8))
    }
}
exit(refused ? 1 : 0)
