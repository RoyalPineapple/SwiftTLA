import SwiftTLACompilerSupport
import SwiftSyntax
import SwiftTLA

package let nativeIntTypeTokens = ["SwiftTLA", ".", "TLAValue", ".", "IntegerLiteralType"]
package let nativeBoolTypeTokens = ["SwiftTLA", ".", "TLAValue", ".", "BooleanLiteralType"]

package func nativeVariableSlots(_ layout: DeclTable) -> [VariableID: String] {
    Dictionary(uniqueKeysWithValues: layout.variables.map { variable in
        let stem = String(variable.declaration.name.unicodeScalars.map { scalar -> Character in
            switch scalar.value {
            case 65...90, 97...122, 48...57, 95: Character(String(scalar))
            default: "_"
            }
        })
        return (variable.id, "_value_\(stem)_\(variable.id.ordinal)")
    })
}
