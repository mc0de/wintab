# WinTab

Windows-style window switching for macOS. A menu-bar app that replaces the system ⌘Tab.

- **⌘Tab**: switch between all windows, not apps, with live thumbnails, in most-recently-used order.
- **⌘\`**: the same switcher, limited to windows of the frontmost app.
- **Minimized windows** are listed like any other window, and choosing one restores it. Minimizing a window moves it to the end of the list, as Windows does.
- Hold ⌘ and press Tab again (or the arrow keys) to step forward. Add ⇧ to step back. Release ⌘ to switch, press Esc to cancel, or click a tile.
- A quick ⌘Tab tap flips to the previous window without showing the panel.

## Build and install

Needs only the Command Line Tools (Swift 6), not Xcode.

```sh
./scripts/make-cert.sh        # once: local self-signed signing identity
./scripts/build.sh --install  # build, copy to /Applications, launch
```

The self-signed identity keeps macOS permission grants valid across rebuilds. With ad-hoc signing you would have to grant them again after every build.

## Permissions

- **Accessibility** (required): intercepts ⌘Tab and ⌘\`, lists windows, and focuses or restores them.
- **Screen Recording** (optional): window thumbnails. Without it, tiles show app icons.

Both can be granted from the menu-bar icon.

## Limitations

- Only windows on the current Space are listed (a limit of the Accessibility API). Minimized windows are always listed.
- Minimized windows can't be captured, so their tile shows the last thumbnail taken while the window was visible, or the app icon if there isn't one.
- Focusing a specific window uses private SkyLight calls, the same ones AltTab and yabai use. If those are missing, WinTab falls back to activating the app.
