<p align="center">
  <img src="docs/images/logo.svg" alt="CaptureDeck logo" width="128" height="128">
</p>

<h1 align="center">CaptureDeck</h1>

<p align="center">
  <b>Capture it. Mark it up. Record it. Hide what shouldn't leave your Mac.</b><br>
  A native screenshot and screen recording app for macOS, with an editor that does more than it needs to.
</p>

<p align="center">
  <a href="https://github.com/jhrahman/CaptureDeck/releases/latest/download/CaptureDeck.dmg">
    <img alt="Download the latest DMG" src="https://img.shields.io/github/v/release/jhrahman/CaptureDeck?display_name=tag&label=Download%20DMG&logo=apple&logoColor=white&style=for-the-badge&color=FF4D4F&labelColor=14213D">
  </a>
</p>

<p align="center">
  <img alt="Version 0.4.0" src="https://img.shields.io/badge/version-0.4.0-14213D">
  <img alt="macOS 13+" src="https://img.shields.io/badge/macOS-13%2B-lightgrey?logo=apple">
  <img alt="Swift 6" src="https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white">
  <img alt="Universal binary" src="https://img.shields.io/badge/Apple%20silicon%20%2B%20Intel-universal-success">
  <img alt="Tests" src="https://img.shields.io/badge/tests-700%2B-brightgreen">
  <a href="LICENSE"><img alt="License: Apache 2.0 with Commons Clause" src="https://img.shields.io/badge/license-Apache%202.0%20%2B%20Commons%20Clause-blue"></a>
</p>

<p align="center">
  <a href="Features.md"><b>✨ All features</b></a>&nbsp;&nbsp;·&nbsp;&nbsp;
  <a href="USER-GUIDE.md"><b>📖 User Guide</b></a>&nbsp;&nbsp;·&nbsp;&nbsp;
  <a href="#-whats-new">What's new</a>&nbsp;&nbsp;·&nbsp;&nbsp;
  <a href="#-screenshots">Screenshots</a>&nbsp;&nbsp;·&nbsp;&nbsp;
  <a href="#-text-recognition-ocr">OCR</a>&nbsp;&nbsp;·&nbsp;&nbsp;
  <a href="#-screen-recording">Recording</a>&nbsp;&nbsp;·&nbsp;&nbsp;
  <a href="#-shortcuts">Shortcuts</a>&nbsp;&nbsp;·&nbsp;&nbsp;
  <a href="#-install">Install</a>&nbsp;&nbsp;·&nbsp;&nbsp;
  <a href="#-build-it-yourself">Build</a>
</p>

<p align="center">
  <img src="docs/images/annotate.png" alt="The CaptureDeck editor with a highlight, numbered steps and a speech bubble on a revenue dashboard" width="860">
</p>

I started CaptureDeck as a weekend project because I kept opening a second app every time a screenshot needed an arrow or a blurred password. It has since grown into the tool I actually use all day. It lives in the menu bar, runs on your Mac, and has no account and no analytics. The only time it goes online is when you ask it to: to check for a new version, or to upload a picture.

## 🎬 CaptureDeck in action

<p align="center">
  <a href="https://jhrahman.github.io/CaptureDeck/tvc/">
    <img src="docs/tvc/poster.jpg" alt="CaptureDeck: Capture more. Explain better. Watch the three-minute film" width="860">
  </a>
</p>
<p align="center"><b>Capture more. Explain better.</b><br>
<a href="https://jhrahman.github.io/CaptureDeck/tvc/"><b>▶ Watch the 3-minute film</b></a> &nbsp;·&nbsp; <a href="docs/tvc/capturedeck-tvc.mp4">MP4 (29 MB)</a><br>
<sub>Everything on screen is the real app, running on made-up demo data.</sub></p>

<p align="center"><a href="Features.md"><b>✨ See every feature, with screenshots →</b></a></p>

---

## ✨ At a glance

