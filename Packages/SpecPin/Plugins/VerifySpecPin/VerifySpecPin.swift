import Foundation
import PackagePlugin

/// Fails the build when a target's vendored OpenAPI document differs from the
/// digest in its `openapi.lock.json`, and emits `<Target>SpecPin.swift`.
///
/// The emitted file is a compiled source, which is what makes SwiftPM schedule
/// this command on every build that compiles the target.
@main
struct VerifySpecPin: BuildToolPlugin {
    static let lockName = "openapi.lock.json"
    static let specNames: Set<String> = ["openapi.yaml", "openapi.yml", "openapi.json"]

    struct MissingFile: Error, CustomStringConvertible {
        let target: String
        let file: String
        var description: String { "Target '\(target)' applies VerifySpecPin but has no \(file)." }
    }

    func createBuildCommands(context: PluginContext, target: any Target) throws -> [Command] {
        guard let module = target as? any SourceModuleTarget else { return [] }
        let files = module.sourceFiles.map(\.url)
        guard let lock = files.first(where: { $0.lastPathComponent == Self.lockName }) else {
            throw MissingFile(target: target.name, file: Self.lockName)
        }
        guard let spec = files.first(where: { Self.specNames.contains($0.lastPathComponent) }) else {
            throw MissingFile(target: target.name, file: "openapi.yaml, openapi.yml, or openapi.json")
        }
        let output = context.pluginWorkDirectoryURL.appending(path: "\(target.name)SpecPin.swift")
        return [
            .buildCommand(
                displayName: "Verifying \(target.name) \(spec.lastPathComponent) against its pin",
                executable: try context.tool(named: "spec-pin").url,
                arguments: [
                    "verify",
                    "--lock", lock.path,
                    "--spec", spec.path,
                    "--output", output.path,
                    "--type-name", "\(target.name)SpecPin",
                ],
                inputFiles: [lock, spec],
                outputFiles: [output]
            )
        ]
    }
}
