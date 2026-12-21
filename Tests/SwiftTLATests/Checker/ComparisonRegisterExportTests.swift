import SwiftTLAExport
import Testing

struct ComparisonRegisterExportTests {
    @Test("Each comparison register uses its own TLC slot and records the first discovery level")
    func exportsRegisterOperations() throws {
        let model = try checkedModel(source: """
            @TLAModel struct SharedVisits {
                private(set) var visits: [String: Int] = [:]
                private(set) var observed: [String: Int] = [:]
                @Action mutating func note() {
                    visits["a"] = 1
                    observed["b"] = 1
                }
            }
            """, declaration: "SharedVisits")
        let fields = [("visits", "visits"), ("observed", "observed")]
        let module = try model.exportedForComparison(freezing: (fields: fields, goal: 1)).tla
        for slot in [2, 3] {
            #expect(module.contains("TLCGet(\(slot))"))
            #expect(module.contains("TLCSet(\(slot), 0)"))
            #expect(module.contains("TLCSet(\(slot), TLCGet(\"level\") + 1)"))
        }
        #expect(!module.contains("TLCSet(4,"))
    }
}
