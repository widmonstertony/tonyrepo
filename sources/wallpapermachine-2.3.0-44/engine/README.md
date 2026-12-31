# iPad renderer changes

Run these commands from the wallpapermachine-2.3.0-44 directory on the build Mac.
Set WALLPAPERMACHINE_ROOT if the WallpaperMachine checkout is not beside tonyrepo
The package uses the prepared iOS source and CMake tree in `build/wm-engine-src`
and `build/wm-engine-build`, the iOS archives under `ios-deps/lib`, the local
Steam decompressor and the sibling WallpaperMachine checkout's iOS shader archive.
The CMake tree and archives are local build dependencies and are ignored by Git.

```sh
src=build/wm-engine-src/Renderer/Engine/src
clang++ -std=c++20 -I"$src" -I"$src/Scene/include" -fsanitize=address,undefined engine/test_texture.cpp -o build/test-texture
build/test-texture
clang++ -std=c++20 -fsanitize=address,undefined engine/test_particle.cpp -o build/test-particle
build/test-particle
python3 engine/rebuild.py
python3 package.py
```

The rebuild step applies the patches to the prepared iOS source, builds the
Metal target, links the renderer and compares its exported symbols with the prior
dylib. Packaging signs the renderer, compiles the app and SpringBoard components,
then updates the deb and repository index. Rerun both steps after a renderer edit.

On systems without native BC support the importer expands BC1, BC2 and BC3 per
texture slot, including alpha and mip levels. It rejects malformed blocks, BC7,
compressed volumes and decoded slots over 192 MiB. The particle patch uses a
temporary for a vector component passed as an inout scalar in generated MSL.

During device verification, check the renderer state and the actual wallpaper
together. A running renderer does not guarantee that a layer is visible.
For app previews, check for a presented frame in the app log. The cover remains
visible while a scene loads. A local HTML gallery can use a slideshow if
WebContent fails. The slideshow does not execute the original page's scripts.

The iOS runtime keeps press, drag and release in order across render ticks.
The script sees an update before release even for a single Cover Sheet tap.
Input dispatch follows pose evaluation so the animation pass cannot erase
writes made by cursor handlers before drawing. The renderer uses authored
handlers and hit regions, without matching layer names. Run the queue test with
`clang++ -std=c++20 tests/PointerFrames.cpp -o build/test-pointer && build/test-pointer`. The weather picker reads
particle layers in scene.json or scene.pkg and applies visibility through the
engine's layer-state API. Cycling changes the requested phase every 30 seconds.
It has no location input and does not replace the underlying art or audio.

Run the catalog and scene archive checks on the build Mac with

```sh
swiftc app/Sources/Library/{WallpaperFilters,SceneWeather}.swift tests/FilterAndWeather.swift -o build/test-filters
build/test-filters
```

## iOS wallpaper audio

The app and daemon manage their own mixing sessions. The iOS miniaudio patch
leaves session category and activation to those hosts. Rebuild the engine
before linking the daemon, which uses the exported owe_ios_audio_activity.
Run the policy test with the host C compiler.

```sh
clang -std=c11 -Wall -Werror tests/AudioPolicy.c -o build/test-audio
build/test-audio
clang++ -std=c++20 -fsanitize=address,undefined tests/AudioRamp.cpp -o build/test-audio-ramp
build/test-audio-ramp
```

For a scene with a continuous sound layer, compare two snapshots of
/tmp/wallpapermachined.state.plist at least four seconds apart. Check the
wallpaper path, paused flag, volume, audioSessionReady and audioSessionError.
audioSources counts mounts, audioCallbacks counts active Core Audio blocks
and audioSignal counts blocks containing signal after mixing. These counters
are cumulative for the process. Check deltas on the same scene and PID.
A silent layer or a sound waiting for a tap may have callbacks without signal.
No samples are retained. Confirm the output route and audibility separately.
Muted, paused or zero-volume scenes should stop advancing the signal counter.
The scene counters do not measure native AVPlayer videos.

