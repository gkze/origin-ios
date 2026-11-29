import Foundation
import PackagePlugin

/// `swift package spec-pin <verify|update> [--target <name>]...`
///
/// Operates on every target in the invoking package that contains an
/// `openapi.lock.json`, or only on the named targets.
@main
struct SpecPinCommand: CommandPlugin {
    struct UsageError: Error, CustomStringConvertible {
        let description: String
    }

    func performCommand(context: PluginContext, arguments: [String]) async throws {
        var extractor = ArgumentExtractor(arguments)
        let requested = Set(extractor.extractOption(named: "target"))
        guard let action = extractor.remainingArguments.first, ["verify", "update"].contains(action) else {
            throw UsageError(description: "usage: swift package spec-pin <verify|update> [--target <name>]...")
        }

        let tool = try context.tool(named: "spec-pin").url
        let pinned = context.package.targets.compactMap { target -> (String, URL, URL?)? in
            guard requested.isEmpty || requested.contains(target.name),
                let module = target as? any SourceModuleTarget,
                let lock = module.sourceFiles.first(where: { $0.url.lastPathComponent == "openapi.lock.json" })
            else { return nil }
            let spec = module.sourceFiles.first {
                ["openapi.yaml", "openapi.yml", "openapi.json"].contains($0.url.lastPathComponent)
            }
            return (target.name, lock.url, spec?.url)
        }
        guard !pinned.isEmpty else {
            throw UsageError(description: "No target with an openapi.lock.json matched.")
        }

        for (name, lock, spec) in pinned {
            var arguments = [action, "--lock", lock.path]
            if action == "verify" {
                guard let spec else { throw UsageError(description: "Target '\(name)' has a lock but no spec.") }
                arguments += ["--spec", spec.path]
            }
            let process = try Process.run(tool, arguments: arguments)
            process.waitUntilExit()
            guard process.terminationStatus == 0 else {
                throw UsageError(description: "spec-pin \(action) failed for target '\(name)'.")
            }
            if action == "verify" { print("\(name): pin verified.") }
        }
    }
}
