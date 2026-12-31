"""Run on a dedicated simulator: python3 tests/PhoneLayout/run.py <simulator UDID>."""
from pathlib import Path
import argparse
import shutil
import subprocess
from tempfile import TemporaryDirectory


def section(source, start, end):
    a = source.index(start)
    return source[a:source.index(end, a)]


def build_fixture(root, fixture):
    # Compile the production card and styling with inert button callbacks. No
    # Steam session, wallpaper storage, renderer or device connection is needed.
    src = fixture.parents[1] / 'app/Sources'
    workshop = src / 'Workshop'
    models = (workshop / 'WorkshopService.swift').read_text()
    coordinator = (workshop / 'WorkshopCoordinator.swift').read_text()
    ui = src / 'UI'
    tab = (ui / 'WorkshopTabView.swift').read_text()
    app = root / 'App'
    app.mkdir(exist_ok=True)
    (app / 'Card.swift').write_text('\n'.join([
        'import SwiftUI',
        section(models, 'struct WorkshopItem:', '/// One comment'),
        section(models, 'enum WorkshopKind:', '/// Sort orders'),
        'enum WorkshopCoordinator {',
        section(coordinator, '    struct DownloadTaskState', '    // Steam sessions'),
        '}',
        (fixture / 'stubs.txt').read_text(),
        section(tab, 'private struct WorkshopItemCard', 'private struct DownloadProgressPill'),
        (fixture / 'demo.txt').read_text(),
    ]))
    for name in ['WallpaperControls', 'WallpaperArtwork', 'WallpaperFilterSheet', 'LibraryTabView']:
        shutil.copy(ui / (name+'.swift'), app)
    for name in ['WallpaperModels', 'SceneWeather', 'WallpaperFilters', 'WallpaperLibraryStore']:
        model = (src / 'Library' / (name+'.swift')).read_text()
        if name == 'WallpaperModels':
            model = model.replace('URL(fileURLWithPath: "/var/mobile/Media/WallpaperMachine", isDirectory: true)',
                                  'FileManager.default.temporaryDirectory.appendingPathComponent("wmfixture")')
            model = model.replace('URL(fileURLWithPath: "/var/mobile/Library/Preferences/com.tony.wallpapermachine.plist")',
                                  'libraryDir.appendingPathComponent("prefs.plist")')
            model = model.replace('URL(fileURLWithPath: "/var/jb/Library/Application Support/WallpaperMachine/Demo", isDirectory: true)',
                                  'libraryDir.appendingPathComponent("_demo")')
        if name == 'WallpaperLibraryStore':
            model = model.replace(section(model, '    func postDarwinNotification(', '    private func loadFavorites'),
                                  '    func postDarwinNotification(_ name: String) {}\n')
            model = model.replace('"/tmp/wallpapermachined.state.plist"', 'WMPaths.libraryDir.appendingPathComponent("state.plist").path')
        (app/(name+'.swift')).write_text(model)
    shutil.copy(fixture / 'project.yml', root)
    shutil.copytree(fixture / 'UITests', root / 'UITests', dirs_exist_ok=True)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('simulator')
    args = parser.parse_args()
    with TemporaryDirectory(prefix='WMPhoneLayout-') as tmp:
        build_fixture(Path(tmp), Path(__file__).resolve().parent)
        subprocess.run(['xcodegen', 'generate'], cwd=tmp, check=True)
        subprocess.run(['xcodebuild', '-project', 'WMPhoneCheck.xcodeproj',
                        '-scheme', 'WMPhoneCheck', '-derivedDataPath', 'Derived',
                        '-destination', 'id=' + args.simulator,
                        '-parallel-testing-enabled', 'NO', 'test'], cwd=tmp, check=True)