<table>
  <tr>
    <td width="33%" valign="top">
      <h3>📸 Capture</h3>
      Region, window, full screen, freehand, fixed size, every display at once, or a whole scrolling page.
    </td>
    <td width="33%" valign="top">
      <h3>✏️ Edit</h3>
      Arrows, shapes, bubbles, steps, text, stamps, a ruler with real units, highlighter, spotlight, magnifier, crop, resize, color adjustments and background removal.
      <br><br><b>🔤 OCR</b> built in: copy text from the screen or a picture, in Thai, Arabic, Malay and more.
    </td>
    <td width="33%" valign="top">
      <h3>🎬 Record</h3>
      Screen, region or window, with system sound and microphone. Trim, check the size, then save.
    </td>
  </tr>
  <tr>
    <td valign="top">
      <h3>🙈 Hide</h3>
      Click a word to cover it, or let <b>Auto-redact</b> find emails, phone numbers, cards, keys and faces. All of it is read on your Mac.
    </td>
    <td valign="top">
      <h3>⚙️ Make it yours</h3>
      Searchable settings, your own shortcuts, file name templates, light and dark modes.
    </td>
    <td valign="top">
      <h3>🔒 Private</h3>
      No account. No analytics. Online only when you ask: updates and uploads.
    </td>
  </tr>
</table>

---

## 🆕 What's new

The editor has been rebuilt around **four tabs** (Annotate, Redact, Image, Beautify) and a panel on the right, so every tool fits. New on the `main` branch, arriving with the next release:

<table>
  <tr>
    <td width="50%" valign="top">
      <a href="Features.md#-beautify"><img src="docs/images/beautify.png" alt="Beautify: a screenshot on a gradient inside a window frame" width="100%"></a>
      <b>✨ Beautify.</b> Gradients, wallpapers, padding and shadow, with Mac, Windows, Linux, terminal and browser window frames. Pick <b>Social post</b>, <b>Square</b> or <b>Slide</b> and the shape is set for you.
    </td>
    <td width="50%" valign="top">
      <a href="Features.md#-redact-and-keep-secrets-safe"><img src="docs/images/auto-redact.png" alt="Auto-redact outlining an email, keys and a phone number" width="100%"></a>
      <b>🙈 Auto-redact.</b> Finds emails, phone numbers, card numbers, API keys and faces, then hides what you check in one undo step.
    </td>
  </tr>
  <tr>
    <td valign="top">
      <a href="Features.md#-remove-background-done-properly"><img src="docs/images/remove-background.png" alt="Remove background with Keep and Erase brushes" width="100%"></a>
      <b>🪄 Remove background.</b> Preview the cut-out, touch it up with a brush, soften the edge, then apply.
    </td>
    <td valign="top">
      <a href="Features.md#-measure-with-real-units"><img src="docs/images/measure.png" alt="Measure tool with rulers in millimetres, stamps and a turned rectangle" width="100%"></a>
      <b>📏 Measure and Stamp.</b> A ruler in px, mm, cm, in or ft with a movable label, stamps and emoji, and objects you can turn.
    </td>
  </tr>
</table>

| | |
| --- | --- |
| 🎚️ **Adjust** | Brightness, contrast, saturation, sharpness, presets and Invert, kept editable until you save |
| 💾 **Save menu** | PNG, JPEG, TIFF, **HEIC**, **AVIF**, a searchable PDF, and editable **`.deck` projects** that open from Finder |
| 📌 **Pin and share** | Pin a picture above every window, drag it out of the editor, share it, or upload it to imgbb |
| 🌏 **More languages** | OCR for Thai, Arabic and Malay, with Arabic and Urdu copied right to left. An optional reader adds Bengali, Hindi, Sinhala, Tamil and exact Urdu |
| 🔄 **Automatic updates** | A checkbox in **Settings > General**. Verified against the release's checksum and signature, and installed when the app is idle |

<p align="right"><a href="Features.md"><b>Every feature →</b></a></p>

---

## 📸 Screenshots

- **Captures what you point at.** The screen freezes first, and the window you are about to grab gets a red frame.
- **Scrolls for you.** Click a long page and it glides down (or sideways) on its own and stitches one tall or wide image. You choose the speed, and your pointer stays free to click **Done**.
- **Edits right away.** Every tool sits in one ribbon with its name under the icon. Add what you need, and pick any object later to move or restyle it from the small bar that floats beside it.
- **Selects smoothly.** Hold `⇧` for a square and `⌥` to draw from the center. Moving and resizing an area only repaints that area, so it stays fast on large screenshots.
- **Picks colors properly.** Right-click any color box to take a color from anywhere on screen, or type a HEX code. Recent colors are one click away. See HEX and RGB values, nudge the magnifier pixel by pixel with the arrow keys, or fill an area with the paint bucket, even with transparency.
- **Hides secrets.** Click words to blur, pixelate or cover them, or paint over anything with the redact brush. For real secrets, use a solid cover.

<p align="center">
  <img src="docs/images/hide.png" alt="Redact brush hiding an email with blur, an API key with a solid cover and a secret with pixelation" width="860">
