import SwiftParser
import SwiftSyntax
import SwiftTLAFormalStrings

extension StringLiteralExprSyntax {
    /// Let SwiftParser interpret raw delimiters, indentation and escapes before
    /// applying the same normalization as a Swift string in the running machine.
    var modelStringValue: String? {
        representedLiteralValue.map(FormalStringEncoding.canonicalSource)
    }
}
