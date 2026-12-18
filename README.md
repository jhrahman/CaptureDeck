<p align="center">
  <img src="docs/images/logo.svg" alt="CaptureDeck logo" width="128" height="128">
</p>

<h1 align="center">CaptureDeck</h1>

<p align="center">
  <b>Screenshots, screen recording and annotation for macOS.</b><br>
  A native menu bar app with a full editor and built-in tools for redacting sensitive information.
</p>

<p align="center">
  <a href="https://github.com/jhrahman/CaptureDeck/releases/latest/download/CaptureDeck.dmg">
    <img alt="Download the latest DMG" src="https://img.shields.io/github/v/release/jhrahman/CaptureDeck?display_name=tag&label=Download%20DMG&logo=data:image/svg%2bxml;base64,PHN2ZyB4bWxucz0iaHR0cDovL3d3dy53My5vcmcvMjAwMC9zdmciIHZpZXdCb3g9IjAgMCAyNCAyNCIgZmlsbD0ibm9uZSIgc3Ryb2tlPSJ3aGl0ZSIgc3Ryb2tlLXdpZHRoPSIyLjUiIHN0cm9rZS1saW5lY2FwPSJyb3VuZCIgc3Ryb2tlLWxpbmVqb2luPSJyb3VuZCI%2BPHBhdGggZD0iTTEyIDN2MTIiLz48cGF0aCBkPSJNNyAxMWw1IDUgNS01Ii8%2BPHBhdGggZD0iTTUgMjBoMTQiLz48L3N2Zz4%3D&style=for-the-badge&color=FF4D4F&labelColor=14213D">
  </a>
</p>

<p align="center">
  <img alt="Version 0.5.3" src="https://img.shields.io/badge/version-0.5.3-14213D">
  <img alt="macOS 13+" src="https://img.shields.io/badge/macOS-13%2B-lightgrey?logo=apple">
  <img alt="Swift 6" src="https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white">
  <img alt="Universal binary" src="https://img.shields.io/badge/Apple%20silicon%20%2B%20Intel-universal-success">
  <img alt="Tests" src="https://img.shields.io/badge/tests-1300%2B-brightgreen">
  <a href="LICENSE"><img alt="License: Apache 2.0 with Commons Clause" src="https://img.shields.io/badge/license-Apache%202.0%20%2B%20Commons%20Clause-blue"></a>
</p>

<p align="center">
  <a href="Features.md"><b>Features</b></a>&nbsp;&nbsp;·&nbsp;&nbsp;
  <a href="USER-GUIDE.md"><b>User Guide</b></a>&nbsp;&nbsp;·&nbsp;&nbsp;
  <a href="#whats-new-in-053">What's new</a>&nbsp;&nbsp;·&nbsp;&nbsp;
  <a href="#screenshots">Screenshots</a>&nbsp;&nbsp;·&nbsp;&nbsp;
  <a href="#text-recognition-ocr">OCR</a>&nbsp;&nbsp;·&nbsp;&nbsp;
  <a href="#screen-recording">Recording</a>&nbsp;&nbsp;·&nbsp;&nbsp;
  <a href="#keyboard-shortcuts">Shortcuts</a>&nbsp;&nbsp;·&nbsp;&nbsp;
  <a href="#installation">Install</a>&nbsp;&nbsp;·&nbsp;&nbsp;
  <a href="#building-from-source">Build</a>
</p>

<p align="center">
  <img src="docs/images/annotate.png" alt="The CaptureDeck editor with a highlight, numbered steps and a speech bubble on a revenue dashboard" width="860">
</p>

CaptureDeck began as a way to avoid opening a second app every time a screenshot needed an arrow or a blurred password. It now covers the whole workflow: capture, annotate, redact, record and share. It runs from the menu bar, processes everything on your Mac, and has no account and no analytics. It connects to the internet only when you ask it to, to check for updates or to upload an image.

## Demo

<p align="center">
  <a href="https://jhrahman.github.io/CaptureDeck/">
    <img src="docs/tvc/poster.jpg" alt="Play the CaptureDeck film: Capture more. Explain better." width="860">
  </a>
