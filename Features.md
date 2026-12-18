<p align="center">
  <img src="docs/images/logo.svg" alt="CaptureDeck logo" width="96" height="96">
</p>

<h1 align="center">CaptureDeck Features</h1>

<p align="center">
  <b>Capture, annotate, beautify, redact and record on macOS.</b><br>
  A complete overview of what CaptureDeck can do, with screenshots from the app.
</p>

<p align="center">
  <a href="README.md">Back to the README</a>&nbsp;&nbsp;·&nbsp;&nbsp;
  <a href="USER-GUIDE.md"><b>User Guide</b></a>&nbsp;&nbsp;·&nbsp;&nbsp;
  <a href="https://github.com/jhrahman/CaptureDeck/releases/latest/download/CaptureDeck.dmg">Download</a>
</p>

<p align="center">
  <img alt="macOS 13+" src="https://img.shields.io/badge/macOS-13%2B-lightgrey?logo=apple">
  <img alt="Universal" src="https://img.shields.io/badge/Apple%20silicon%20%2B%20Intel-universal-success">
  <img alt="Runs on your Mac" src="https://img.shields.io/badge/runs-on%20your%20Mac-1D87A9">
  <img alt="No analytics" src="https://img.shields.io/badge/analytics-none-informational">
</p>

> This page describes **version 0.5.3**.

<p align="center">
  <img src="docs/images/annotate.png" alt="The CaptureDeck editor: tabs for Annotate, Redact, Image and Beautify, a tool ribbon, and a dashboard with numbered steps, a highlight and a speech bubble" width="900">
</p>

---

## Contents

