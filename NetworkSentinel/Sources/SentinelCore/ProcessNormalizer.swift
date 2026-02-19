import Foundation

public struct ProcessNormalizer {
    public init() {}

    public func normalizedIdentity(process: ProcessIdentity, context: ProcessContext?) -> String {
        let name = process.name.lowercased()
        let exec = context?.executablePath
            .map { URL(fileURLWithPath: $0).lastPathComponent.lowercased() }
            ?? "unknown-exec"
        let parent = context?.parentProcess
            .map { URL(fileURLWithPath: $0).lastPathComponent.lowercased() }
            ?? "unknown-parent"

        return "\(name)|\(exec)|\(parent)"
    }
}
