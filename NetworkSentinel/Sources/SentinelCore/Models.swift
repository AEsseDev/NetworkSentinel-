import Foundation

public enum DataQuality: String, Codable {
    case full
    case partial
    case limitedPermissions
}

public struct ProcessIdentity: Hashable, Codable {
    public let pid: Int
    public let name: String

    public init(pid: Int, name: String) {
        self.pid = pid
        self.name = name
    }

    public var key: String { "\(name).\(pid)" }
}

public struct NettopSample: Codable {
    public let timestamp: Date
    public let process: ProcessIdentity
    public let bytesIn: Int64
    public let bytesOut: Int64
    public let quality: DataQuality

    public init(timestamp: Date, process: ProcessIdentity, bytesIn: Int64, bytesOut: Int64, quality: DataQuality = .full) {
        self.timestamp = timestamp
        self.process = process
        self.bytesIn = bytesIn
        self.bytesOut = bytesOut
        self.quality = quality
    }

    private enum CodingKeys: String, CodingKey {
        case timestamp
        case process
        case bytesIn
        case bytesOut
        case quality
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        timestamp = try c.decode(Date.self, forKey: .timestamp)
        process = try c.decode(ProcessIdentity.self, forKey: .process)
        bytesIn = try c.decode(Int64.self, forKey: .bytesIn)
        bytesOut = try c.decode(Int64.self, forKey: .bytesOut)
        quality = try c.decodeIfPresent(DataQuality.self, forKey: .quality) ?? .full
    }
}

public struct ProcessRateSample: Codable {
    public let timestamp: Date
    public let process: ProcessIdentity
    public let totalBytesIn: Int64
    public let totalBytesOut: Int64
    public let deltaBytesIn: Int64
    public let deltaBytesOut: Int64
    public let inBytesPerSecond: Double
    public let outBytesPerSecond: Double
    public let quality: DataQuality

    public var talkBytesPerSecond: Double { inBytesPerSecond + outBytesPerSecond }

    private enum CodingKeys: String, CodingKey {
        case timestamp
        case process
        case totalBytesIn
        case totalBytesOut
        case deltaBytesIn
        case deltaBytesOut
        case inBytesPerSecond
        case outBytesPerSecond
        case quality
    }

    public init(
        timestamp: Date,
        process: ProcessIdentity,
        totalBytesIn: Int64,
        totalBytesOut: Int64,
        deltaBytesIn: Int64,
        deltaBytesOut: Int64,
        inBytesPerSecond: Double,
        outBytesPerSecond: Double,
        quality: DataQuality = .full
    ) {
        self.timestamp = timestamp
        self.process = process
        self.totalBytesIn = totalBytesIn
        self.totalBytesOut = totalBytesOut
        self.deltaBytesIn = deltaBytesIn
        self.deltaBytesOut = deltaBytesOut
        self.inBytesPerSecond = inBytesPerSecond
        self.outBytesPerSecond = outBytesPerSecond
        self.quality = quality
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        timestamp = try c.decode(Date.self, forKey: .timestamp)
        process = try c.decode(ProcessIdentity.self, forKey: .process)
        totalBytesIn = try c.decode(Int64.self, forKey: .totalBytesIn)
        totalBytesOut = try c.decode(Int64.self, forKey: .totalBytesOut)
        deltaBytesIn = try c.decode(Int64.self, forKey: .deltaBytesIn)
        deltaBytesOut = try c.decode(Int64.self, forKey: .deltaBytesOut)
        inBytesPerSecond = try c.decode(Double.self, forKey: .inBytesPerSecond)
        outBytesPerSecond = try c.decode(Double.self, forKey: .outBytesPerSecond)
        quality = try c.decodeIfPresent(DataQuality.self, forKey: .quality) ?? .full
    }
}

public struct EndpointObservation: Codable {
    public let timestamp: Date
    public let process: ProcessIdentity
    public let protocolName: String
    public let state: String?
    public let endpoint: String
    public let quality: DataQuality

    public init(timestamp: Date, process: ProcessIdentity, protocolName: String, state: String?, endpoint: String, quality: DataQuality = .full) {
        self.timestamp = timestamp
        self.process = process
        self.protocolName = protocolName
        self.state = state
        self.endpoint = endpoint
        self.quality = quality
    }

    private enum CodingKeys: String, CodingKey {
        case timestamp
        case process
        case protocolName
        case state
        case endpoint
        case quality
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        timestamp = try c.decode(Date.self, forKey: .timestamp)
        process = try c.decode(ProcessIdentity.self, forKey: .process)
        protocolName = try c.decode(String.self, forKey: .protocolName)
        state = try c.decodeIfPresent(String.self, forKey: .state)
        endpoint = try c.decode(String.self, forKey: .endpoint)
        quality = try c.decodeIfPresent(DataQuality.self, forKey: .quality) ?? .full
    }
}

