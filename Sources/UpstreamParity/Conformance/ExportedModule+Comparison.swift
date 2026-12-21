import SwiftTLA
import SwiftTLAExport

extension ExportedModule {
    /// Use the same names, selected checks and transitive INSTANCE imports as the gate export.
    /// Two paths can reach the same target. TLC needs the file once and both dependency edges.
    package func comparisonBundle(
        checking names: Set<TLAName>, checkDeadlock: Bool,
        behavior: ExportedConfiguration.Behavior = .specification, symmetry: TLAName? = nil
    ) throws -> TLAModuleBundle {
        var modules: [String: TLAModuleFile] = [:]
        var edges: [TLAModuleBundle.ModuleDependency] = []
        func visit(_ current: ExportedModule) throws {
            for (instance, target) in current.imports.sorted(by: { $0.key.text < $1.key.text }) {
                let name = target.identifiers.module.text
                edges.append(.init(importingModule: current.identifiers.module.text,
                    importedModule: name, structuralPath: [instance.text]))
                if let existing = modules[name] {
                    guard existing.tla == target.tla else { throw TLAModuleBundleIntegrityError.duplicateModule(name) }
                    continue
                }
                modules[name] = .init(name: name, tla: target.tla)
                try visit(target)
            }
        }
        let configuration = try checks.selecting(names, checkDeadlock: checkDeadlock, behavior: behavior, symmetry: symmetry)
        try visit(self)
        let bundle = TLAModuleBundle.external(
            root: .init(name: identifiers.module.text, tla: tla, cfg: configuration),
            imports: modules.values.sorted { $0.name < $1.name }, dependencies: edges)
        try bundle.validateDeclaredClosure()
        return bundle
    }
}
