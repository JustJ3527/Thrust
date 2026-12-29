import Foundation

public struct CPUStats: Codable, Sendable, Equatable {
    /// Charge de 0 à 100 par cœur, cœurs performance d'abord.
    public var performance: [Double]
    public var efficiency: [Double]
    public var user: Double
    public var system: Double
    public var total: Double { user + system }
}

public enum MemoryPressure: Int, Codable, Sendable {
    case normal = 1, warning = 2, critical = 4
}

public struct MemoryStats: Codable, Sendable, Equatable {
    public var total: UInt64
    public var app: UInt64
    public var wired: UInt64
    public var compressed: UInt64
    public var swapUsed: UInt64
    public var pressure: MemoryPressure
    public var used: UInt64 { app + wired + compressed }
    public var available: UInt64 { total > used ? total - used : 0 }
}

public struct DiskStats: Codable, Sendable, Equatable {
    public var name: String
    public var total: UInt64
    public var free: UInt64
    public var readPerSecond: Double
    public var writePerSecond: Double
    public var used: UInt64 { total > free ? total - free : 0 }
    public var usedPercent: Double { total > 0 ? Double(used) / Double(total) * 100 : 0 }
}

public struct GPUStats: Codable, Sendable, Equatable {
    public var usage: Double
    public var memory: UInt64
    public var cores: Int
}

public struct NetworkStats: Codable, Sendable, Equatable {
    public var inPerSecond: Double
    public var outPerSecond: Double
}

public struct BatteryStats: Codable, Sendable, Equatable {
    public var percent: Int
    public var charging: Bool
    public var pluggedIn: Bool
    public var cycles: Int?
    public var health: Int?
}

public struct SystemSnapshot: Codable, Sendable, Equatable {
    public var chip: String
    public var cpu: CPUStats
    public var memory: MemoryStats
    public var disk: DiskStats
    public var gpu: GPUStats
    public var network: NetworkStats
    public var battery: BatteryStats?
    public var sensors: SensorStats?
}

public struct ProcessEntry: Codable, Sendable, Equatable {
    public var pid: Int32
    public var uid: UInt32
    public var name: String
    public var path: String
    public var memory: UInt64
    /// Pourcentage d'un cœur (peut dépasser 100).
    public var cpu: Double
    public var startTime: UInt64
}

/// Un ensemble de processus qui appartiennent à la même app.
public struct AppGroup: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var name: String
    public var bundlePath: String?
    public var memory: UInt64
    public var cpu: Double
    public var processes: [ProcessEntry]
    public var startTime: UInt64
    /// Protégée : processus système ou d'un autre utilisateur, on n'y touche pas.
    public var isProtected: Bool
}