</p>
<p align="center"><b>Capture more. Explain better.</b><br>
<a href="https://jhrahman.github.io/CaptureDeck/">Watch the 3-minute film</a> &nbsp;·&nbsp; <a href="docs/tvc/capturedeck-tvc.mp4">Download MP4 (28 MB)</a><br>
<sub>Everything shown is the real app, running on sample data.</sub></p>

<p align="center"><a href="Features.md"><b>Browse every feature, with screenshots</b></a></p>

---

## Overview

<table>
  <tr>
    <td width="33%" valign="top">
      <h3>Capture</h3>
      Region, window, full screen, freehand, fixed size, all displays at once, or an entire scrolling page.
    </td>
    <td width="33%" valign="top">
      <h3>Edit</h3>
      Arrows, shapes, callouts, numbered steps, text, stamps, a ruler with real units, highlighter, spotlight, magnifier, crop, resize, color adjustments and background removal.
      <br><br>Built-in OCR copies text from the screen or from an image, including Thai, Arabic and Malay.
    </td>
    <td width="33%" valign="top">
      <h3>Record</h3>
      Screen, region or window, with system audio and microphone. Edit in Studio, check the file size, then save.
    </td>
  </tr>
  <tr>
    <td valign="top">
      <h3>Redact</h3>
      Click a word to cover it, or let Auto-redact find emails, phone numbers, cards, API keys, passwords, usernames, IP addresses, IDs and faces. Detection runs entirely on your Mac.
    </td>
    <td valign="top">
      <h3>Customize</h3>
      Searchable settings, configurable shortcuts, file name templates, and light and dark appearance.
    </td>
    <td valign="top">
      <h3>Private by design</h3>
      No account and no analytics. Network access only for updates and uploads you request.
    </td>
  </tr>
</table>

---

## What's new in 0.5.3

Studio is now a much fuller video editor.

- **Several clips:** drop in videos and pictures, drag to reorder, trim by their edges.
- **Crop for anywhere:** free crop, rotate, flip, and sizes for YouTube, Instagram, TikTok and more.
- **Look:** colour adjustments, filters, transitions, smooth slow motion.
- **Text:** animated titles, logos on top, `.srt` and `.vtt` captions.
- **Remove things:** video backgrounds, logos, watermarks and popups.
- **Easier:** unlimited undo with a history list, and one-click export.

