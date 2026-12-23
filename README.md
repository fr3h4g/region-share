# Region Share

A macOS menu bar app that adds a virtual monitor showing a chosen part of your screen.
Share that monitor in Teams, Zoom, Meet or any other app that can share a screen.

![A wide screen with a red outline around one window, and a second screen where viewers see only that window](docs/demo.png)

- Move, resize or lock the region while sharing
- Pause the picture by hand, or automatically while a private app is in front
- Hide chosen apps, such as a password manager, from viewers
- Save regions and switch between them
- Keyboard shortcuts that work from any app

## Install

1. Download the .dmg from [Releases](https://github.com/fr3h4g/region-share/releases/latest),
   open it and drag **Region Share** to Applications. The .zip has the same app.
2. Open the app. macOS says it cannot verify it, because the app is not notarized by Apple.
   Click **Done**, not Move to Trash.
3. Go to System Settings › Privacy & Security, scroll down and click **Open Anyway**.

**After an update**, macOS needs the Screen Recording permission again, even though the switch in
System Settings still looks on: it belongs to the previous version. Click **Reset and Reopen** when
the app asks, and allow it again. To do it by hand, remove Region Share from the list with the
**–** button, or run `tccutil reset ScreenCapture local.regionshare`, and open the app again.

Requires macOS 14 or later. Only tested on macOS 27 with Apple silicon.

## Build

    ./build.sh --install
    open "/Applications/Region Share.app"

Without `--install` the app is left in `build/`. Turn on **Open at login** in Settings to have
it ready after a restart. `swift Tools/make-icon.swift` redraws the icon.

Requires Xcode. 
### Releasing

GitHub builds every push. To publish a new version, raise both version numbers in
`Resources/Info.plist`, commit, and push a tag with the same version:

    git tag v1.0.1
    git push origin main v1.0.1

`./build.sh --release` makes the same .dmg and .zip on your own Mac.

## Use

1. On first launch, allow Region Share under System Settings › Privacy & Security ›
   Screen & System Audio Recording, then quit and reopen it.
2. Click the menu bar icon, pick **Choose Region…** and drag over the area to share.
3. In Teams, choose Share › Screen and pick the "Region Share" screen
   (some versions only number the screens; look for the preview showing your region).

Drag the red tab to move the region and the red corner to resize it, also while sharing.
**Lock Region While Sharing** removes the handles and blocks every other way to change the region
until you unlock it or stop sharing. Viewers do not see the outline. Stop sharing or quit to remove the virtual monitor.

To reuse a region, choose **Saved Regions › Save Current Region…** and name it. Picking a saved
region switches to it, or starts sharing it if nothing is shared. Regions belong to one display
and are greyed out while it is disconnected.

**Pause** freezes the picture for viewers while you open something private; the outline turns
orange until you resume. These shortcuts work from any app, and can be changed in Settings:

| Shortcut | Action |
| --- | --- |
| ⌃⌥⌘S | Start or stop sharing |
| ⌃⌥⌘P | Pause or resume |
| ⌃⌥⌘R | Choose region |

**Private Apps** in Settings lists apps viewers must never see, such as a password manager. Their
windows are left out of the picture, and sharing pauses by itself while one of them is in front.

<img src="docs/settings.png" width="520" alt="The Private Apps tab in Settings, listing Mail and Passwords">

**Settings…** also has the virtual display's resolution and frame rate, the pointer, the outline, the
16:9 lock, opening at login and sharing on launch. Saved regions can be renamed, deleted and
given their own shortcuts there.

`--start` as a launch argument also starts sharing the last region immediately.

## Good to know

- The virtual monitor is created with private CoreGraphics classes (`CGVirtualDisplay`).
  A macOS update could break them, and they are not allowed in the Mac App Store.
- The monitor sits diagonally off the bottom-right corner of the rightmost screen, so the
  pointer rarely ends up there. Anything on it is covered by the shared region.
- Notifications are drawn by macOS, not by the private app itself, so they can still show up in
  the region. Use a Focus mode while sharing.
- Set another signing certificate with `SIGN_IDENTITY=... ./build.sh`.

## License

[MIT](LICENSE)
