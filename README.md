# MacSnip

A native macOS (Swift + AppKit + SwiftUI + ScreenCaptureKit + Vision) screenshot and markup utility inspired by the Windows 11 snipping workflow.

![Frozen capture overlay with floating mode bar](docs/screenshots/capture-overlay.png)

## Screenshots

### Annotation, Markup & Quick Redact Editor
Draw with the ballpoint pen, highlighter, and shapes, crop with undo/redo, or extract and quick-redact emails and phone numbers with Vision OCR.

![MacSnip markup editor](docs/screenshots/editor.png)

### Floating Preview Toast & Settings
By default, snips copy straight to your clipboard and show a non-disruptive preview toast right over your current desktop or fullscreen app.

<table>
  <tr>
    <td width="64%" valign="top">
      <img src="docs/screenshots/floating-toast.png" alt="Floating preview toast" />
    </td>
    <td width="36%" valign="top">
      <img src="docs/screenshots/settings.png" alt="MacSnip Settings" />
    </td>
  </tr>
</table>

## Features
- **4 Snipping Modes** with frozen Retina screen capture (menus, hover states, and tooltips stay frozen while you snip):
  - **Rectangle** (`1`): Drag any rectangle with live pixel dimension badge.
  - **Window** (`2`): Hover to highlight any open window with its title; click to capture it cleanly (with optional drop shadow).
  - **Full screen** (`3`): Click any display to capture the entire monitor.
  - **Freeform** (`4`): Draw any lasso shape; exports tightly cropped with transparent background outside the shape.
- **Floating Windows 11 Capture Bar**: Top-center mode switcher pill right on the frozen capture overlay (`Esc` to cancel).
- **Capture Delay Timer**: `No delay`, `3 seconds`, `5 seconds`, or `10 seconds` with a floating countdown HUD.
- **Annotation & Markup Editor**:
  - **Ballpoint Pen** (color swatches + size slider; hold `Shift` for straight lines)
  - **Highlighter** (translucent multiply-blend neon swatches + thickness slider)
  - **Shapes** (Rectangle, Ellipse, Line, Arrow + tinted fill toggle; hold `Shift` for perfect squares/circles/45° angles)
  - **Stroke Eraser** (click/drag to remove individual strokes or shapes, plus **Erase all ink**)
  - **Image Crop** (8-handle crop box with rule-of-thirds grid, Apply/Cancel, and full Undo/Redo)
  - **Text Actions (Vision OCR)**: Highlight detected text blocks, **Copy all text**, click individual lines to copy or redact, or **Quick redact** emails and phone numbers in one click.
  - **Undo / Redo** (`⌘Z` / `⌘⇧Z`), **Copy** (`⌘C`), **Save As…** (`⌘S`), **Share**, and Zoom controls.
- **Global Hotkey & Menu Bar Icon**:
  - Defaults to **`⌃⇧S` (Control + Shift + S)** — if you swap Control and Command in macOS Settings, this maps to your physical **Command (Win) + Shift + S** keys!
  - Customizable via the live Shortcut Recorder in Settings.
  - Menu bar scissors icon for one-click snips.
- **Post-Capture Workflow**:
  - Auto-copies to clipboard and shows a **floating bottom-right preview toast (Win+Shift+S style)** by default so you stay right on your current desktop or fullscreen app.
  - Switchable in Settings to immediately open the Editor window, plus optional auto-save to `~/Pictures/Screenshots`.
- **Automatic Updates (Sparkle 2)**:
  - Checks for new GitHub Releases automatically (configurable in Settings) or on demand via **Check for Updates…** in the menu bar / app menu, verified with EdDSA signatures.

## Download (Universal: Apple Silicon & Intel / macOS 14+)
Grab the latest `MacSnip.dmg` from the [Releases](https://github.com/dennidcn/macos-snip-tool/releases) page, open it, and drag **MacSnip** into **Applications**.

Because MacSnip is open-source and ad-hoc signed (not Apple-notarized), macOS will show an *"Apple could not verify MacSnip"* warning the first time you open it. To allow it once:
- **Via System Settings (no Terminal):** Click **Done**, open **System Settings → Privacy & Security**, scroll down to **Security**, and click **Open Anyway** next to MacSnip.
- **Or via Terminal:**
  ```bash
  xattr -dr com.apple.quarantine "/Applications/MacSnip.app"
  open "/Applications/MacSnip.app"
  ```

## Build from Source
```bash
git clone https://github.com/dennidcn/macos-snip-tool.git
cd macos-snip-tool
chmod +x scripts/build_app.sh
./scripts/build_app.sh
open "build/MacSnip.app"
```

To build a Universal binary (`arm64` + `x86_64`):
```bash
UNIVERSAL=1 ./scripts/build_app.sh
```

To install permanently into Applications:
```bash
cp -R "build/MacSnip.app" /Applications/
```

### Releasing with Sparkle 2 updates
The release public key (`SUPublicEDKey`) is stored in `Resources/Info.plist.template` (matching the `macsnip` private key in macOS Keychain generated via `.build/artifacts/sparkle/Sparkle/bin/generate_keys --account macsnip`).

- **Local release** (builds universal `.app` + `.dmg`, signs `appcast.xml` via Keychain, and publishes to GitHub Releases):
  ```bash
  scripts/release.sh --version 1.2.0 --publish
  ```
- **Automated GitHub Actions release**: Add the exported private key (`generate_keys --account macsnip -x <file>`) as the `SPARKLE_ED_PRIVATE_KEY` repository secret, then push a `v*` tag.

> **First-run permission**: macOS requires granting **Screen & System Audio Recording** access in *System Settings → Privacy & Security → Screen & System Audio Recording*. After enabling it, quit and reopen MacSnip.

## AI Disclosure
This project was designed and built with assistance from **Google Antigravity** (powered by Gemini 4 Neon) with reviews done by Opus 5.5 via Claude Code.

## License
MIT — see [LICENSE](LICENSE).
