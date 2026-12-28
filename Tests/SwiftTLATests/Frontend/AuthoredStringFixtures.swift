import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct AuthoredStringModel {
    typealias Text = Swift.String

    let needle: Text

    // The initial label is the decomposed spelling; the guard compares it with the composed one.
    private(set) var label: Text = "e\u{301}"
    private(set) var advanced: Bool = false

    @Action mutating func advance() throws {
        try #when(label == needle && label == "é" && !advanced)
        advanced = true
    }
}
