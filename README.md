# WinTab

Windows-style window switching for macOS.

The built-in ⌘Tab switches between apps. WinTab replaces it with a switcher that works the way Windows Alt+Tab does: every window gets its own tile with a live preview, in the order you last used them. It runs quietly in the menu bar.

- **Windows, not apps.** Two Safari windows show up as two tiles, and you go straight to the one you pick.
- **Most recently used first.** One ⌘Tab takes you back to the window you were just in.
- **Minimized and hidden windows are included.** Picking one restores it. Minimizing a window moves it to the end of the list, like on Windows.
- **Live thumbnails** of each window, or the app icon if you'd rather not grant Screen Recording.
- **⌘\`** shows the same switcher for the current app's windows only.

## Requirements

- macOS 14 Sonoma or later.
- Apple's Command Line Tools with Swift 6. Xcode is not needed. If you don't have them, run `xcode-select --install`.

## Install

WinTab is built from source on your Mac. From the project folder:

```sh
./scripts/make-cert.sh        # once: creates a local signing identity
./scripts/build.sh --install  # builds WinTab, copies it to /Applications and opens it
```

Run `make-cert.sh` before the first build. It creates a signing certificate that lives only on your Mac, in its own keychain (`~/Library/Keychains/wintab-signing.keychain-db`). Because every build is signed with the same certificate, macOS remembers the permissions you grant, even after updates. Without it, you'd have to grant them again after every build.

## First launch

On first launch macOS asks you to give WinTab **Accessibility** access:

1. Click **Open System Settings** in the prompt, or choose **Grant Accessibility…** from the WinTab menu-bar icon.
2. Turn on **WinTab** under Privacy & Security › Accessibility.

WinTab starts working within a second of the grant, with no restart needed. The menu-bar icon (two stacked rectangles) shows **WinTab is active** once it's ready.

For window thumbnails, also grant **Screen Recording**: choose **Grant Screen Recording (thumbnails)…** from the menu-bar icon and turn WinTab on. If thumbnails don't appear right away, quit and reopen WinTab. Without this permission the switcher shows app icons instead.

| Permission | Needed for | Required |
|---|---|---|
| Accessibility | Catching ⌘Tab and ⌘\`, listing windows, switching to and restoring them | Yes |
| Screen Recording | Window thumbnails | No |

WinTab only takes small snapshots of windows to draw the switcher tiles. Nothing is saved to disk or sent anywhere.

## Using it

Hold **⌘** and press **Tab**. The switcher opens with the window you used before the current one selected. Let go of ⌘ to switch to it.

| Keys | What happens |
|---|---|
| ⌘Tab | Open the switcher for all windows |
| ⌘\` | Open the switcher for windows of the current app |
| Tab or \` again (⌘ still held) | Next window |
| ⇧ with Tab or \` | Previous window |
| ← ↑ / → ↓ | Previous / next window |
| Release ⌘, or press Return | Switch to the selected window |
| Click a tile | Switch to that window |
| Esc | Close the switcher without switching |

Tips:

- **Quick flip.** Tap ⌘Tab and let go at once to jump to your previous window without the switcher appearing. Tap it again to jump back.
- **Start from the end.** ⇧⌘Tab opens the switcher with the least recently used window selected.
- **Many windows.** The switcher opens on the screen your pointer is on and shrinks its tiles so every window fits.
- **Minimized windows** have a small ⊖ badge and a dimmed thumbnail. Choosing one un-minimizes it. Windows of hidden apps are listed too, and choosing one unhides the app.
- While the switcher is open, the keys you press go to WinTab only, never to the app underneath.
- ⌘Tab combined with ⌥ or ⌃ is left alone for the system or other apps.

## Menu-bar menu

Click the WinTab icon in the menu bar for:

- **Status.** *WinTab is active* or *WinTab is not active*.
- **Accessibility / Screen Recording.** Shows *granted*, or opens the right System Settings page if not.
- **Launch at Login.** Start WinTab automatically when you log in.
- **Quit WinTab** (⌘Q while the menu is open). The regular macOS ⌘Tab comes back as soon as WinTab quits.

Launch at login can also be set from Terminal:

```sh
/Applications/WinTab.app/Contents/MacOS/WinTab --login-item on   # or off
```

## Updating

Get the latest source and run the install step again:

```sh
git pull
./scripts/build.sh --install
```

The script quits the running copy, replaces it and opens the new one. Your permissions carry over.

## Uninstalling

1. Turn off **Launch at Login** in the WinTab menu, then choose **Quit WinTab**.
2. Delete `/Applications/WinTab.app`.
3. Optionally, remove WinTab from System Settings › Privacy & Security › Accessibility and Screen Recording.
4. Optionally, delete the local signing keychain:

   ```sh
   security delete-keychain ~/Library/Keychains/wintab-signing.keychain-db
   ```

## Troubleshooting

**⌘Tab still shows the macOS app switcher.** Check the menu-bar icon. If it says *WinTab is not active*, Accessibility is not granted yet. If WinTab is already turned on in the Accessibility list, remove it with the − button, add it back, and reopen WinTab. This can happen after building without `make-cert.sh`.

**Permissions keep getting lost after updates.** Run `./scripts/make-cert.sh` once, then `./scripts/build.sh --install`. The build prints a warning when it signs without the local certificate.

**A window is missing.** WinTab only lists windows on the current Space (desktop); see Limitations. Menu-bar-only apps, panels and other non-standard windows are left out on purpose.

**Thumbnails show app icons.** Grant Screen Recording from the menu-bar icon, then quit and reopen WinTab. Minimized windows only have a thumbnail if WinTab saw them before they were minimized.

## Limitations

- **Current Space only.** Windows on other Spaces or in other full-screen apps are not listed, because macOS doesn't make them available to WinTab. Minimized windows are always listed.
- **Minimized thumbnails can go stale.** macOS can't capture a minimized window, so its tile shows the last picture WinTab took while it was visible, or the app icon if there is none.
- **Window focusing uses private macOS calls**, the same ones used by AltTab and yabai, to bring exactly the chosen window forward. If a future macOS removes them, WinTab falls back to activating the window's app, which may bring forward a different window of that app.
- **No settings yet.** The shortcuts and appearance are fixed.
