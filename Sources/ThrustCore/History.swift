import Foundation

public struct HistoryPoint: Codable, Sendable, Equatable {
    public var date: Date
    public var cpu: Double
    public var memory: Double
    public var battery: Double?

    public init(date: Date, cpu: Double, memory: Double, battery: Double?) {
        self.date = date
        self.cpu = cpu
        self.memory = memory
        self.battery = battery
    }
}

/// Une mesure par minute, conservée 24 heures.
public struct History: Codable, Sendable {
    public private(set) var points: [HistoryPoint] = []
    public init() {}

    public mutating func add(_ point: HistoryPoint) {
        if let last = points.last, point.date.timeIntervalSince(last.date) < 60 { return }
        points.append(point)
        points.removeAll { point.date.timeIntervalSince($0.date) > 86_400 }
    }
}
