import SwiftTLACheckedModel
import SwiftTLAFormalStrings

extension Model {
    /// Whether some action runs Swift the export cannot translate, and so reads its writes from the check's results.
    public var runsUntranslatedSwift: Bool {
        actions.contains(where: \.runsUntranslatedSwift)
    }
}

extension Model.Action {
    /// Whether the action's body ends in Swift the export cannot translate.
    var runsUntranslatedSwift: Bool {
        if case .untranslated? = body.last { true } else { false }
    }
}

extension UntranslatedResults {
    /// The positions of the fields in the order the check's state projection lists them: by name, byte by byte.
    static func fieldOrder(_ names: [TLAName]) -> [Int] {
        names.indices.sorted { names[$0].text.utf8.lexicographicallyPrecedes(names[$1].text.utf8) }
    }
}
