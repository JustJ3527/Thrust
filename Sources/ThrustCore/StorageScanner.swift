import Foundation

public struct StorageCategory: Codable, Sendable, Equatable {
    public var id: String
    public var name: String
    public var bytes: UInt64
}

public struct StorageFolder: Codable, Sendable, Equatable {
    public var name: String
    public var path: String
    public var bytes: UInt64
    /// Contenu que les outils recréent au besoin (caches, fichiers de compilation).
    public var rebuildable: Bool
}

public struct StorageReport: Codable, Sendable, Equatable {
    public var date: Date
    public var categories: [StorageCategory]
    public var folders: [StorageFolder]
    public var reclaimable: UInt64
    /// Dossiers que macOS n'a pas laissé lire : comptés dans « Autres ».
    public var unreadable: [String]
}

/// Parcourt les dossiers pour savoir ce qui occupe le disque. Lecture seule.
public struct StorageScanner {
    struct Root { let category: String; let path: String }

    public static let names: [(id: String, name: String)] = [
        ("dev", "Développement"), ("photos", "Photos"), ("apps", "Applications"),
        ("documents", "Documents"), ("system", "Système"), ("other", "Autres"),
    ]

    private let home: String
    public init(home: String = NSHomeDirectory()) { self.home = home }

    private var roots: [Root] {
        func h(_ path: String) -> String { home + "/" + path }
        return [
            Root(category: "dev", path: h("Developer")),
            Root(category: "dev", path: h("Library/Developer")),
            Root(category: "dev", path: h("Library/Android")),
            Root(category: "dev", path: h(".npm")),
            Root(category: "dev", path: h(".gradle")),
            Root(category: "dev", path: h(".cargo")),
            Root(category: "dev", path: h(".cache")),
            Root(category: "photos", path: h("Pictures")),
            Root(category: "apps", path: "/Applications"),
            Root(category: "apps", path: h("Applications")),
            Root(category: "documents", path: h("Documents")),
            Root(category: "documents", path: h("Desktop")),
            Root(category: "documents", path: h("Downloads")),
            Root(category: "documents", path: h("Movies")),
            Root(category: "documents", path: h("Music")),
            Root(category: "system", path: "/Library"),
            Root(category: "system", path: "/System/Library"),
        ]
    }

    private var rebuildable: [(String, String)] {
        [("DerivedData", home + "/Library/Developer/Xcode/DerivedData"),
         ("Supports d’appareils iOS", home + "/Library/Developer/Xcode/iOS DeviceSupport"),
         ("Caches des simulateurs", home + "/Library/Developer/CoreSimulator/Caches"),
         ("Caches des apps", home + "/Library/Caches"),
         ("Cache npm", home + "/.npm")]
    }

    public func scan(used: UInt64, isCancelled: () -> Bool = { false },
                     progress: (String) -> Void = { _ in }) -> StorageReport? {
        var totals: [String: UInt64] = [:]
        var folders: [StorageFolder] = []
        var unreadable: [String] = []

        for root in roots where FileManager.default.fileExists(atPath: root.path) {
            if isCancelled() { return nil }
            progress(root.path.replacingOccurrences(of: home, with: "~"))
            guard let children = try? FileManager.default.contentsOfDirectory(atPath: root.path) else {
                unreadable.append(root.path.replacingOccurrences(of: home, with: "~"))
                continue
            }
            for child in children {
                if isCancelled() { return nil }
                let path = root.path + "/" + child
                let bytes = Self.size(of: path, isCancelled: isCancelled)
                totals[root.category, default: 0] += bytes
                if bytes > 500_000_000, root.category != "system" {
                    folders.append(StorageFolder(name: child, path: path, bytes: bytes, rebuildable: false))
                }
            }
        }

        var reclaimable: UInt64 = 0
        for (name, path) in rebuildable where FileManager.default.fileExists(atPath: path) {
            if isCancelled() { return nil }
            let bytes = Self.size(of: path, isCancelled: isCancelled)
            guard bytes > 100_000_000 else { continue }
            reclaimable += bytes
            folders.removeAll { $0.path == path }
            folders.append(StorageFolder(name: name, path: path, bytes: bytes, rebuildable: true))
        }

        return Self.report(totals: totals, used: used, folders: folders,
                           reclaimable: reclaimable, unreadable: unreadable)
    }

    /// Les clones APFS peuvent être comptés deux fois : la somme ne dépasse jamais l'espace utilisé.
    static func report(totals: [String: UInt64], used: UInt64, folders: [StorageFolder],
                       reclaimable: UInt64, unreadable: [String]) -> StorageReport {
        let measured = totals.values.reduce(0, +)
        let ratio = measured > used && measured > 0 ? Double(used) / Double(measured) : 1
        var categories = names.dropLast().map {
            StorageCategory(id: $0.id, name: $0.name, bytes: UInt64(Double(totals[$0.id] ?? 0) * ratio))
        }
        let sum = categories.reduce(0) { $0 + $1.bytes }
        categories.append(StorageCategory(id: "other", name: "Autres", bytes: used > sum ? used - sum : 0))
        return StorageReport(date: Date(), categories: categories,
                             folders: Array(folders.sorted { $0.bytes > $1.bytes }.prefix(8)),
                             reclaimable: min(reclaimable, used), unreadable: unreadable)
    }

    /// Taille réellement occupée, sans suivre les liens symboliques.
    public static func size(of path: String, isCancelled: () -> Bool = { false }) -> UInt64 {
        let url = URL(fileURLWithPath: path)
        let keys: Set<URLResourceKey> = [.totalFileAllocatedSizeKey, .isRegularFileKey, .isSymbolicLinkKey]
        guard let values = try? url.resourceValues(forKeys: keys), values.isSymbolicLink != true else { return 0 }
        if values.isRegularFile == true { return UInt64(values.totalFileAllocatedSize ?? 0) }
        guard let enumerator = FileManager.default.enumerator(
            at: url, includingPropertiesForKeys: Array(keys), options: [], errorHandler: { _, _ in true })
        else { return 0 }
        var total: UInt64 = 0
        var seen = 0
        while let item = enumerator.nextObject() as? URL {
            seen += 1
            if seen % 2000 == 0, isCancelled() { break }
            autoreleasepool {
                if let values = try? item.resourceValues(forKeys: keys), values.isRegularFile == true {
                    total += UInt64(values.totalFileAllocatedSize ?? 0)
                }
            }
        }
        return total
    }
}
