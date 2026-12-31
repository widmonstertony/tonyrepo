# iOS MCP SafeCapture 1.0.0

This local rootless package is for com.witchan.ios-mcp 1.2.7 on iPadOS
16/17. It is independent of SafeVision (OCR). It leaves the original package
and the server's existing access checks intact. It adds no endpoints.

## Why

A watchdog stack showed SpringBoard's main thread inside
UIImageJPEGRepresentation called by +[ScreenManager getScreenDataWithQuantity:].
The original path compressed a full-size image, decoded it, scaled it and
encoded it again.

SafeCapture replaces only -[ScreenManager takeScreenshotPayload] after checking
the image name and method signatures. It takes the existing unencoded frame on
the main queue, resamples to fixed screen points, and encodes JPEG in software
on a serial background queue. ScreenManager still builds the response.

A main-thread caller, an overlapping request or a timeout returns nil (the
server reports a capture failure). The caller has a two-second deadline.
A timeout does not kill a blocked driver call. Its single slot remains occupied
until the work returns. Never fall back to inline JPEG. Main-thread UIKit frame
acquisition is still a dependency and this package does not guard unrelated
SpringBoard work or arbitrary failures of the OS screenshot API.

## Build and verify

Run `python3 package.py --test` on macOS with Xcode for the color, orientation,
size, stall, main-queue heartbeat and recovery tests. Run `python3 package.py`
to test and build both arm64 and arm64e slices and the local deb in ../../debs.
The packaging helper is shared with the adjacent SafeVision source directory.
No APT index or remote is changed.

After install and SpringBoard reload, check /tmp/tony-safecapture.log for
a matching SpringBoard PID and ready or active before testing. Counters are
sampled on initial outcomes and every ten outcomes of each kind. Rejections
and timeouts count as failures. No frames or device identifiers are logged.
Remove only com.tony.iosmcp-safecapture and reload SpringBoard to uninstall.

## Third party

vendor/stb_image_write.h is stb_image_write v1.13 (Sean Barrett), from the
local flip distribution. Its MIT notice is in the header. Local adjustments
use C frexp and an unsigned JPEG shift register. Only the in-memory JPEG
writer is used. No file-output API is enabled.