Everything runs on your Mac, and your files are never changed. Settings pages are also faster and easier to read. See [Studio](Features.md#studio-video-editor).

---

## What's new in 0.5.0

**Studio**, a video editor, and a new **menu bar panel**. Recordings now open in Studio, where you can trim, cut, speed up, adjust sound and add music before saving.

<p align="center">
  <a href="Features.md#studio-video-editor"><img src="docs/images/studio.png" alt="Studio: the tool strip, the video with a title, the Text panel, and a timeline with clips, sound, music and text lanes" width="860"></a>
</p>

<table>
  <tr>
    <td width="42%" valign="top">
      <img src="docs/images/menu-panel.png" alt="The menu bar panel: capture tiles with their keys, record buttons, recent items and tools" width="100%">
    </td>
    <td width="58%" valign="top">
      <b>One panel for everything.</b> Every capture and recording choice with its key, your recent captures and videos, and the main tools. While recording it shows the time, pause and stop.
      <br><br><b>Sound and music lanes.</b> The Mac's sound and your microphone separately, with mute, volume per clip, fades, and music you can move and trim.
      <br><br><b>Export up to 4K.</b> The picture size, length and file size are shown before you save, for MP4, MOV and GIF.
      <br><br><b>Everything undoes.</b> Each action says what it did, with an Undo button.
      <br><br><b>Cloud upload</b> to S3-compatible storage, and capture history, OCR translation and more.
    </td>
  </tr>
</table>

## Also in this release

<table>
  <tr>
    <td width="50%" valign="top">
      <a href="Features.md#beautify"><img src="docs/images/beautify.png" alt="Beautify: a screenshot on a gradient inside a window frame" width="100%"></a>
      <b>Beautify.</b> Gradients, wallpapers, padding and shadow, with Mac, Windows, Linux, terminal and browser window frames. Presets for social posts, squares and slides set the dimensions for you.
    </td>
    <td width="50%" valign="top">
      <a href="Features.md#redact-and-keep-secrets-safe"><img src="docs/images/auto-redact.png" alt="Auto-redact outlining an email, keys and a phone number" width="100%"></a>
      <b>Auto-redact.</b> Detects emails, phone numbers, cards, API keys, passwords, usernames, IP addresses, IDs and faces, then hides the ones you select in a single undo step.
    </td>
  </tr>
  <tr>
    <td valign="top">
      <a href="Features.md#remove-background"><img src="docs/images/remove-background.png" alt="Remove background with Keep and Erase brushes" width="100%"></a>
      <b>Remove background.</b> Preview the cut-out, refine it with a brush, soften the edge, then apply.
    </td>
    <td valign="top">
      <a href="Features.md#measure-with-real-units"><img src="docs/images/measure.png" alt="Measure tool with rulers in millimetres, stamps and a turned rectangle" width="100%"></a>
      <b>Measure and Stamp.</b> A ruler in px, mm, cm, in or ft with a movable label, plus stamps, emoji and rotatable objects.
    </td>
  </tr>
</table>

| | |
| --- | --- |
| **Adjust** | Brightness, contrast, saturation, sharpness, presets and Invert, all editable until you save |
| **Save menu** | PNG, JPEG, TIFF, HEIC, AVIF, searchable PDF, and editable `.deck` projects that open from Finder |
| **Pin and share** | Pin an image above all windows, drag it out of the editor, share it, or upload it to imgbb or S3-compatible storage (Google Drive is not switched on yet) |
| **Studio extras** | A background, a restyled pointer, zoom on clicks, a camera bubble, titles, captions, freeze frames, and a built-in sample to try it with |
| **Links and settings** | `capturedeck://` links for Raycast, Alfred and Shortcuts (off by default), settings export and import, an option to hide the menu bar icon, and file names with `{app}`, `{window}` and folders |
| **Pin** | Pin any image above all windows from the menu bar panel (Pin clip) or from the capture preview, back where it was taken |
| **More languages** | OCR for Thai, Arabic and Malay, with Arabic and Urdu copied right to left. An optional reader adds Bengali, Hindi, Sinhala, Tamil and exact Urdu |
| **Automatic updates** | An option in Settings > General. Updates are verified against the release checksum and signature, and installed when the app is idle |

<p align="right"><a href="Features.md"><b>See all features</b></a></p>

---

## Screenshots

- **Captures what you point at.** The screen freezes first, and the window you are about to capture is outlined in red.
- **Scrolling capture.** Click a long page and CaptureDeck scrolls it vertically or horizontally and stitches the result into one image. You choose the speed, and the pointer stays free to click Done.
- **Immediate editing.** Every tool is in one ribbon, labeled beneath its icon. Select any object later to move or restyle it from the small bar beside it.
- **Precise selection.** Hold `⇧` for a square and `⌥` to draw from the center. Moving or resizing a selection repaints only that area, which keeps large screenshots responsive.
- **Color picking.** Right-click any color box to sample a color from anywhere on screen or enter a HEX code, and recent colors are one click away. The magnifier shows HEX and RGB values and can be nudged pixel by pixel with the arrow keys. The paint bucket fills an area, including with transparency.
- **Redaction.** Click words to blur, pixelate or cover them, or paint over anything with the redact brush. Use a solid cover for genuinely sensitive content.

<p align="center">
  <img src="docs/images/hide.png" alt="Redact brush hiding an email with blur, an API key with a solid cover and a secret with pixelation" width="860">
</p>

---

## Text recognition (OCR)

| | |
| --- | --- |
| **Capture Text** | Press `⌃⇧T`, drag a box, and the recognized text is copied to the clipboard |
| **Extract Text tool** | Click a line or drag a box in the editor, or copy all of it |
| **QR codes and barcodes** | Contents are decoded as well. Links are never opened automatically |
| **View and edit** | Correct the text, then copy it or save it as a text file |
| **Searchable PDF** | Looks identical to your image, with selectable and searchable text |
| **Respects covers** | Text under a solid cover in the editor is never read |
| **Configurable** | Automatic or fixed language, line break handling and spelling correction |

Recognition runs on your Mac using Apple's Vision framework. Thai, Arabic and Malay are supported directly, and Arabic and Urdu are copied right to left. For Bengali, Hindi, Sinhala, Tamil and exact Urdu, which macOS cannot read, an optional reader based on open-source Tesseract can be installed with one script. See the [full language list](Features.md#text-recognition-in-your-language).

<p align="center">
  <img src="docs/images/languages.png" alt="Thai, Arabic, Malay, Bengali, Hindi, Urdu, Sinhala and Tamil, each shown as the picture and what CaptureDeck read" width="760">
</p>

---

## Screen recording

| | |
| --- | --- |
| **Source** | Full screen, a region, a window, or the same region as last time |
| **Video** | Native resolution, 15 to 120 fps, in HEVC, H.264 or ProRes |
| **Audio** | System sound and microphone, mixed into one track or recorded as two |
| **Presentation aids** | A highlight around the pointer, click ripples and shortcut labels, in colors you choose |
| **Edit** | Recordings open in Studio: trim, cut, speed, sound and music. Cut footage is removed from the saved file |
| **Export** | MP4, MOV or GIF, up to 4K, with the file size shown before you save |
| **Recovery** | If the app closes unexpectedly, your recording is offered back on the next launch |

Compact floating controls sit beside the Dock and stay out of the recorded video. You can pause, mute, restart or discard from them.

<p align="center">
  <img src="docs/images/recording-controls.png" alt="Floating recording controls with time, size, microphone level, pause, stop, start over and discard" width="300">
</p>

The menu bar icon shows the current state at a glance. While recording, only its red dot blinks.

<p align="center">
  <img src="docs/images/menubar.png" alt="Menu bar icon states: ready, recording with a red dot and timer, and paused" width="480">
</p>

---

## Settings

Settings has a sidebar with one page per area and search across every page (`⌘F`). Nothing changes until you press Apply. Options that can change mid-recording are marked "Applies while recording". The window follows light and dark appearance, like the editor. General includes an option to update CaptureDeck automatically from the latest GitHub release.

<p align="center">
  <img src="docs/images/settings.png" alt="CaptureDeck Settings: sidebar with search, and the Recording page" width="760">
</p>

---

## Details worth noting

**Labeled multi-display captures.** When you capture all screens at once, the displays are arranged on a dark glass backdrop with a "Screen 1", "Screen 2" label under each, so it is clear which monitor is which. The screenshots themselves are never drawn on. If you prefer displays joined edge to edge, that is a setting.

<p align="center">
  <img src="docs/images/displays.png" alt="Two displays captured together on a dark glass backdrop with labels" width="860">
</p>

**Quick crop.** A new capture opens with everything selected. Drag any edge inward and the image is cropped when you release. Undo restores it.

---

## Keyboard shortcuts

| Shortcut | Action | Shortcut | Action |
| --- | --- | --- | --- |
| `⌃⇧1` | Full screen | `⌃⇧6` | Fixed size |
| `⌃⇧2` | Region | `⌃⇧8` | Repeat last capture |
| `⌃⇧3` | Active window | `⌃⇧9` | All displays |
| `⌃⇧4` | Window or object | `⌃⇧S` | Scrolling window |
| `⌃⇧5` | Freehand | `⌃⇧0` | Show or hide the panel |
| `⌃⇧R` | Start or stop recording | `⌃⇧P` | Pause or resume recording |
| `⌃⇧T` | Capture Text (OCR) | | |

All shortcuts can be changed. The [User Guide](USER-GUIDE.md#14-shortcut-cheat-sheet) also lists the editor keys.

---

## Installation

1. Download **CaptureDeck.dmg** from the badge above or the [Releases](https://github.com/jhrahman/CaptureDeck/releases) page.
2. Drag the app to **Applications** and open it. The icon appears in the menu bar.
3. Optional: say yes when CaptureDeck asks about automatic updates (on its second launch), or enable **Update CaptureDeck automatically** in **Settings > General**.

Builds are not notarized yet, so macOS may show a warning on first launch. Right-click the app, choose **Open**, and confirm once. If there is no Open button, use **Open Anyway** in System Settings > Privacy & Security.

| Permission | Purpose |
| --- | --- |
| **Screen Recording** | Capturing and recording the screen |
| **Accessibility** | Scrolling capture, selecting parts of a window, key labels in recordings, and placing recording controls beside the Dock |
| **Microphone** | Only required if you record your voice |

New to CaptureDeck? The **[User Guide](USER-GUIDE.md)** covers everything step by step.

---

## Building from source

Requires macOS 13 or later and Swift 6 (Xcode or the Command Line Tools).

```sh
./scripts/test.sh                    # run the tests
./scripts/install-ocr-languages.sh   # optional: Bengali, Hindi, Sinhala, Tamil, exact Urdu
./scripts/build-app.sh               # build/CaptureDeck.app, universal
./scripts/package-release.sh         # dist/CaptureDeck.dmg, CaptureDeck.zip, SHA256SUMS.txt and update.json
```

A release must carry all four files: installed copies learn of it from `update.json`.

Run `./scripts/setup-dev-signing.sh` once so macOS keeps your permissions between builds.

---

## Architecture

CaptureDeck is split into small Swift modules so each can be tested in isolation. It is built on ScreenCaptureKit, AVFoundation, Vision, AppKit and SwiftUI, with no third-party packages.

```mermaid
flowchart TD
    App[CaptureDeck<br/>menu bar app]
    App --> CaptureEngine
    App --> EditorUI
    App --> SettingsUI
    App --> RecordingUI
    App --> Updates
    EditorUI --> EditorEngine
    EditorUI --> Settings
    EditorUI --> Platform
    EditorUI --> DesignSystem
    SettingsUI --> Settings
    SettingsUI --> Platform
    SettingsUI --> DesignSystem
    RecordingUI --> RecordingEngine
    RecordingUI --> DesignSystem
    CaptureEngine --> CoreModels
    EditorEngine --> CoreModels
    Settings --> CoreModels
    Platform --> CoreModels
```

<sub>Some direct dependencies on the lower modules are omitted for readability. <code>Package.swift</code> has the full list.</sub>

| Module | Responsibility |
| --- | --- |
| `CaptureEngine` | Screen grabbing, region picking, scroll stitching |
| `RecordingEngine` | Capture, audio, movie writing, trimming and export |
| `RecordingUI` | Floating controls and pointer effects |
| `StudioEngine`, `StudioUI` | The video editor: edit timeline maths, building and exporting the edited video, and the Studio window |
| `Cloud` | Uploading to S3-compatible storage and Google Drive, file naming. Foundation and CryptoKit only |
| `EditorEngine` | Document model, shapes, rendering, Adjust, Beautify, Auto-redact, background removal, projects, OCR, code reading, searchable PDF |
| `EditorUI` | Tabs, canvas, tools and the inspector in AppKit and SwiftUI |
| `Updates` | Release check, checksum and signature verification, and the safe swap. Foundation only |
| `Settings`, `SettingsUI` | A single registry of settings, and the window built from it |
| `Platform`, `DesignSystem`, `CoreModels` | System services, the brand, the editor's colors and dotted canvas, shared types |

Notable engineering details include stitching scroll captures by matching overlapping rows, live blur and pixelate previews while painting, and more than 1,300 tests, many of which drive the real editor with real mouse and key events, tool by tool, to catch focus and input bugs that unit tests miss.

The app is also light on resources: when idle it uses no CPU and about 20 MB of memory, and the editor redraws only the part of the image that changed.

The images in this README and in [Features](Features.md) are rendered by the app itself from sample data, using `README_SHOTS_DIR=docs/images ./scripts/test.sh --filter ReadmeShots`.

Brand artwork is in [`CaptureDeck-brand-assets`](CaptureDeck-brand-assets).

---

## Roadmap

Notarized builds, switching on Google Drive upload, WebP export (not yet supported for writing by macOS), and translations of the app.

## Contributing

Contributions are welcome. Please read the [contributing guide](CONTRIBUTING.md) first, including its [terms](CONTRIBUTING.md#contribution-terms).

## License

CaptureDeck is **source-available** under the [Apache License 2.0 with the Commons Clause](LICENSE). Because it restricts selling, it is not open source in the strict sense.

| Permitted | Requires the author's written permission |
| --- | --- |
| Use, including at work | Selling CaptureDeck or a modified copy |
| Read, modify and build the code | Charging for a product or service whose value comes entirely or mostly from CaptureDeck, including paid hosting or support |
| Share for free, keeping the license notice | Removing the license notice |
| Contribute back | |

This table is a summary only; the [LICENSE](LICENSE) file is authoritative.

## Author

Built by [Jahidur Rahman](https://github.com/jhrahman).
