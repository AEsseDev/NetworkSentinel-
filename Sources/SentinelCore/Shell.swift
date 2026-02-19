import Foundation

public struct ShellOutput {
    public let stdout: String
    public let stderr: String
    public let status: Int32
}

public enum Shell {
    @discardableResult
    public static func run(_ executable: String, args: [String] = [], timeout: TimeInterval = 30) throws -> ShellOutput {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = args

        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe

        do {
            try process.run()
        } catch {
            throw SentinelError.commandFailure("failed to start \(executable): \(error.localizedDescription)")
        }

        let deadline = Date().addingTimeInterval(timeout)
        while process.isRunning {
            if Date() > deadline {
                process.terminate()
                throw SentinelError.commandFailure("timeout while executing \(executable) \(args.joined(separator: " "))")
            }
            Thread.sleep(forTimeInterval: 0.05)
        }

        let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
        let errData = errPipe.fileHandleForReading.readDataToEndOfFile()

        return ShellOutput(
            stdout: String(data: outData, encoding: .utf8) ?? "",
            stderr: String(data: errData, encoding: .utf8) ?? "",
            status: process.terminationStatus
        )
    }
}