</p>

---

## 🔤 Text recognition (OCR)

| | |
| --- | --- |
| ⚡ **Capture Text** | Press `⌃⇧T`, drag a box, and the words are on your clipboard |
| 🖱️ **Extract Text tool** | Click a line or drag a box in the editor, or copy it all |
| ▦ **QR codes and barcodes** | Their contents are read too. Links are never opened for you |
| 📝 **View and edit** | Correct the text, then copy it or save a text file |
| 🔎 **Searchable PDF** | Looks like your picture, with words you can search and select |
| 🙈 **Respects covers** | Text behind a solid cover in the editor is never read |
| 🌍 **Your way** | Automatic or chosen language, line breaks and spelling correction |

It runs on your Mac, using Apple's Vision framework. Thai, Arabic and Malay are read exactly, and Arabic and Urdu are copied right to left. For Bengali, Hindi, Sinhala, Tamil and exact Urdu, which macOS cannot read, an optional reader (open-source Tesseract) can be added with one script. See [all the languages](Features.md#-text-recognition-in-your-language).

<p align="center">
  <img src="docs/images/languages.png" alt="Thai, Arabic, Malay, Bengali, Hindi, Urdu, Sinhala and Tamil, each shown as the picture and what CaptureDeck read" width="760">
</p>

---

## 🎬 Screen recording

<p align="center">
  <img src="docs/images/review.png" alt="Reviewing a recording: the video, one timeline with two trim handles, typed start and end times, format and file size" width="860">
</p>

| | |
| --- | --- |
| 🖥️ **What** | A full screen, a region, a window, or the same region as last time |
| 🎞️ **Picture** | Native resolution, 15 to 120 fps, in HEVC, H.264 or ProRes |
| 🔊 **Sound** | The Mac's sound and your microphone, in one track or two |
| 🖱️ **Teaching aids** | A circle around the pointer, click ripples and shortcut labels, in your colors |
| ✂️ **Trim** | One timeline, or type exact times. **Exact cut** removes trimmed footage completely |
| 💾 **Save** | MP4, MOV or GIF, with the file size shown before you save |
| 🛟 **Safety** | If the app closes unexpectedly, your recording is offered back |

Small floating controls sit beside the Dock and stay out of your video. You can pause, mute, start over or discard.

<p align="center">
  <img src="docs/images/recording-controls.png" alt="Floating recording controls with time, size, microphone level, pause, stop, start over and discard" width="300">
</p>

The menu bar icon shows what is happening at a glance. While recording, only its red dot blinks.

<p align="center">
  <img src="docs/images/menubar.png" alt="Menu bar icon states: ready, recording with a red dot and timer, and paused" width="480">
</p>

---

## ⚙️ Settings you can actually find

A solid sidebar with a page for each area, search across every page (`⌘F`), and nothing changes until you press **Apply**. Settings that can change while you record are marked **Applies while recording**. The window follows light and dark mode, like the editor. **General** has a checkbox to **update CaptureDeck automatically** from the latest GitHub release.

<p align="center">
  <img src="docs/images/settings.png" alt="CaptureDeck Settings: sidebar with search, and the Recording page" width="760">
</p>

---

## 💛 Two small things I like

**Multi display captures label themselves.** Grab all your screens at once and the displays are set apart on a dark glass backdrop with a "Screen 1", "Screen 2" label under each one, so nobody has to guess which monitor is which. The screenshots themselves are never drawn on, and it is a setting if you would rather have them joined edge to edge.

<p align="center">
  <img src="docs/images/displays.png" alt="Two displays captured together on a dark glass backdrop with labels" width="860">
</p>

**Quick crop.** A new capture opens with everything selected. Drag any edge inward and it crops when you let go. Undo brings it back.

---

## ⌨️ Shortcuts

| Shortcut | Action | Shortcut | Action |
| --- | --- | --- | --- |
| `⌃⇧1` | Full screen | `⌃⇧6` | Fixed size |
| `⌃⇧2` | Region | `⌃⇧8` | Repeat last capture |
| `⌃⇧3` | Active window | `⌃⇧9` | All displays |
| `⌃⇧4` | Window or object | `⌃⇧S` | Scrolling window |
| `⌃⇧5` | Freehand | `⌃⇧0` | Show or hide the panel |
| `⌃⇧R` | **Start / stop recording** | `⌃⇧P` | **Pause / resume recording** |
| `⌃⇧T` | **Capture Text (OCR)** | | |