The iOS Core Audio device fades mixed samples over 18 ms at the device
sample rate. On pause the engine control thread allows up to 100 ms for
the fade and a silent buffer. The daemon defers session deactivation until
the device stops, cancelling pending deactivation on resume or reload.
Check that audioOutputs drops to zero, audioFades increases once per
audible pause, and audioFadeTimeouts stays unchanged. Restore the window
and verify that audioOutputs and audioSignal recover. Repeat with a quick
return to check that stale deactivation cannot silence the new output.

## Interaction and frame timing

After rebuilding the engine, run the Mac comparison and timing tests.

```sh
python3 tests/MacPointerParity.py
bash tests/MobilePhysics.sh
clang++ -std=c++20 tests/FrameBudget.cpp -o build/test-budget && build/test-budget
```

The mobile spring adapter subdivides slow frames into up to 15 solver calls.
It applies the script's input once. Compare successive state snapshots from
one daemon PID. Use the change in framesPresented divided by the change in
updatedAt while the scene is running. Check cursorDown, scriptDown, scriptUp
and scriptClick separately from boneWrites and springSteps. A script can
choose to ignore a click. Verify visible motion on both surfaces.

Automatic mode keeps native effect resolution. The separately selected
performance setting (2) can reduce large effect buffers. To compare native
quality, check that nativeScaleFraction is 1 and reducedEffectTargets is 0.

Run `python3 tests/EffectRegions.py` on a Mac with Metal. The iOS adapter
finds private chains of full-screen distortion passes that only feed
skinned meshes. It takes the union of the texture coordinates read by those
meshes and expands the required rectangle backwards using the current
distortion strength and a filtering margin. Metal scissors the draws within
their original targets. On older GPUs the encoder also bounds the render
pass to the largest required X and Y, with a full-size viewport. The pass
only discards previous contents after proving it overwrites every texel
inside the region. Dimensions are reset on each encoder to avoid clipping
unrelated draws when Metal descriptors are reused.
A different shader, unknown consumer, changed
transform, skipped pass or out-of-bounds sample disables clipping. The
savedEffectPixels counter measures omitted fragment area for the last
frame. Actual throughput depends on the GPU, compositor and thermal state.

Run `clang -std=c11 tests/FramePolicy.c -o build/test-frame-policy && build/test-frame-policy`
to check thermal and interaction ceilings. With automatic pacing enabled
at nominal temperature, the idle ceiling is 24 fps on older phones and
30 fps on older tablets. The input ceiling is 30 fps. GPU time, thermal
state, the user cap and screen saver can reduce these. Calculate the actual
delivery rate from deltas of sharedFrames and updatedAt for the same PID
and scene. Compare with effectiveFPS across several weather transitions,
including a tap and drag after warm-up.

On iOS a finger leaving the screen ends hover. The last release coordinate
is delivered to the script, and the shader keeps a 320 ms visual hover on normal release before moving
outside with zero velocity. A cancellation skips the hover. Parallax targets the center while inactive.
The Metal renderer refreshes composite caches for pose changes in the first
600 ms of scene time after a press or release. poseUpdates counts refreshes.
Check repeated taps on the same background area with no icons or controls.

Run `python3 tests/SurfaceOutput.py` for lock and Home handoffs. On
supported iPhones and iPads the daemon publishes two stable contexts. The Metal adapter
in `ios-output.patch` asks the scene layer for an IOSurface-backed target
and sends the completed texture to both contexts in one transaction.
Use `python3 tests/SharedOutput.py` on a Mac with Metal to test the pool
and compare actual pixels through repeated resizes. On device, compare
sharedFrames, sharedDrops, failedFrames, both context IDs and the PID
across wake, lock and unlock. A changed scene replaces the contexts.
Check the character itself because independent overlays can still move.

Run `python3 tests/SecureLock.py` and `python3 tests/DisplayOwner.py` to
verify protected Cover Sheet output selection and launcher handoff.
The lock screen accepts only a separate, protected context. App previews use their own drawable. All three paths run the
same scene scripts. Run `bash tests/SteamActions.sh` to check the Workshop
commands and HTTP responses against fixtures without using a real account.