| | | |
| --- | --- | --- |
| [Capture](#capture) | [Annotate](#annotate) | [Redact](#redact-and-keep-secrets-safe) |
| [Image tools](#image-tools) | [Beautify](#beautify) | [Text recognition](#text-recognition-in-your-language) |
| [Save, share and pin](#save-share-and-pin) | [Record](#record-your-screen) | [Settings and updates](#settings-and-updates) |
| [Cloud upload](#cloud-upload) | [Studio](#studio-video-editor) | [Privacy](#privacy) |
| [Shortcuts](#shortcuts) | [Requirements](#requirements) | [Menu bar panel](#menu-bar-panel) |

---

## Capture

Nine capture modes are available from the menu bar, a floating panel or a hotkey. The screen freezes first, and the window you are about to capture is outlined in red.

| Mode | What it does | Key |
| --- | --- | --- |
| **Full screen** | The display under the pointer | `⌃⇧1` |
| **Region** | Drag a box. `⇧` makes it square, `⌥` draws from the center | `⌃⇧2` |
| **Active window** | The frontmost window | `⌃⇧3` |
| **Window or object** | Point at a window or a part of one | `⌃⇧4` |
| **Freehand** | Draw around any shape | `⌃⇧5` |
| **Fixed size** | A saved size, such as 1280 × 720 | `⌃⇧6` |
| **Repeat last** | The same area again | `⌃⇧8` |
| **All displays** | Every screen at once, each one labeled | `⌃⇧9` |
| **Scrolling window** | Scrolls down or sideways automatically and stitches one long image | `⌃⇧S` |

<table>
  <tr>
    <td width="50%" valign="top">
      <h4>Scrolling capture</h4>
      Click a long page and it scrolls on its own, then joins the pieces into one tall or wide image. You choose the speed, and the pointer stays free to click <b>Done</b>.
    </td>
    <td width="50%" valign="top">
      <h4>Labeled displays</h4>
      When you capture all screens, each is placed on a dark backdrop with "Screen 1", "Screen 2" beneath it, so it is clear which monitor is which.
    </td>
  </tr>
</table>

<p align="center">
  <img src="docs/images/displays.png" alt="Two displays captured together on a dark glass backdrop with labels" width="760">
</p>

**Quick crop.** A new capture opens with everything selected. Drag any edge inward and the image is cropped when you release. Undo restores it.

---

## Annotate

Four tabs keep every tool in view: **Annotate**, **Redact**, **Image** and **Beautify** (`⌘1` to `⌘4`). `Select`, `Area` and `Lasso` stay pinned at the left of every tab, and choosing a tab never arms a drawing tool by accident.

| Group | Tools |
| --- | --- |
| **Shapes** | Rectangle, rounded rectangle, ellipse, with `⇧` for squares and circles |
| **Lines** | Line, arrow, double arrow, with six end styles, dashes and `⇧` to snap. **Curved arrow** (New, `⇧A`): drag once to draw an already-bent arrow, then drag its middle point to shape it. Double-click any line or arrow to add more points, and double-click a point to remove it |
| **Mark up** | Pencil (smoothed), highlighter, paint bucket. **Smart Marker** (New, `⇧H`): drag across words and they are highlighted neatly, one bar per line, hugging the letters |
| **Text** | Text, speech bubble, oval bubble, with any installed font, sizes and alignment. **Text styling**: underline, strikethrough, a letter outline in any color, a shadow, and extra space between lines and letters |
| **Numbering** | Step numbers 1, 2, 3 and letters A, B, C that renumber when you delete one |
| **Focus** | Spotlight dims everything but an area. Magnifier adds a zoom lens |
| **Stamp** | A check, a flag, any of 300+ searchable emoji in 10 categories, or your own images. Recent and quick rows, skin tones, and drag, paste or add your own pictures. Click to place, drag to size |
| **Measure** | A ruler that reads distances in px, pt, mm, cm, in, ft or m |
| **Looks for lines and shapes** | A **hand-drawn** look for lines and arrows (a slight bend and a second pass, always the same for the same arrow), and an **outline band** around lines, arrows, rectangles and ellipses so they stay visible on any background |

<p align="center">
  <img src="docs/images/measure.png" alt="The Measure tool: rulers reading 90.0 mm and 186 mm, stamps, a turned rectangle, and the unit buttons in the options bar" width="900">
</p>

### Measure with real units

- **Set scale.** Drag over something whose real size you know, such as a card or a ruler, and enter its length. Every ruler then reads in real units.
- **Instant estimates.** Before you calibrate, each unit is an estimate based on your screen's resolution, shown as **≈ 1.00 in**.
- **Movable labels.** Drag a label anywhere. A thin leader line keeps it tied to its ruler.

### Rotate, resize and restyle

- **Rotate any object** with the round handle above it. `⇧` snaps to 15°. Resizing a rotated object follows its own edges.
- **Size means size.** Changing Size on a stamp, number or text resizes the object itself, and text boxes grow to fit their content.
- **Select anything.** With any drawing tool, the cursor becomes a hand over an object. Hold `⌘` to do the same with the freehand tools.
- **Work faster.** `⌥`-drag copies an object, `⇧` or `⌥` with the arrow keys nudges by 10, `⌘A` selects every object, and dragging inside a selected box moves it.
- **Everything stays an object** until you save, so you can move, restyle, reorder or delete it later. Every change is a single undo step.

---

## Redact and keep secrets safe

Four ways to hide information, from quick to thorough. For passwords, keys and account numbers, choose **Solid**: blurred or pixelated text can sometimes be reconstructed, while a solid cover reveals nothing.

| Tool | Best for |
| --- | --- |
| **Hide Text** (`W`) | Click a word to cover it. Drag across several, or `⌥`-click a whole line |
| **Redact brush** (`E`) | Paint over anything, with live blur, pixelate or solid |
| **Blur** (`B`) and **Pixelate** (`X`) | Drag a box over a region |
| **Erase** (`⇧X`) | Drag over text or an object and the spot is filled with the background around it, gradients included. The Redact brush, Hide Text and Auto-redact can also hide with **Erase** |
| **Auto-redact** (`⇧E`) | Finds keys, passwords, emails, phone numbers, IDs and faces for you |

<p align="center">
  <img src="docs/images/auto-redact.png" alt="Auto-redact: an email, two keys and a phone number outlined on the picture and listed in the panel, ready to hide with a solid cover" width="900">
</p>

### Auto-redact

Auto-redact reads the image on your Mac and outlines what looks private. Review the list, deselect anything you want to keep, choose **Blur**, **Pixelate** or **Solid**, and press **Hide**. The whole operation is one undo step, and every cover is a normal object you can still move or delete.

| Detects | How |
| --- | --- |
| **Emails** | Pattern matching on the recognized words |
| **Phone numbers** | Including numbers split across several words, such as `+46 70 123 45 67`, and international formats |
| **Cards & bank** | Card numbers that pass the Luhn check (so an order number is not mistaken for a card), IBANs that pass their check digits, crypto wallet addresses, and CVV, expiry and account numbers written next to their label |
| **Keys & secrets** | About 50 known formats (Google, AWS, GitHub, GitLab, Slack, Stripe, OpenAI, Anthropic, npm, Twilio, SendGrid and more), web tokens, private key blocks, `Authorization` headers, passwords inside web addresses, and long random-looking strings that match no known format |
| **Passwords** | The value next to or under a *Password*, *PIN*, *Passcode* or *Recovery code* label, and `PASSWORD=` style lines |
| **Usernames** | Values next to a *Username* label, `@handles`, names in a shell prompt (`maya@MacBook-Pro`) and in home-folder paths (`/Users/maya`) |
| **IP & MAC** | IPv4, IPv6 and MAC addresses (loopback and `0.0.0.0` are skipped) |
| **ID numbers** | US Social Security numbers, and passport, tax and national ID numbers and dates of birth written next to their label |
| **Faces** | Apple's face detector, covered with a single round patch |
| **Names** | Off by default, since any capitalized words can look like a name |
| **Addresses** | Street addresses. Off by default |

Each finding says why it was flagged ("Google API key", "Next to 'Password'"), so you can decide quickly. Text is matched after fixing common reading slips (a `q` read as `ą`, curly quotes, look-alike letters), and a label's value is found even when it sits on the line below it, as in a form or a key dialog. Lines that look like a misread key are read a second time, magnified. Nothing leaves your Mac.

<p align="center">
  <img src="docs/images/hide.png" alt="Redact brush hiding an email with blur, an API key with a solid cover and a secret with pixelation" width="900">
</p>

---

## Image tools

The **Image** tab holds everything that changes the whole image.

| | |
| --- | --- |
| **Crop, rotate, flip** | Crop to a selection, rotate by 90° or any angle, or flip |
| **Resize and canvas** | Resize by pixels or percent, or grow the canvas from any anchor |
| **Adjust** | Brightness, contrast, saturation, sharpness, presets (Vivid, Mono, Warm) and Invert, all with a live preview |
| **Remove BG** | Cut out the main subject of a photo |
| **Extract Text** and **Pick Color** | Copy words from the image, or read any pixel's HEX and RGB value |

<p align="center">
  <img src="docs/images/adjust.png" alt="Adjust: a landscape with brightness, contrast, saturation and sharpness sliders in the panel, and a Compare with original button" width="900">
</p>

**Adjust never modifies your pixels.** Changes are applied when you copy or save, sliders stay smooth even on large images, and **Compare with original** shows the before state in one click.

### Remove background

Background removal works as a session, as in photo editors: nothing changes until you press **Apply**.

<p align="center">
  <img src="docs/images/remove-background.png" alt="Remove background: the subject over a checkerboard, with Keep and Erase brushes, a soften slider and a fill choice in the panel" width="900">
</p>

1. **Detect.** The subject is found on your Mac. Nothing is uploaded.
2. **Compare.** Switch between the result and the original.
3. **Refine.** Paint **Keep** or **Erase** where the detection was wrong. `⌥` swaps the two.
4. **Soften** the edge, and choose **Transparent** or a **color** behind the subject.
5. **Apply.** One undo step restores the background.

---

## Beautify

Prepare a screenshot for sharing with a background, padding, rounded corners, a shadow and a window frame. The canvas shows exactly what Copy and Save will produce, and your original is never modified.

<p align="center">
  <img src="docs/images/beautify.png" alt="Beautify: a screenshot on a sunset gradient inside a Mac window, with looks along the top and use cases, backgrounds and window frames in the panel" width="900">
</p>

| | |
| --- | --- |
| **One-click looks** | Plain, Clean, Ocean, Sunset, Violet, Mono, Dawn, Mint. You can save your own |
| **Best for** | **Social post** (16:9), **Square** (1:1), **Docs and tutorials**, **Slide**, **Clean edge**: shape, spacing and frame are set for you |
| **Backgrounds** | Gradients, solid colors, soft wallpapers, or your own image |
| **Space** | None, Tight, Cozy, Roomy, with fine control over padding and corners |
| **Shadow** | Off, Soft, Medium, Strong |
| **Shape** | As is, 1:1, 4:3, 16:9, 3:4, with the exact output size shown |

### Window frames

<p align="center">
  <img src="docs/images/window-frames.png" alt="The same screenshot in a macOS, Windows 11, Ubuntu, terminal, browser and dark macOS window frame, each on its own background" width="900">
</p>

Frames are available for **macOS** (light and dark), **Windows 11** (light and dark), **Linux / Ubuntu** (light and dark), **Terminal**, and **Browser** (light and dark, with an address bar). The window title and address are editable.

---

## Text recognition in your language

Press `⌃⇧T`, drag a box, and the text is copied to your clipboard. You can also use **Extract Text** inside the editor. Recognition runs on your Mac.

| | |
| --- | --- |
| **Capture Text** | From the screen straight to the clipboard |
| **Extract Text tool** | Click a line or drag a box in the editor, or copy all of it |
| **QR codes and barcodes** | Decoded as well. Links are never opened automatically |
| **View and edit** | Correct the text, then copy it or save it as a text file |
| **Searchable PDF** | Looks identical to your image, with searchable and selectable text |
| **Respects covers** | Text under a solid cover is never read |
| **Translate** | Translate the recognised text into another language. **Automatic** by default: it uses Apple's translator on your Mac when the language is already installed, and otherwise translates online, so there is never a download to wait for. You can also choose **On this Mac only** or **Online only**. The language is detected for you, and numbers and blank lines are left as they were |
| **Replace text in the picture** | Erases each line of text and writes its translation in the same place, as normal text objects you can edit. One Undo puts the original back |

<p align="center">
  <img src="docs/images/languages.png" alt="Eight languages read by CaptureDeck: Thai, Arabic, Malay, Bengali, Hindi, Urdu, Sinhala and Tamil, each shown as the picture and what was read" width="820">
</p>

### Languages

<table>
  <tr>
    <th align="left">Read by macOS</th>
    <th align="left">Read by the optional reader</th>
  </tr>
  <tr>
    <td valign="top">English, French, Italian, German, Spanish, Portuguese, Chinese, Cantonese, Korean, Japanese, Russian, Ukrainian, Vietnamese, Turkish, Indonesian, Czech, Danish, Dutch, Norwegian, Polish, Romanian, Swedish, and <b>Thai</b>, <b>Arabic</b> and <b>Malay</b>, which were recognized exactly in our checks.</td>
    <td valign="top"><b>Bengali</b>, <b>Hindi</b>, <b>Sinhala</b> and <b>Tamil</b>, which macOS cannot read, and <b>Urdu</b> exactly (macOS reads it as Arabic, with some letters wrong). Run <code>scripts/install-ocr-languages.sh</code> once. It requires Homebrew and adds about 12 MB.</td>
  </tr>
</table>

- **Correct right-to-left handling.** Arabic and Urdu are copied from the right-hand end of each line, in the correct word order.
- **Automatic or chosen.** Automatic mode detects these scripts by itself. Choose a language in Settings if an image is misread.
- **Clear messages.** If you choose a language whose reader is not installed, CaptureDeck says what is missing instead of failing silently.

---

## Capture history
Every screenshot is kept, so you can find it again, search it and keep editing it.

| | |
| --- | --- |
| **Where** | **History** in the menu bar panel (`⌃⇧H`), or **Recent** for the latest few |
| **Find** | A grid of thumbnails with search by name, and by the text inside the picture if you turn that on |
| **Edit again** | Close an editor and your annotations are saved with the capture. Open it from the history and they are all still objects you can change |
| **Use** | Right-click for Open in Editor, Copy Image, Copy File, **Copy Text from Picture**, **Pin to Screen**, Save As, **Duplicate**, Open with Default App, Show in Finder, **Copy File Path**, Upload and Delete. Or drag the picture into another app |
| **Limits** | Most captures, how many days, and how much disk space. The oldest go first, and the newest capture is always kept |
| **Hidden details** | If you blurred, covered or erased something, only the finished picture is kept, so what you hid cannot be brought back. You can change this |
| **Control** | Settings → History: turn it off, keep edits or not, the limits, the menu list, the shortcut. **Clear history** is in the history window |

## Save, share and pin

<table>
  <tr>
    <td width="52%" valign="top">
      <img src="docs/images/save-menu.png" alt="The Save menu: format buttons for PNG, JPEG, HEIC, AVIF, TIFF, Project and PDF, a quality slider, and Save As and Save JPEG buttons" width="100%">
    </td>
    <td width="48%" valign="top">
      <h4>A compact Save menu</h4>
      Choose the format with a button, see the real file size, set the quality, and save into your folder or pick another location. <b>Project</b> and <b>PDF</b> sit beside the image formats.
    </td>
  </tr>
</table>

| | |
| --- | --- |
| **Formats** | PNG, JPEG, TIFF, and **HEIC** and **AVIF** where your Mac can write them |
| **Editable projects** | A `.deck` file keeps every annotation, adjustment and Beautify setting editable. Double-click it in Finder, and `⌘S` saves back to it. It also keeps the original image, so CaptureDeck warns you before you save one that hides details: share the image, not the project |
| **Searchable PDF** | A page that looks like your image, with searchable text |
| **Pin to screen** | Float an image above every window. Double-click to close, scroll to resize, right-click for opacity |
| **Drag out** | Drag the finished image from the editor into Finder, Mail or any app |
| **Share** | The macOS share sheet, Show in Finder, Copy file path |
| **Cloud upload** | Upload to any **S3-compatible** storage and copy the link (**Google Drive** is not switched on in this build yet). See [Cloud upload](#cloud-upload) |
| **imgbb upload** | Optional. Uses your own API key (stored in the Keychain) and only when you press **Upload**. You choose when the link expires |
| **Copy** | The image, or only the selected area, with Beautify and Adjust applied |

---

## Cloud upload

> **Google Drive is not switched on in version 0.5.3.** The code is in place and will work once the app has a Google client ID. S3-compatible storage works now.

Send a screenshot to your own storage and get a link on the clipboard. Nothing is uploaded unless you press **Upload**, or turn on automatic upload yourself.

| | |
| --- | --- |
| **Where** | **S3-compatible storage** (Amazon S3, Cloudflare R2, MinIO, DigitalOcean Spaces, Backblaze B2 and others), or **Google Drive**. Choose in **Settings → Cloud Upload** |
| **How** | The **Upload** button on the capture preview, **Upload** in the history menu, and **Upload to** in the editor's Share menu. Automatic upload after each capture is off by default |
| **File names** | A template such as `{yyyy}/{MM}/{dd}/{app}-{random}`. `{date} {time} {timestamp} {unix} {app} {window} {kind} {random} {uuid}` and more. A `/` makes folders. A random part is added when a name could repeat, so an upload never replaces an earlier file |
| **Format** | The same as saving, or choose PNG, JPEG, HEIC, AVIF or TIFF with a quality, just for uploads |
| **S3 details** | Endpoint, region, bucket, an optional public address, an optional **public-read** setting, and **Test connection**. Keys are kept in the Keychain |
| **Google Drive** | Connect your Google account with one click. CaptureDeck only sees files it creates itself, and puts them in a folder you name. Links are private unless you choose "anyone with the link" |
| **Large files** | A file is sent from disk in pieces, so a long recording does not fill memory |

---

## Studio: video editor

<p align="center">
  <img src="docs/images/studio.png" alt="Studio with its tool strip, preview, Text panel and timeline" width="860">
</p>

A video editor in its own window, for any recording or video file. Open it from the menu bar panel (**Studio**), with `⌃⇧V`, by dropping a video on it, or with Finder's **Open With**. With no video open, **Try it with a sample** loads a short clip so every control can be explored.

| | |
| --- | --- |
| **Timeline** | A ruler, pictures along the video, clips, what was cut out (hatched, click to put it back), speed changes, trim handles and a playhead. Zoom in with a pinch or the buttons; drag the ruler to move along. Guides snap to cuts, splits and zooms, flags show markers, and rows show zooms, labels and captions |
| **Several clips** | Add videos and pictures (**Add Media**, or drop them on the window or the timeline), drag clips to reorder them, and move split pieces around. Everything stays with its clip. A moved file can be located again |
| **Crop and shape** | Drag a crop box, rotate, flip and straighten, choose Fit, Fill or Stretch, zoom and position, and fill the space around with black, a colour or a blur. Video shapes 16:9, 9:16, 1:1, 4:5, 4:3, 3:4, 2:3, 21:9, sizes for YouTube, Instagram, TikTok, Facebook, Snapchat, LinkedIn, X and Pinterest, or your own |
| **Adjust** | Filters and sliders for exposure, brightness, contrast, highlights, shadows, saturation, vibrance, warmth, tint, sharpen, blur and vignette, live while the video plays |
| **Transitions** | Dissolve, through black or white, slide, push, wipe and zoom between clips, played as soon as you pick one (with a single clip, the video is split at the playhead first), and fades at the start and end. Sound cross-fades with them |
| **Speed** | 0.25× to 10×, for one clip or all, with **smooth slow motion** and a choice to keep voice pitch |
| **Remove background** | Keeps people (live) or any subject (macOS 14+, one pass through the video), with a colour, blur, picture or nothing behind. A see-through result needs MOV |
| **Erase** | Draw a box over a logo, watermark or popup: fill it from its surroundings, take the background from other moments, or blur, pixelate or cover it. A box can follow a moving object |
| **Freeze** | Hold a picture for two seconds or more (`F`) |
| **Edit** | **Split**, **Delete** and **Freeze** beside Play: split at the playhead, delete a clip (later footage closes the gap), **trim** by dragging either end of the video or of a clip, or with `I` and `O` |
| **Undo** | Every change is undone step by step, with no limit. **History** (`⌘Y`) lists every change and jumps back to any of them |
| **Feedback** | A message over the picture says what each action did, with **Undo**, or why it could not be done. The clip an action will affect is outlined on the timeline |
| **Safe** | Your original file is never changed. Edits are saved for each video and come back when you open it again |
| **Export** | One button, or pick where it is going (YouTube, Reels and TikTok, Instagram, LinkedIn, X, small file, GIF). Format, size and quality are under **Advanced**. **MP4**, **MOV** or **GIF**, with progress and cancel. An unedited video is copied as it is. **Replace original** saves over the opened file after asking, and moves the old one to the Trash |
| **Keys** | `Space` play, `J` `K` `L` backwards, stop, forwards, `←` `→` one frame (`⇧` one second), `⌥←` `⌥→` move a clip, `S` split, `Delete` remove, `M` mute, `F` freeze, `C` crop, `T` add a title, hold `\` to see the original colours, `⌘I` add media, `⌘Y` history, `⌘Z` undo, `⌘E` export, `⌘O` open, `⌘V` paste a copied video. Every action is also in the menu bar |
| **Background** | Put the video on a gradient, wallpaper or solid colour, with padding, rounded corners, a shadow and a Mac, Windows, Linux, browser or terminal window bar. Eight ready-made looks, and square, 16:9 or other shapes |
| **Pointer** | With **Edit in Studio before saving** on, the pointer is recorded apart from the picture, so you can make it bigger, hide it or add a click ripple afterwards. Only where it was and where you clicked is kept, never what you typed |
| **Zoom** | **Zoom on clicks** magnifies the screen around each recorded click and eases back out; add a zoom at the playhead by hand, and choose 1.5×, 2×, 3× or 4× for each one |
| **Camera** | Record the camera along with the screen (Settings > Recording > Camera). It is saved as its own video, so Studio can move it to any corner, resize it, make it a circle or rounded, mirror it or hide it. It follows your cuts and speed changes |
| **Text and pictures** | Titles, subtitles, lower thirds, callouts and labels in any installed font, with colour, panel, outline, shadow and alignment. Fade, slide, pop, blur or typewriter in and out. Lay a logo or picture on top with its own opacity. Drag them on the preview (they snap to the middle and thirds), resize by the corner, double-click to type, and retime them on the timeline |
| **Captions** | **Make captions** writes down what is said, on this Mac, or open an `.srt` or `.vtt` file. Edit, divide, join and retime lines, choose their place, size and style, draw them on the picture or not, and save `.srt` or `.vtt` that matches the edited video |
| **Sound lanes** | A lane for each sound track (a recording's Mac sound and microphone separately) with mute and volume, per-clip volume and mute (`M`), and fades dragged on the timeline |
| **Music lane** | Add music or a voice-over, drag to move it, drag its ends to trim, repeat it, set its volume and fades |
| **Size** | Save at the original size, 480p, 720p, 1080p, 2K or 4K (a size above your video's is marked upscaled). The picture size, length and file size are shown before you save, in the Export panel and the Save dialog |
| **After exporting** | Show in Finder, **Copy** the file (to paste into a chat or email), or **Upload** to your cloud destination |

A recording you have just made opens in Studio: trim, cut and speed it up, see the file size, then **Save** it into your recordings folder, **Save As** somewhere else, or **Delete** it. Close the window and you can keep it for later. Studio opens with Edit in Studio before saving on (the default); turn it off to save straight to the folder.

---

## Record your screen

| | |
| --- | --- |
| **Source** | A full screen, a region, a window, or the same region as last time |
| **Video** | Native resolution, 15 to 120 fps, in HEVC, H.264 or ProRes |
| **Audio** | System sound and microphone, mixed into one track or recorded as two |
| **Presentation aids** | A highlight around the pointer, click ripples and shortcut labels, in colors you choose |
| **Edit** | Recordings open in [Studio](#studio-video-editor): trim, cut, speed, sound and music. Cut footage is removed from the saved file |
| **Export** | MP4, MOV or GIF, up to 4K, with the file size shown before you save |
| **Recovery** | If the app closes unexpectedly, your recording is offered back |
| **While recording** | `⌃⇧M` adds a **marker**, `⌃⇧Z` flags **zoom here**, `⌃⇧D` turns the pointer into a **pen** (drawings fade after a few seconds), `⌃⇧S` takes a **screenshot** without stopping. Markers show as flags on Studio's timeline (`[` and `]` jump between them), each zoom flag becomes a zoom you can still change, and each drawing becomes one you can move, resize or remove. Needs Edit in Studio before saving |

<p align="center">
  <img src="docs/images/recording-controls.png" alt="Floating recording controls" width="280">&nbsp;&nbsp;&nbsp;
  <img src="docs/images/menubar.png" alt="Menu bar icon states: ready, recording and paused" width="420">
</p>

Compact floating controls sit beside the Dock and stay out of your video. You can pause, mute, restart or discard from them. The menu bar icon shows the current state at a glance.

---

## Menu bar panel

<p align="center">
  <img src="docs/images/menu-panel.png" alt="The CaptureDeck menu bar panel" width="380">
</p>

| | |
| --- | --- |
| **Capture** | A tile for each mode with its key; with the panel open, the key alone starts it |
| **Record** | Full screen, region, window or the last region |
| **Recent** | Your latest captures and videos |
| **Tools** | Editor, Studio, History, edit or pin the clipboard, and open a file |
| **While recording** | The time, pause, stop, start over and screenshots. The panel is left out of the video |
| **Footer** | Capture panel, capture sound, system, light or dark, Settings and Quit |

---

## Settings and updates

<p align="center">
  <img src="docs/images/settings.png" alt="CaptureDeck Settings: a sidebar with search and the Recording page" width="760">
</p>

- **Easy to navigate.** A sidebar with one page per area, search across every page (`⌘F`), and nothing changes until you press **Apply**. Settings that can change mid-recording are marked **Applies while recording**.
- **Backup and transfer.** Export your settings to a file and import them on another Mac. Passwords and upload keys are never in the file.
- **Configurable.** Every shortcut, file name templates (`$Y-$M-$D`), the save folder and format, tool defaults, and light, dark or system appearance.
- **Lightweight.** When idle, the app uses no CPU and about 15 to 25 MB of memory, and the editor redraws only the part of the image that changed.

### Automatic updates

In **Settings > General > Updates**, enable **Update CaptureDeck automatically** (off by default; CaptureDeck asks once, the second time you open it) and the app keeps itself current from the [latest release](https://github.com/jhrahman/CaptureDeck/releases/latest).

| | |
| --- | --- |
| **Checks** | Every few hours, and **Check Now** checks immediately. It reads a small file published with the release, so GitHub's hourly limit on its programming interface does not get in the way |
| **Verifies** | The download against the checksum published with the release, then the app's identity, version and signature. Anything that fails is discarded |
| **Installs safely** | When CaptureDeck is idle or next quits, never during a recording or with an editor open. The previous copy is restored if the swap fails |
| **Private** | A plain web request to GitHub. Nothing about you is sent |
| **If a check fails** | The reason is shown, with a button to the download page |

---

## Privacy

- **No account and no analytics.** CaptureDeck works on your Mac.
- **Processing is local.** OCR, Hide Text, Auto-redact and Remove BG all run on your Mac.
- **History stays on your Mac.** Captures are kept in this app's folder in Application Support, never uploaded. Turn it off in Settings → History, or clear it from the history window. By default, anything you hid in a capture is not kept under the hiding.
- **Translation goes online only when a language is not on your Mac, and only after you agree.** Text is translated by Apple's on-device translator whenever the language is installed. When it is not, CaptureDeck asks once before sending the recognised text, and only that text, over the internet to MyMemory (translated.net). Your answer is remembered, and each result says where it was translated. Choose **On this Mac only** in Settings → Editor → Translation to never send anything.
- **Network use is opt-in.** The only cases are the update check (if you enable automatic updates or press **Check Now**) and uploads you start yourself: imgbb, S3-compatible storage or Google Drive (only when you press **Upload**, or turn on automatic upload). Studio works entirely on your Mac.
- **Links in QR codes are never opened automatically.**
- **A project keeps the original.** Content you hid in an image can be recovered from its `.deck` file, so CaptureDeck warns you before you save one. Share the exported image instead.
- **Secrets stay in the Keychain.** An upload service's keys and sign-in are never written to a settings file or a project.

---

## Shortcuts

| Shortcut | Action | Shortcut | Action |
| --- | --- | --- | --- |
| `⌃⇧1` | Full screen | `⌃⇧6` | Fixed size |
| `⌃⇧2` | Region | `⌃⇧8` | Repeat last capture |
| `⌃⇧3` | Active window | `⌃⇧9` | All displays |
| `⌃⇧4` | Window or object | `⌃⇧S` | Scrolling window |
| `⌃⇧5` | Freehand | `⌃⇧0` | Show or hide the panel |
| `⌃⇧R` | Start or stop recording | `⌃⇧P` | Pause or resume recording |
| `⌃⇧H` | Show the capture history | | |
| `⌃⇧T` | Capture Text (OCR) | | |

**In the editor:** `V` Select · `S` Area · `R` Rectangle · `A` Arrow · `T` Text · `N` Number · `Z` Stamp · `⇧M` Measure · `W` Hide Text · `E` Redact brush · `⇧E` Auto-redact · `J` Extract Text · `Y` Pick Color · `⌘1`–`⌘4` Tabs · `⌘S` Save · `⇧⌘S` Save As · `⌥⌘S` Save project · `⇧⌘P` Pin.

Every capture shortcut can be changed. The [User Guide](USER-GUIDE.md#14-shortcut-cheat-sheet) has the full list.

---

## Requirements

| | |
| --- | --- |
| **macOS** | 13 or later. Remove BG requires 14 or later |
| **Chip** | Apple silicon and Intel, in one universal app |
| **Permissions** | **Screen Recording** to capture, **Accessibility** for scrolling capture and recording controls, **Microphone** only if you record your voice |
| **Optional** | Homebrew and `scripts/install-ocr-languages.sh` for Bengali, Hindi, Sinhala, Tamil and exact Urdu |

<p align="center">
  <br>
  <a href="README.md">Back to the README</a>&nbsp;&nbsp;·&nbsp;&nbsp;
  <a href="USER-GUIDE.md"><b>Read the User Guide</b></a>&nbsp;&nbsp;·&nbsp;&nbsp;
  <a href="https://github.com/jhrahman/CaptureDeck/releases/latest/download/CaptureDeck.dmg">Download CaptureDeck</a>
</p>
