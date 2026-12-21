import CompilerComparison
import SwiftTLACompilerSupport
@testable import SwiftTLA
@testable import SwiftTLACompiler

extension LoweredModule {
    /// The product export of a specification built at run time: the resolved program renders it,
    /// as `CompiledModel.render(validation:linking:)` does for a model read from source.
    ///
    /// `CompiledModel` reads the model's Swift types from its source. A specification built at
    /// run time has none, so a test names the finite domains its state and processes use.
    func productExport(registering domains: [any FiniteTLAValueDomain.Type] = []) throws -> RenderedSpecification {
        let metadata = SourceTypeMetadata(enums: domains.map { registeredDomain($0) })
        return try IRProgram(inputs: SourceTypeResolver(metadata: metadata).resolve(in: self)).render(validation: nil)
    }
}

private func registeredDomain<Domain: FiniteTLAValueDomain>(_ domain: Domain.Type) -> SourceEnum {
    SourceEnum(typeName: String(describing: domain),
        cases: domain.finiteValues.map { (name: String(describing: $0), value: $0.tlaValue) },
        isFiniteDomain: true)
}
