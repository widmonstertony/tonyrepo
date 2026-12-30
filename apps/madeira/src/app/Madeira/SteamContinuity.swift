// SPDX-License-Identifier: GPL-3.0-or-later
// Tony iOS 16 port. No credentials in the checkpoint. The depot journal, not this UI snapshot, decides which chunks to fetch.
import Foundation

enum SteamContinuity {
    struct Transfer: Codable, Equatable {
        var id: Int
        var library: String
        var done: UInt64
        var total: UInt64
        var automatic: Bool
    }

    struct Ledger {
        let url: URL

        func load() throws -> [Transfer] {
            do {
                let data = try Data(contentsOf: url)
                guard data.count <= 4 << 20 else { throw CocoaError(.fileReadCorruptFile) }
                var ids = Set<Int>()
                return try JSONDecoder().decode([Transfer].self, from: data).filter {
                    $0.id > 0 && $0.id < Int(UInt32.max) && $0.done <= $0.total &&
                    $0.total <= UInt64(Int64.max) && ids.insert($0.id).inserted
                }
            } catch CocoaError.fileReadNoSuchFile { return [] }
        }

        func save(_ records: [Transfer]) throws {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(records).write(to: url, options: .atomic)
        }
    }

    static let legacy = "Program Files (x86)/Steam/steamapps"
    static let local = "MadeiraSteam/steamapps"
    private static let lock = NSLock()

    static func documents() -> URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    static func isManagedLink(_ url: URL, documents: URL = documents()) -> Bool {
        let expected = documents.resolvingSymlinksInPath().appendingPathComponent(local, isDirectory: true).standardizedFileURL
        return url.resolvingSymlinksInPath().standardizedFileURL.path == expected.path
            && expected.resolvingSymlinksInPath().path == expected.path
    }

    // A relative link survives a new sandbox UUID. Only the link lives under the throwaway Wine prefix.
    // Migrate by same-volume rename. Never merge, remove or replace two independent libraries.
    @discardableResult
    static func mount(documents: URL = documents(), create: Bool) throws -> URL? {
        lock.lock(); defer { lock.unlock() }
        let fm = FileManager.default
        let docs = documents.resolvingSymlinksInPath().standardizedFileURL
        let storage = docs.appendingPathComponent(local, isDirectory: true)
        let link = docs.appendingPathComponent("wine/drive_c/" + legacy, isDirectory: false)
        func type(_ u: URL) throws -> FileAttributeType? {
            do { return try fm.attributesOfItem(atPath: u.path)[.type] as? FileAttributeType }
            catch CocoaError.fileReadNoSuchFile { return nil }
        }
        let conflict = CocoaError(.fileWriteFileExists)
        func parents(_ relative: String, make: Bool) throws {
            var dir = docs
            for component in relative.split(separator: "/") {
                dir.appendPathComponent(String(component), isDirectory: true)
                if let kind = try type(dir) {
                    guard kind == .typeDirectory else { throw conflict }
                } else if make {
                    try fm.createDirectory(at: dir, withIntermediateDirectories: false)
                } else { return }
            }
        }
        let parent = "wine/drive_c/Program Files (x86)/Steam"
        try parents(parent, make: false)
        try parents("MadeiraSteam", make: false)
        let prior = try type(link), saved = try type(storage)
        guard saved == nil || saved == .typeDirectory else { throw conflict }
        if prior == .typeSymbolicLink {
            guard saved != nil, isManagedLink(link, documents: docs) else { throw conflict }
            return storage
        }
        guard prior == nil || prior == .typeDirectory else { throw conflict }
        if !create && prior == nil && saved == nil { return nil }
        try parents("MadeiraSteam", make: true)
        try parents(parent, make: true)
        if prior != nil {
            guard saved == nil else { throw conflict }
            try fm.moveItem(at: link, to: storage)
        } else if saved == nil {
            try fm.createDirectory(at: storage, withIntermediateDirectories: false)
        }
        try fm.createSymbolicLink(atPath: link.path, withDestinationPath: "../../../../" + local)
        guard isManagedLink(link, documents: docs) else { throw conflict }
        return storage
    }
}