All of these can be changed. The [User Guide](USER-GUIDE.md#14-shortcut-cheat-sheet) also lists the editor keys.

---

## 📦 Install

1. Grab **CaptureDeck.dmg** from the badge above or the [Releases](https://github.com/jhrahman/CaptureDeck/releases) page.
2. Drag the app to **Applications** and open it. The icon shows up in your menu bar.
3. Optional: in **Settings > General**, switch on **Update CaptureDeck automatically** to stay on the latest release.

It is not notarized yet, so macOS may complain on first launch. Right click the app, choose **Open**, and confirm once. If there is no Open button, use **Open Anyway** in System Settings > Privacy & Security.

| Permission | Why |
| --- | --- |
| **Screen Recording** | So it can capture and record the screen |
| **Accessibility** | For scrolling capture, picking parts of a window, key labels in recordings, and placing the recording controls beside the Dock |
| **Microphone** | Only if you record your voice |

New here? The **[User Guide](USER-GUIDE.md)** walks you through everything.

---

## 🛠️ Build it yourself

You need macOS 13+ and Swift 6 (Xcode or the Command Line Tools).

```sh
./scripts/test.sh              # run the tests
./scripts/install-ocr-languages.sh   # optional: Bengali, Hindi, Sinhala, Tamil, exact Urdu
./scripts/build-app.sh         # build/CaptureDeck.app, universal
./scripts/package-release.sh   # dist/CaptureDeck.dmg and CaptureDeck.zip
```

Tip: run `./scripts/setup-dev-signing.sh` once, so macOS keeps your permissions between builds.

---

## 🧩 Under the hood

Twelve small Swift modules, so each part can be tested alone. It is built on ScreenCaptureKit, AVFoundation, Vision, AppKit and SwiftUI, with no third-party packages.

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

<sub>Some direct links to the lower modules are left out to keep the picture readable. <code>Package.swift</code> has the full list.</sub>

| Module | What lives there |
| --- | --- |
| `CaptureEngine` | Screen grabbing, region picking, scroll stitching |
| `RecordingEngine` | Capture, audio, movie writing, trimming and export |
| `RecordingUI` | Floating controls, pointer effects, review and trim |
| `EditorEngine` | Document model, shapes, rendering, Adjust, Beautify, Auto-redact, background removal, projects, OCR, code reading, searchable PDF |
| `EditorUI` | Tabs, canvas, tools and the inspector in AppKit and SwiftUI |
| `Updates` | Release check, checksum and signature verification, and the safe swap. Foundation only |
| `Settings`, `SettingsUI` | One registry of settings, and the window built from it |
| `Platform`, `DesignSystem`, `CoreModels` | System services, the brand, the editor's colors and dotted canvas, shared types |

The parts I enjoyed most: stitching scroll captures by matching overlapping rows, live blur and pixelate previews while you paint, and tests that drive the real editor with real mouse and key events, tool by tool, to catch the focus and input bugs unit tests miss. There are more than 700 of them.

It is also light on your Mac: idle, the app uses no CPU and about 20 MB of memory, and the editor redraws only the part of the picture that changed.

The pictures in this README and in [Features](Features.md) are drawn by the app itself, from made-up data, by `README_SHOTS_DIR=docs/images ./scripts/test.sh --filter ReadmeShots`.

Brand artwork lives in [`CaptureDeck-brand-assets`](CaptureDeck-brand-assets).

---

## 🗺️ Next up

Notarized builds, a shelf of recent captures, WebP export (macOS cannot write it yet), and upload to Google Drive.

## 🤝 Contributing

Contributions are welcome. Read the [contributing guide](CONTRIBUTING.md) first, including its [terms](CONTRIBUTING.md#contribution-terms).

## 📄 License and author

CaptureDeck is **source-available** under the [Apache License 2.0 with the Commons Clause](LICENSE). Because it limits selling, it is not "open source" in the usual sense.

| You may | You may not, without the author's written permission |
| --- | --- |
| ✅ Use it, including at work | ❌ Sell CaptureDeck or a modified copy |
| ✅ Read, change and build the code | ❌ Charge for a product or service whose value comes entirely or mostly from CaptureDeck, including paid hosting or support |
| ✅ Share it for free, keeping the license notice | ❌ Remove the license notice |
| ✅ Contribute back | |

This table is only a summary; the [LICENSE](LICENSE) is what applies.

Built by [Jahidur Rahman](https://github.com/jhrahman).