public struct ProcessContext: Codable {
    public let process: ProcessIdentity
    public let executablePath: String?
    public let bundleID: String?
    public let parentPID: Int?
    public let parentProcess: String?
    public let codeSignature: String?
    public let spctlAssessment: String?
    public let pkgInfo: String?

    public init(
        process: ProcessIdentity,
        executablePath: String?,
        bundleID: String?,
        parentPID: Int?,
        parentProcess: String?,
        codeSignature: String?,
        spctlAssessment: String?,
        pkgInfo: String?
    ) {
        self.process = process
        self.executablePath = executablePath
        self.bundleID = bundleID
        self.parentPID = parentPID
        self.parentProcess = parentProcess
        self.codeSignature = codeSignature
        self.spctlAssessment = spctlAssessment
        self.pkgInfo = pkgInfo
    }
}

public struct ProcessAggregate: Codable {
    public let process: ProcessIdentity
    public let normalizedIdentity: String
    public let bundleID: String?
    public let executablePath: String?
    public let totalBytesIn: Int64
    public let totalBytesOut: Int64
    public let peakUploadBps: Double
    public let peakTalkBps: Double
    public let endpointCount: Int
    public let endpoints: [String]
    public let riskScore: Int
    public let riskReasons: [String]
}

public struct Report: Codable {
    public let schemaVersion: Int
    public let generatedAt: Date
    public let rangeStart: Date
    public let rangeEnd: Date
    public let sampleCount: Int
    public let endpointObservations: Int
    public let topTalkers: [ProcessAggregate]
    public let topUploaders: [ProcessAggregate]
    public let rareOrNewProcesses: [ProcessAggregate]
    public let endpointSummary: [String: Int]
    public let qualitySummary: [String: Int]
    public let trustLimitedProcesses: Int
    public let persistenceSummary: [String: [String]]
    public let endpointEnrichment: [String: String]
}

public struct BaselineEntry: Codable {
    public let processName: String
    public let weekday: Int
    public let hour: Int
    public let seenCount: Int
    public let avgUploadBps: Double
    public let avgTalkBps: Double
    public let ewmaUploadBps: Double
    public let ewmaTalkBps: Double

    public init(
        processName: String,
        weekday: Int = -1,
        hour: Int = -1,
        seenCount: Int,
        avgUploadBps: Double,
        avgTalkBps: Double,
        ewmaUploadBps: Double = 0,
        ewmaTalkBps: Double = 0
    ) {
        self.processName = processName
        self.weekday = weekday
        self.hour = hour
        self.seenCount = seenCount
        self.avgUploadBps = avgUploadBps
        self.avgTalkBps = avgTalkBps
        self.ewmaUploadBps = ewmaUploadBps
        self.ewmaTalkBps = ewmaTalkBps
    }

    private enum CodingKeys: String, CodingKey {
        case processName
        case weekday
        case hour
        case seenCount
        case avgUploadBps
        case avgTalkBps
        case ewmaUploadBps
        case ewmaTalkBps
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        processName = try c.decode(String.self, forKey: .processName)
        weekday = try c.decodeIfPresent(Int.self, forKey: .weekday) ?? -1
        hour = try c.decodeIfPresent(Int.self, forKey: .hour) ?? -1
        seenCount = try c.decode(Int.self, forKey: .seenCount)
        avgUploadBps = try c.decode(Double.self, forKey: .avgUploadBps)
        avgTalkBps = try c.decode(Double.self, forKey: .avgTalkBps)
        ewmaUploadBps = try c.decodeIfPresent(Double.self, forKey: .ewmaUploadBps) ?? avgUploadBps
        ewmaTalkBps = try c.decodeIfPresent(Double.self, forKey: .ewmaTalkBps) ?? avgTalkBps
    }
}

public struct BaselineStore: Codable {
    public let updatedAt: Date
    public let entries: [BaselineEntry]
}

public struct AlertEvent: Codable {
    public let timestamp: Date
    public let process: ProcessIdentity
    public let uploadBps: Double
    public let thresholdBps: Double
    public let sustainedSeconds: Int
}

public struct RuntimeHealthSummary: Codable {
    public let timestamp: Date
    public let operation: String
    public let sessionID: String
    public let collectorErrors: Int
    public let fallbackSamples: Int
    public let droppedSamples: Int
    public let avgCollectorLatencyMs: Double
}

public struct CaseManifest: Codable {
    public let generatedAt: Date
    public let rangeSeconds: Int
    public let files: [CaseFileHash]
}

public struct CaseFileHash: Codable {
    public let file: String
    public let sha256: String
}
