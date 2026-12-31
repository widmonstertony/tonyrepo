import Foundation

@main
struct FilterAndWeatherTests {
    static func main() throws {
        var discovery = WallpaperFilters(local: false)
        let catalog = WallpaperFilters.features + discovery.groups.flatMap(\.tags) + WallpaperFilters.genres
        precondition(catalog.count == 63 && Set(catalog).count == catalog.count)
        precondition(catalog.allSatisfy { !WallpaperFilters.label($0).isEmpty })
        precondition(discovery.count == 0 && !discovery.matches(["Mature"]))
        discovery.set("Mature", 0)
        discovery.set("Music", 1)
        discovery.set("Animal", -1)
        precondition(discovery.matches(["Mature", "music"]) && !discovery.matches(["Animal","music"]))
        discovery.set("Animal", 1)
        precondition(discovery.required.isDisjoint(with: discovery.excluded))
        precondition(discovery.matches(["animal", "Music"]))
        let library = WallpaperFilters(local: true)
        precondition(library.matches(["Unspecified"]) && library.groups.count == 2)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let json = Data(#"{"objects":[{"id":12,"particle":"rain.json"},{"id":14,"particle":"fog.json"},{"id":99,"name":"rain","image":"a.json"}]}"#.utf8)
        let url = dir.appendingPathComponent("scene.pkg")
        var bytes = Data()
        func push(_ n:Int) {
            var value = UInt32(n).littleEndian
            withUnsafeBytes(of:&value) { bytes.append(contentsOf:$0) }
        }
        push(8); bytes.append(Data("PKGV0018".utf8)); push(1)
        push(10); bytes.append(Data("scene.json".utf8))
        push(0); push(json.count); bytes.append(json)
        try bytes.write(to:url)
        let weather = SceneWeather.read(dir)
        precondition(weather.rain == [12] && weather.fog == [14])
        try bytes.prefix(10).write(to:url)
        precondition(!SceneWeather.read(dir).available)
        print("Passed: \(catalog.count) Workshop tags, inclusion/exclusion, local defaults, scene archive and truncation")
        if CommandLine.arguments.count == 2 {
            let sample = SceneWeather.read(URL(fileURLWithPath:CommandLine.arguments[1]))
            print("Scene: \(sample.rain.count) rain layers and \(sample.fog.count) fog layers")
        }
    }
}
