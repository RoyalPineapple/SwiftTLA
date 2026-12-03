import Foundation
import SwiftTLA
import SwiftTLANativeCompiler

package struct CanonicalCorpusEntry: Sendable {
    package let id: String
    let file: String
    let declaration: String
    let validation: String?

    package func rendered(from directory: URL) throws -> RenderedSpecification {
        try CompiledModel(contentsOf: directory.appendingPathComponent(file), declarationNamed: declaration)
            .render(validation: validation)
    }
}

package enum CanonicalCorpus {
    package static let entries: [CanonicalCorpusEntry] = [
        .init(id: "bakery-upstream-port", file: "Bakery.swift", declaration: "BakeryModel", validation: "MCBakery"),
        .init(id: "boulanger-upstream-port", file: "Boulanger.swift", declaration: "BoulangerModel", validation: "MCBoulanger"),
        .init(id: "kvsnap-upstream-port", file: "KVsnap.swift", declaration: "KVsnapModel", validation: nil)
    ]
}
