import Foundation

public final class ProcessEnricher {
    private var cache: [ProcessIdentity: ProcessContext] = [:]

    public init() {}

    public func context(for process: ProcessIdentity) -> ProcessContext {
        if let cached = cache[process] {
            return cached
        }

        let executablePath = resolveExecutablePath(pid: process.pid)
        let bundleID = executablePath.flatMap(resolveBundleID(for:))
        let parentPID = resolveParentPID(pid: process.pid)
        let parentProcess = parentPID.flatMap(resolveParentProcessName(pid:))

        let signature = executablePath.flatMap(resolveCodeSignature(for:))
        let spctl = executablePath.flatMap(resolveSpctl(for:))
        let pkgInfo = executablePath.flatMap(resolvePkgutilInfo(for:))

        let context = ProcessContext(
            process: process,
            executablePath: executablePath,
            bundleID: bundleID,
            parentPID: parentPID,
            parentProcess: parentProcess,
            codeSignature: signature,
            spctlAssessment: spctl,
            pkgInfo: pkgInfo
        )

        cache[process] = context
        return context
    }

    private func resolveExecutablePath(pid: Int) -> String? {
        let out = try? Shell.run("/bin/ps", args: ["-p", "\(pid)", "-o", "comm="], timeout: 5)
        guard let value = out?.stdout.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else {
            return nil
        }
        return value
    }

    private func resolveParentPID(pid: Int) -> Int? {
        let out = try? Shell.run("/bin/ps", args: ["-p", "\(pid)", "-o", "ppid="], timeout: 5)
        guard let value = out?.stdout.trimmingCharacters(in: .whitespacesAndNewlines), let ppid = Int(value) else {
            return nil
        }
        return ppid
    }

    private func resolveParentProcessName(pid: Int) -> String? {
        let out = try? Shell.run("/bin/ps", args: ["-p", "\(pid)", "-o", "comm="], timeout: 5)
        let value = out?.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        return (value?.isEmpty == false) ? value : nil
    }

    private func resolveBundleID(for executablePath: String) -> String? {
        let appPath: String
        if let appRange = executablePath.range(of: ".app/") {
            appPath = String(executablePath[..<appRange.upperBound].dropLast())
        } else {
            appPath = executablePath
        }

        let out = try? Shell.run("/usr/bin/mdls", args: ["-name", "kMDItemCFBundleIdentifier", "-raw", appPath], timeout: 5)
        guard let value = out?.stdout.trimmingCharacters(in: .whitespacesAndNewlines),
              !value.isEmpty,
              value != "(null)"
        else {
            return nil
        }

        return value
    }

    private func resolveCodeSignature(for executablePath: String) -> String? {
        let verify = try? Shell.run("/usr/bin/codesign", args: ["--verify", "--deep", "--strict", executablePath], timeout: 8)
        let details = try? Shell.run("/usr/bin/codesign", args: ["-dv", "--verbose=2", executablePath], timeout: 8)

        let verifyStatus = (verify?.status == 0) ? "ok" : "failed"
        let verifyErr = verify?.stderr.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        let detailErr = details?.stderr ?? ""
        let lines = detailErr.split(separator: "\n").map(String.init)
        let authority = lines.first(where: { $0.hasPrefix("Authority=") }) ?? "Authority=unknown"
        let team = lines.first(where: { $0.hasPrefix("TeamIdentifier=") }) ?? "TeamIdentifier=unknown"

        let permissionsLimited = [verifyErr, detailErr].joined(separator: " ").lowercased().contains("operation not permitted")
            || [verifyErr, detailErr].joined(separator: " ").lowercased().contains("not permitted")

        var summary = "verify=\(verifyStatus); \(team); \(authority)"
        if permissionsLimited {
            summary += "; permissions-limited"
        }
        if !verifyErr.isEmpty && verifyStatus != "ok" {
            summary += "; reason=\(verifyErr.replacingOccurrences(of: "\n", with: " "))"
        }

        return summary
    }

    private func resolveSpctl(for executablePath: String) -> String? {
        let out = try? Shell.run("/usr/sbin/spctl", args: ["--assess", "--type", "execute", "--verbose=4", executablePath], timeout: 8)
        let stderr = out?.stderr.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let stdout = out?.stdout.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let combined = [stderr, stdout].filter { !$0.isEmpty }.joined(separator: " | ")
        let lines = [stderr, stdout].joined(separator: "\n").split(separator: "\n").map(String.init)

        let status = (out?.status == 0) ? "accepted" : "rejected"
        let lower = combined.lowercased()
        let limited = lower.contains("operation not permitted") || lower.contains("not permitted")
        let source = lines.first(where: { $0.lowercased().contains("source=") })
        let notarized = lower.contains("notarized")

        var summary = "status=\(status)"
        if let source {
            summary += "; \(source.trimmingCharacters(in: .whitespacesAndNewlines))"
        }
        if notarized {
            summary += "; notarization=present"
        }
        if !combined.isEmpty {
            summary += "; details=\(combined.replacingOccurrences(of: "\n", with: " "))"
        }
        if limited {
            summary += "; permissions-limited"
        }

        return summary
    }

    private func resolvePkgutilInfo(for executablePath: String) -> String? {
        let out = try? Shell.run("/usr/sbin/pkgutil", args: ["--file-info", executablePath], timeout: 8)
        let stdout = out?.stdout.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !stdout.isEmpty {
            return stdout.components(separatedBy: "\n").first
        }

        return nil
    }
}
