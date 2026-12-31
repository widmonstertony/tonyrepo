# WallpaperMachine phone layout tests

Run from the iOS package source directory on a Mac with Xcode, XcodeGen and a dedicated iPhone simulator.

```sh
python3 tests/PhoneLayout/run.py <simulator-UDID>
clang tests/RemoteGeometry.c -framework CoreGraphics -o build/test-remote-geometry
build/test-remote-geometry
```

The SwiftUI fixture compiles the production Workshop card and button style in a temporary project. It taps 4%, 50% and 96% across the download button at 375 pt and 320 pt widths. Each tap must increment the count once. It then opens an installed item. The callbacks are local and there is no network request. A large cropped view in the next row checks that overflow cannot steal touches.

The library fixture uses the production grid, preview controls, property editor and destination menu. It redirects the preference paths to temporary simulator storage, removes the notification sender and substitutes inert content for the live renderer and Steam services. It verifies that a favorite tap stays on the grid, full-screen preview exits, and choosing the lock screen does not apply until the confirmation button is tapped. The resulting message acknowledges the local write only.

The C test checks the size passed to the remote wallpaper layer and the host transform in both orientations. Check sharpness on hardware separately. A drawable size alone cannot prove what was displayed.

## On-device checks

1. Open a downloaded scene in the library. Confirm the favorite button works independently of the preview. Open full screen from the button below the live preview, then close it.
2. Apply to both screens. Check the reply in the sheet. A reply means the surfaces were attached. Check the active scene and frames separately after returning Home.
3. For a 375 × 812 pt display at 3×, verify that both host bounds and drawable dimensions are 1125 × 2436. Check that the active host matches the renderer context, the poster is hidden and the frame counter advances. Compare fine edges against the full-screen preview. Check lock-screen placement after wake.
4. Return to the app and reapply the same live scene. Verify that the frame counter is preserved and playback pauses when covered. Check that the status banner disappears and the type menu does not clip the view picker.
