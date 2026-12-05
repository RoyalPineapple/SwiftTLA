import Foundation

package struct ResolvedTLCToolchain: Sendable {
  package let java: URL
  package let jar: URL
  package let bridgeJar: URL
  package let artifacts: TLCReferenceArtifacts

  package init(toolRoot: URL, projectRoot: URL, pin: TLCReferencePin) throws {
    #if arch(arm64)
    let architecture = "arm64"
    #else
    let architecture = "x86_64"
    #endif
    #if os(Linux)
    let platformArchitecture = "linux-" + architecture
    let javaExecutable = "bin/java"
    #else
    let platformArchitecture = architecture
    let javaExecutable = "Contents/Home/bin/java"
    #endif
    java = toolRoot.appendingPathComponent("java-\(platformArchitecture)/\(javaExecutable)")
    jar = toolRoot.appendingPathComponent("downloads/stock-tlc/tla2tools.jar")
    bridgeJar = toolRoot.appendingPathComponent("bridge.jar")
    let archive = toolRoot.appendingPathComponent("downloads/temurin-\(platformArchitecture).tar.gz")
    let sources = Dictionary(uniqueKeysWithValues: pin.bridgeSourceHashes.keys.map { ($0, projectRoot.appendingPathComponent($0)) })
    artifacts = try TLCReferenceInspector.inspect(
      artifacts: TLCReferenceArtifacts(
        jar: jar, javaArchive: archive, bridgeSources: sources, bridgeBinary: bridgeJar,
        jarManifest: "", runtime: .init(version: "", vendor: "", architecture: architecture, properties: [:])),
      javaExecutable: java, directory: projectRoot)
    try pin.validate(artifacts)
  }
}

package struct PinnedTLCToolchain: Decodable {
    package let schema: String
    let tlc: TLC
    package let java: Java
    let bridge: Bridge
    struct TLC: Decodable {
        let tag: String
        let commit: String
        let jar: GitHubBuildArtifact
    }
    package struct Java: Decodable {
        let distribution: String
        let version: String
        private let macOSArchives: [String: Download]
        private let linuxArchives: [String: Download]

        private enum CodingKeys: String, CodingKey {
            case distribution, version, linuxArchives
            case macOSArchives = "archives"
        }

        package var archives: [String: Download] {
            #if os(Linux)
            linuxArchives
            #else
            macOSArchives
            #endif
        }
    }
    struct Bridge: Decodable {
        let `class`: String
        let sources: [String: String]
    }
    package struct Download: Decodable {
        let url: String
        let sha256: String
    }
    struct GitHubBuildArtifact: Decodable {
        let repository: String
        let artifactID: Int
        let archiveSHA256: String
        let buildRunID: Int
        let buildRevision: String
        let sha256: String
    }
}

package func referencePin(
    from toolchain: PinnedTLCToolchain,
    javaArchive: PinnedTLCToolchain.Download, toolRoot: URL
) throws -> TLCReferencePin {
    let binary = toolRoot.appendingPathComponent("bridge.jar")
    return try TLCReferencePin(
        tag: toolchain.tlc.tag,
        commit: toolchain.tlc.commit,
        jarSHA256: toolchain.tlc.jar.sha256,
        javaDistribution: toolchain.java.distribution,
        javaVersion: toolchain.java.version,
        javaArchiveSHA256: javaArchive.sha256,
        bridgeClass: toolchain.bridge.class,
        bridgeSourceHashes: toolchain.bridge.sources,
        bridgeBinarySHA256: SHA256.hex(try Data(contentsOf: binary))
    )
}