For heavy sustained load, test a second time while plugged in after warming
up. When iOS reports serious or critical thermal pressure and Metal takes
longer than the normal idle cadence allows, the renderer can temporarily
schedule fewer idle frames to avoid missing alternating ticks. An input
burst uses the existing interactive policy. The completion callback asks
for a new budget at most once per 550 ms under pressure, including one
last update on recovery. This callback runs after the shared output is
committed. The bounded wait for Metal completion runs only on the render
worker. Neither path changes the scene, sampling or output resolution.

### Native mobile pass planning

On a paced shared output, WMMobilePasses.inc plans independent effects
after simulation and uniform upload. It can move a closed chain ahead
of the first screen draw so adjacent screen layers share an encoder.
Snapshot trades, releases and restores stay at the original indices.
No shader math, precision, output size or sample count changes.

A matching immutable input and uniform block may retain a complete layer
after warm-up. Only the immediate consumer uses the cached image. The
original ping-pong target must be overwritten before anyone reads it again.
Storage is limited to 28 MiB per plan, subject to available memory. A memory
warning releases these optional textures on the render thread.

The damage path requires a retained opaque background and a simple graph.
It replays the union of old and new bounds, including vacated pixels.
Projectable quads wholly outside the viewport can skip their draw. Private
water, foliage, shake and pulse passes use the visible UV range expanded
for maximum displacement and filtering. Pulse preserves input coordinates.
A possible wrap keeps that axis intact. Short two-target chains require a
single output consumer and no other readers, writers, copies or covers.
Their pinned first image always stays complete. Large uncached intermediates
can clip even the first draw without increasing the 28 MiB cache limit.
Unknown geometry or dependencies retain the full path.

Run tests/MobilePasses.py on a Mac with Metal. For real scenes compare
both RGBA targets before presentation using the same per-frame uniforms.
The daemon reports cachedBasePixels, cleanOutputPixels, offscreenDraws,
baseCacheBytes and screenPasses. savedEffectPixels includes clipped
private passes. These are work counts and should be reported separately
from timed frames, GPU time and physical memory use.

### Stock Metal effects on paced displays

The default material pipeline is always available. WMStockEffects.inc
builds an optional pipeline using the signature of both translated stages,
with a separate program cache key. Only the recognized single-sample
versions without depth, sorting, video planes or framebuffer fetch use it.
Missing patterns or a rejected shader keep the original program.

* Foliage retains the existing texture reads, UV math and filtering.
  Only the phase and waveform work is conditional on nonzero amplitude.
  Moving the final dot products inside the branch changes rounding.
* Water evaluates UV derivatives before branching and supplies them
  explicitly to the normal-map samples inside the mask. Stock water waves
  skip sinusoid and power evaluation where the authored mask equals zero.
  The final colour lookup stays outside the conditional in both cases.
* The uniform phase of the stock shake effect moves to the vertex stage.
  The displacement map and final lookup remain in the fragment stage.
  Audio and phase texture variants have different signatures.

Run python3 tests/StockEffects.py for fallback checks. To test compiled
variants, append the stock vertex and fragment Metal source paths in
pairs, preserving whitespace. The test checks rejection of modified
programs and compiles each adjusted stage for iOS 16 in a temporary
directory. Validate the displayed result separately on device.

### Indexed UV coverage on older GPUs

For a private effect chain feeding a stock skinned mesh, the renderer
reads the static triangle indices and UVs once. It covers each triangle
box on a 64 by 64 grid. This grid is a CPU visibility test only. All
rendering stays on the original pixel grid. Skinning, animation and
pointer shaders continue to receive their normal per-frame inputs.

The planner expands the cover backwards through each known displacement,
including filtering and opposite edges at seams. It coalesces similar
rows, joins vertically adjacent equal runs and caches the resulting
scissors until dimensions or padding change. The full draw remains in
use for dense covers, more than 48 rectangles per pass, unfamiliar
readers, invalid indices, unbounded offsets, or a failed overwrite proof.
Run python3 tests/UVRegions.py for deterministic edge, overlap, fallback,
resize and addressing checks under sanitizers.
