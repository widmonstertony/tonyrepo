# Tony MacPointer 1.0.7-1+icons2

iPadOS 16–17 rootless. Requires ElleKit 1.2 or later and PreferenceLoader.
The tweak loads in pointeruid. Set the arrow color, scale, shadow and rotation
in Settings → Mac Pointer. Start with automatic rotation. Choose a quarter turn
only if the arrow points in the wrong direction.

The layout hook is installed on PUIDPointerShapeView itself even when the class
inherits layoutSubviews. This prevents other views from acquiring a stationary
arrow. The arrow uses a high-resolution vector outline and fill. During a
press, system dot layers are suppressed only inside the pointer shape. The
pointer host, the arrow and its ancestors remain visible. The package includes
the PreferenceLoader icon entry and three resolutions of the settings icon.

The M2 iPad Pro running iPadOS 16.1 was tested with a physical mouse in
landscape. The user confirmed a sharp moving arrow without the stationary
duplicate or the circle after a click. Other orientations and iPad models
may require different calibration.

## Build

Use macOS with Xcode and Python 3. Run these commands from this directory.

```sh
cc -Wall -Werror test.c -o /tmp/macpointer-tests
/tmp/macpointer-tests
python3 package.py
```

The package script compiles and ad hoc signs the arm64 and arm64e slices,
checks the settings icon references, and writes the DEB here. The repository
index is maintained separately. Previous releases remain available in debs/.

## 中文

在「设置 → 箭头指针」里选择黑白样式、大小、阴影和方向。先用自动方向，箭尖朝向不对时再选择旋转角度。插件仅加载到系统指针服务。此版修复了屏幕中央多出的箭头、活动箭头模糊和单击后跟随鼠标的圆圈，保留了设置列表图标。已在 iPadOS 16.1 的 M2 iPad Pro 横屏实测。
