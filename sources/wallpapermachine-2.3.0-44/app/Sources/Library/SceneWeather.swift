import Foundation

struct SceneWeather {
    var rain: [Int] = []
    var fog: [Int] = []
    var available: Bool { !rain.isEmpty || !fog.isEmpty }

    // Read just the table and scene document, never a whole archive into RAM.
    static func read(_ folder: URL) -> SceneWeather {
        guard let data = document(folder),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let layers = root["objects"] as? [[String: Any]] else { return SceneWeather() }
        var result = SceneWeather()
        for layer in layers {
            guard let id = layer["id"] as? Int, let path = layer["particle"] as? String,
                  layer["visible"] as? Bool != false else { continue }
            let name = ((layer["name"] as? String ?? "") + " " + path).lowercased()
            if name.contains("rain") || name.contains("下雨") { result.rain.append(id) }
            else if name.contains("fog") || name.contains("雾") { result.fog.append(id) }
        }
        return result
    }

    private static func document(_ folder: URL) -> Data? {
        let limit = 8 * 1024 * 1024
        let raw = folder.appendingPathComponent("scene.json")
        if let file = try? FileHandle(forReadingFrom: raw) {
            defer { try? file.close() }
            return try? file.read(upToCount: limit)
        }
        guard let file = try? FileHandle(forReadingFrom: folder.appendingPathComponent("scene.pkg")) else { return nil }
        defer { try? file.close() }
        guard let header = try? file.read(upToCount: 1024 * 1024) else { return nil }
        var index = 0
        func u32() -> Int? {
            guard index + 4 <= header.count else { return nil }
            defer { index += 4 }
            return header.withUnsafeBytes { Int(UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: index, as: UInt32.self))) }
        }
        func string() -> String? {
            guard let length = u32(), length <= 4096, index + length <= header.count else { return nil }
            defer { index += length }
            return String(decoding: header[index..<(index + length)], as: UTF8.self)
        }
        guard string()?.hasPrefix("PKGV") == true, let n = u32(), n <= 65536 else { return nil }
        var scene: (Int,Int)?
        for _ in 0..<n {
            guard let path = string(), let offset = u32(), let size = u32() else { return nil }
            if path.lowercased() == "scene.json" { scene = (offset,size) }
        }
        guard let (offset,size) = scene, size > 0, size <= limit else { return nil }
        do {
            try file.seek(toOffset: UInt64(index + offset))
            return try file.read(upToCount: size)
        } catch { return nil }
    }
}
