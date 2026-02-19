import Foundation

public struct PersistenceScanner {
    private let fm: FileManager

    public init(fileManager: FileManager = .default) {
        self.fm = fileManager
    }

    public func scan(process: ProcessIdentity, context: ProcessContext?) -> [String] {
        let launchPaths = [
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/LaunchAgents").path,
            "/Library/LaunchAgents",
            "/Library/LaunchDaemons"
        ]

        let bundle = context?.bundleID?.lowercased()
        let executable = context?.executablePath?.lowercased()
        let processName = process.name.lowercased()

        var hits: [String] = []

        for dir in launchPaths {
            guard let enumerator = fm.enumerator(atPath: dir) else { continue }
            for case let relative as String in enumerator {
                guard relative.hasSuffix(".plist") else { continue }
                let path = (dir as NSString).appendingPathComponent(relative)
                guard let data = fm.contents(atPath: path),
                      let text = String(data: data, encoding: .utf8)?.lowercased()
                else {
                    continue
                }

                if text.contains(processName) {
                    hits.append(path)
                    continue
                }
                if let bundle, text.contains(bundle) {
                    hits.append(path)
                    continue
                }
                if let executable {
                    let execBase = URL(fileURLWithPath: executable).lastPathComponent.lowercased()
                    if text.contains(executable) || (!execBase.isEmpty && text.contains(execBase)) {
                        hits.append(path)
                        continue
                    }
                }
            }
        }

        let loginItems = queryLoginItems()
        if !loginItems.isEmpty {
            let processName = process.name.lowercased()
            let bundle = context?.bundleID?.lowercased()
            let executable = context?.executablePath?.lowercased()
            for item in loginItems {
                let low = item.lowercased()
                if low.contains(processName) ||
                    (bundle.map { low.contains($0) } ?? false) ||
                    (executable.map { low.contains($0) || low.contains(URL(fileURLWithPath: $0).lastPathComponent.lowercased()) } ?? false)
                {
                    hits.append("LOGIN_ITEM:\(item)")
                }
            }
        }

        return Array(Set(hits)).sorted()
    }

    private func queryLoginItems() -> [String] {
        let script = "tell application \"System Events\" to get the name of every login item"
        let out = try? Shell.run("/usr/bin/osascript", args: ["-e", script], timeout: 5)
        guard out?.status == 0 else { return [] }
        let text = (out?.stdout ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return [] }

        // Typical format: item1, item2, item3
        return text
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }
}
