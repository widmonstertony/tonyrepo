# Settings entries

Build both independent Preferences bundles on macOS with Xcode using
`sh build.sh /tmp/tony-settings`. The executable name matches the bundle
directory (without .bundle). Each bundle includes its own Info.plist and
icon.png, icon@2x.png and icon@3x.png from assets/icons/settings. Regenerate
the catalog and Settings artwork from the repo root with
`node tools/icons.cjs` using sharp.

TonyVolumeSettings replaces the two top-level volume switches with one
three-way control. It reads Enabled and LandscapeOnly from the original
domain, retaining both keys and the original change notification. The
original defaults select landscape. TonySpeedSettings keeps the original
Enabled switch and moves the restart notice to its footer. There is only
one PreferenceLoader entry per package.

The +settings2 builds retain the original SpringBoard binaries. The other
+icons1 updates change packaging and Settings resources only. Older
source snapshots in this repository predate the new artwork.
