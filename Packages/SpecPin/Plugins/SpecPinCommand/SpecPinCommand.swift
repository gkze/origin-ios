import Foundation
import PackagePlugin

/// Re-downloads and re-pins vendored API specifications.
///
/// Run as `swift package --allow-writing-to-package-directory --allow-network-connections all:443
/// spec-pin update [--target <name>]...`. It updates every target in the invoking package that
/// contains an `openapi.lock.json`, or only the named targets. Verification needs no command: the
/// VerifySpecPin build plugin checks every pin on every build.
@main
struct SpecPinCommand: CommandPlugin {
    struct UsageError: Error, CustomStringConvertible {
        let description: String
    }

    func performCommand(context: PluginContext, arguments: [String]) throws {
        var extractor = ArgumentExtractor(arguments)
        let requested = Set(extractor.extractOption(named: "target"))
        guard extractor.remainingArguments == ["update"] else {
            throw UsageError(description: "usage: swift package spec-pin update [--target <name>]...")
        }

        let tool = try context.tool(named: "spec-pin").url
        let locks = context.package.targets.compactMap { target -> (name: String, lock: URL)? in
            guard requested.isEmpty || requested.contains(target.name),
                let module = target as? any SourceModuleTarget,
                let lock = module.sourceFiles.first(where: { file in file.url.lastPathComponent == "openapi.lock.json" }
                )
            else { return nil }
            return (target.name, lock.url)
        }
        guard !locks.isEmpty else {
            throw UsageError(description: "No target with an openapi.lock.json matched.")
        }

        for target in locks {
            let process = try Process.run(tool, arguments: ["update", "--lock", target.lock.path])
            process.waitUntilExit()
            guard process.terminationStatus == 0 else {
                throw UsageError(description: "spec-pin update failed for target '\(target.name)'.")
            }
        }
    }
}
