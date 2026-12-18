<p align="center">
  <img src="docs/images/logo.svg" alt="CaptureDeck logo" width="88" height="88">
</p>

<h1 align="center">CaptureDeck User Guide</h1>

<p align="center">Everything you need to capture, mark up and record your screen.<br>This guide is for <b>version 0.5.2</b>, on macOS 13 or later.<br>For a short overview, see <a href="Features.md"><b>Features</b></a>.</p>

---

## Contents

1. [Get set up](#1-get-set-up)
2. [Your first screenshot](#2-your-first-screenshot)
3. [Where to find things](#3-where-to-find-things)
4. [Taking screenshots](#4-taking-screenshots)
5. [Scrolling capture](#5-scrolling-capture)
6. [The editor](#6-the-editor)
7. [Hiding private information](#7-hiding-private-information)
8. [Copying text from pictures (OCR)](#8-copying-text-from-pictures-ocr)
9. [Picking colors and filling areas](#9-picking-colors-and-filling-areas)
10. [Saving and sharing images](#10-saving-and-sharing-images)
11. [Recording your screen](#11-recording-your-screen)
12. [Editing a video in Studio](#12-editing-a-video-in-studio)
13. [Settings](#13-settings)
14. [Shortcut cheat sheet](#14-shortcut-cheat-sheet)
15. [If something goes wrong](#15-if-something-goes-wrong)
16. [Your privacy](#16-your-privacy)

**Reading the keys:** `⌃` Control · `⇧` Shift · `⌥` Option · `⌘` Command · `↩` Return

---

## 1. Get set up

### Install

1. Download **CaptureDeck.dmg** from the [Releases page](https://github.com/jhrahman/CaptureDeck/releases).
2. Open it and drag **CaptureDeck** into **Applications**.
3. Open CaptureDeck. Its icon appears in the menu bar at the top of your screen.

CaptureDeck is not notarized by Apple yet, so macOS may stop it the first time. If it does, right-click the app, choose **Open** and confirm. If your Mac offers no **Open** button, go to **System Settings > Privacy & Security**, scroll down and choose **Open Anyway**.

### Allow what it needs

macOS asks before an app may see or control your screen. CaptureDeck asks only when a feature needs it.

| Permission | What it is for | Needed? |
| --- | --- | --- |
| **Screen Recording** | Taking screenshots and recording the screen | Yes |
| **Accessibility** | Scrolling capture, picking buttons and panels inside a window, showing key presses in recordings, and placing the recording controls beside the Dock | Only for those |
| **Microphone** | Recording your voice | Only if you turn the microphone on |

To change these later, open **System Settings > Privacy & Security**. If a new permission does not seem to work, quit CaptureDeck and open it again.

---

## 2. Your first screenshot

1. Press `⌃⇧2`.
2. Drag a box around what you want.
3. Let go.

The picture is now **on your clipboard** and **open in the editor**. Paste it anywhere with `⌘V`, or add arrows and text first.

> **Changed your mind?** Press `Esc` while selecting.

---

## 3. Where to find things

**The menu bar icon** is home base. Click it to open its panel:

- **Capture**: a button for each kind of screenshot, each marked with its key. While the panel is open you can press just that key (`2` for Region).
- **Record**: the full screen, a region, a window, or the last region again.
- **Recent**: your latest captures and videos, one click to reopen.
- **Editor, Studio, History, Clipboard, Pin clip, Open**: **Open** takes images or videos.
- Along the bottom: the capture panel, capture sound, light or dark, **Settings** (`⌘,`) and **Quit** (`⌘Q`).

While recording, the panel shows the time, with **Pause**, **Stop**, **Discard and start over**, and screenshot buttons. `Esc` or a click elsewhere closes it.

<p align="center">
  <img src="docs/images/menu-panel.png" alt="The menu bar panel" width="340">
</p>

<p align="center">
  <img src="docs/images/menubar.png" alt="The menu bar icon when ready, when recording with a red dot and timer, and when paused" width="480">
</p>

**The capture panel** is a small floating toolbar with a button for each kind of capture and for recording.

- Drag it by its background to move it.
- Show or hide it with `⌃⇧0`.
- Drop an image file onto it to open the file in the editor.
- Choose its buttons, size and see-through level in **Settings > Capture Panel**.

---

## 4. Taking screenshots

Before most captures, the screen **freezes**, so menus and moving content hold still while you choose.

| What you want | Shortcut | How it works |
| --- | --- | --- |
| **Full Screen** | `⌃⇧1` | Captures the screen your pointer is on. |
| **Region** | `⌃⇧2` | Drag a box around anything. |
| **Active Window** | `⌃⇧3` | The front window gets a red frame. Click it to capture it. |
| **Window / Object** | `⌃⇧4` | Point at a window, or at a part inside it, then click. |
| **Freehand Region** | `⌃⇧5` | Draw any shape. Everything outside it is see-through. |
| **Fixed Size** | `⌃⇧6` | A box of an exact pixel size follows the pointer. Click to capture. |
| **Repeat Last** | `⌃⇧8` | Captures the same screen, area or window again, as it looks now. |
| **All Displays** | `⌃⇧9` | Captures every screen in one picture. |
| **Capture Text (OCR)** | `⌃⇧T` | Copies the words in a box you drag. See [OCR](#8-copying-text-from-pictures-ocr). |
| **Scrolling Window** | `⌃⇧S` | Captures a long page. See [Scrolling capture](#5-scrolling-capture). |

You can change any shortcut in **Settings > Hotkeys**.

### Keys while selecting

**Region**

| Key | What it does |
| --- | --- |
| Arrow keys | Nudge the corner you are dragging (`⇧` for bigger steps) |
| `Tab` | Switch to the opposite corner |
| `↩` | Accept the box |
| `⌘Z` | Start the selection again |
| `R` | Bring back the last region you captured (then press `↩`, or adjust it first) |
| `Esc` | Cancel |

**Adjust the selection first (optional).** Turn on **Settings > Capture > Adjust the selection before capturing** and the box stays open after you drag it: drag a corner or side to resize, drag inside to move it, or type an exact size in pixels in the two boxes below it (`Tab` jumps to them). Edges stick to window and screen edges when they come close. Press `↩` or double-click to capture. With the setting off, the capture is taken the moment you let go, as before.

**Fixed Size**

| Action | What it does |
| --- | --- |
| Right-click | Choose a preset size |
| Arrow keys | Move the box (`⌥` for bigger steps) |
| `⇧` + arrow keys | Make the box wider, narrower, taller or shorter |
| `↩` or click | Capture |

**Window / Object:** press `↑` to select the surrounding part and `↓` to go back inside.

> **Need time to open a menu?** Set **Settings > Capture > Delay before capturing** to a few seconds.

**Several screens?** All Displays captures label each one "Screen 1", "Screen 2" and so on. Turn the labels off in **Settings > Capture** to join the screens edge to edge.

---

## 5. Scrolling capture

Use this for a web page, chat or document that is longer than the window.

1. Press `⌃⇧S`.
2. Move over the window you want. It gets a red frame.
3. Click it. CaptureDeck scrolls it for you, **down**, or **sideways** if that is how the page moves.
4. Stop it in whichever way is easiest:
   - click inside the window again, or
   - click **Done** in the small panel at the top, or
   - press `↩` or `⌃⇧S` again.

To throw it away, click **Cancel** or press `Esc`. It also stops by itself at the end of the page.

**Good to know**

- Your mouse stays free while it scrolls.
- If scrolling feels too quick, change **Settings > Capture > Scrolling speed**.
- If CaptureDeck cannot scroll a window, the panel asks you to **scroll it yourself**. Scroll at a gentle pace and it follows you.
- If links light up in your picture, move the pointer off the page.
- Very long pages stop at 30,000 pixels or 120 screens.

---

## 6. The editor

<p align="center">
  <img src="docs/images/annotate.png" alt="The editor with numbered steps, a highlight, a box, an arrow and a speech bubble" width="760">
</p>

The editor has four parts: the **tabs and tool ribbon** along the top, the **options bar** under them, your picture on a dotted background, and a **panel on the right** that opens for the tools that need room.

- **The tabs** are **Annotate**, **Redact**, **Image** and **Beautify**. Each shows only its own tools, so everything fits. **Select**, **Area** and **Lasso** stay at the left of every tab. Pressing a tool's key opens its tab.
- **Annotate** has shapes, lines, **Measure**, pencil, highlighter, fill, text, bubbles, numbers, **Stamp**, spotlight and magnifier. **Redact** has the brush, Blur, Pixelate, Hide Text and **Auto-redact**. **Image** has Crop, rotate, flip, Resize, Canvas, **Adjust**, **Remove BG**, Extract Text and Pick Color. **Beautify** has one-click looks.
- **The options bar** changes to show what the current tool can do, with a line on what the tool does.
- **The right panel** opens for Stamp, Auto-redact, Adjust, Remove BG and Beautify.
- **Along the bottom** the picture's size, a **Drag image out** handle (drag the finished picture into Finder, Mail or any app), and the zoom control.

The title bar has **Undo**, **Redo**, **Copy**, **Pin**, **Share** and **Save**. The arrow beside Save opens formats, quality and the editable-project switch.

### Working faster with objects

- **Pick up anything.** With any drawing tool, point at an object and the cursor becomes a hand: press to select and drag it. Hold `⌘` to do the same with the Pencil, Redact brush, Hide Text, Pick Color and Extract Text, which otherwise draw over objects.
- **Move a shape from inside.** Once a shape is selected, drag anywhere inside it to move it, even an unfilled box.
- **Copy by dragging.** With Select, hold `Option` while dragging an object to leave the original and drag a copy.
- **Put a tool down.** Click a tool to pick it, and click it again to put it down. You go back to the starting tool, the same place Esc goes, and what you drew stays. Select, Area and Lasso are the starting tools, so they stay picked.
- **Nudge.** Arrow keys move the selection by 1 pixel; hold `Shift` or `Option` for 10.
- **Curved arrow (`⇧A`).** Pick **Curved** on the Annotate tab, next to Arrow, and drag once: the arrow is drawn already bent. Drag the dot in the middle to shape it.
- **Bend any line.** Double-click a line or arrow to add a point, and drag it: the line becomes a smooth curve. Add as many points as you like. Double-click a point to remove it; with two left it is straight again. Switch this off in Settings → Editor → Tools.
- **Style text.** The Text tool's bar has underline, strikethrough, a letter outline (color and width), a shadow, and spacing for lines and letters. The font list has every font on your Mac. Each one also has a starting value in Settings → Draw Tools → Text.
- **Erase (`⇧X`).** Drag over text or an object to fill the spot with the background around it. It works best on flat or smoothly shaded backgrounds. Like the other redaction tools it is an object you can undo, move or delete, and a saved project still keeps the original picture.
- **Select all.** `⌘A` selects every object when you are working with objects, and the whole picture with the Area tools.
- **Tabs.** `⌘1` Annotate, `⌘2` Redact, `⌘3` Image, `⌘4` Beautify. Choosing a tab never arms a drawing tool by itself, and opening Beautify and coming back returns you to the tool and selection you left.

### Turn, stamp and measure

<p align="center">
  <img src="docs/images/measure.png" alt="The Measure tool with rulers reading 90.0 mm and 186 mm, stamps, a turned rectangle, and the unit buttons in the options bar" width="760">
</p>

- **Turn any object.** Select it and drag the round handle above it. Hold `Shift` for steps of 15°. The floating bar shows the angle. Resizing a turned object follows its own edges.
- **Stamp (`Z`).** Pick a symbol, an emoji or one of your own pictures in the panel, then click the picture. Drag to size it.
  - **Emoji:** search by name or word (Return picks the first match), browse 10 categories, or use the Recent and Quick rows. Choose a skin tone for hands and people.
  - **Mine:** add pictures with the button, drop picture files on the panel, or paste one from the clipboard. They are kept in a folder in Application Support, and large ones are scaled down.
  - **Settings → Editor → Stamps:** how many recents and quick emoji to show (0 hides them), the skin tone, and the largest side of your own pictures.
- **Measure (`⇧M`).** Drag between two points to read the distance, then choose px, pt, mm, cm, in, ft or m. Before you calibrate, real units are an estimate from your screen's resolution, shown as **≈ 1.00 in**. Press **Set scale**, drag over something whose real size you know, and enter its length to make every ruler exact. Drag a ruler's label anywhere you like; a thin leader line ties it back.

### Auto-redact (`⇧E`)

<p align="center">
  <img src="docs/images/auto-redact.png" alt="Auto-redact: an email, two keys and a phone number outlined on the picture and listed in the panel" width="760">
</p>

Finds emails, phone numbers, card and bank numbers, API keys and other secrets, passwords, usernames, IP and MAC addresses, ID numbers and faces. Names and street addresses can be switched on. Everything is read on your Mac. Each find says why it was flagged, such as "Google API key" or "Next to 'Password'". Keys are found by their format, by the label next to them (also when the key is on the line below its label) and, for formats it does not know, by looking random. Each find is outlined on the picture and listed on the right: click a box or a row to leave it out, choose **Blur**, **Pixelate** or **Solid**, then **Hide**. All of it is one undo step, and every cover is a normal object. Always check the picture yourself before sharing: reading text from pixels is not perfect.

### Adjust, Remove BG and Beautify

<p align="center">
  <img src="docs/images/adjust.png" alt="Adjust: sliders for brightness, contrast, saturation and sharpness, and a Compare with original button" width="760">
</p>

- **Adjust** changes brightness, contrast, saturation and sharpness, with presets and Invert. It is applied when you copy or save, so it stays editable. **Compare with original** shows the before.

<p align="center">
  <img src="docs/images/remove-background.png" alt="Remove background: the subject over a checkerboard, with Keep and Erase brushes in the panel" width="760">
</p>

- **Remove BG** cuts out the main subject of a photo. Press **Remove background** and the result appears over a checkerboard. Switch between **Result** and **Original** to compare, paint **Keep** or **Erase** to fix the edges (hold `⌥` to swap them), **Soften** the edge, and choose a transparent or colored background. Nothing changes until you press **Apply**, and Undo brings the background back. It needs macOS 14 and works on your Mac.

<p align="center">
  <img src="docs/images/beautify.png" alt="Beautify: a screenshot on a sunset gradient inside a Mac window frame, with looks along the top and the panel on the right" width="760">
</p>

- **Beautify** makes a screenshot ready to share. Pick a **look** along the ribbon, or a use case in the panel (**Social post** 16:9, **Square**, **Docs and tutorials**, **Slide**, **Clean edge**). Then change the background (gradient, color, wallpaper or your own picture), the window frame, the space around it, the shadow and the shape. The canvas shows a preview of exactly what Copy and Save will produce, and your original is never touched. The first time you open it, it starts with the Clean look; choose **Plain** to remove it. **Save as my look** keeps your own.

<p align="center">
  <img src="docs/images/window-frames.png" alt="The same screenshot in macOS, Windows 11, Ubuntu, terminal, browser and dark macOS window frames" width="760">
</p>

Window frames come for **macOS** (light and dark), **Windows 11** (light and dark), **Linux / Ubuntu** (light and dark), **Terminal** and **Browser** (light and dark, with an address bar).

### Select and crop

| Tool | Key | Use it to |
| --- | --- | --- |
| Select Object | `V` | Click something you added, then move, resize or restyle it |
| Rectangle Select | `S` | Select an area to crop, copy, delete or fill |
| Freehand Select | `F` | Select any shape |

**Quick crop:** a new capture opens with everything selected. Drag an edge or corner inward and let go. Made a mistake? Press `⌘Z`.

With an area selected, the options bar offers **Crop**, **Copy**, **Copy Text**, **Delete** and **Fill**. For a rectangle, the arrow keys move it, `⇧` + arrows change its size, and `⌥` makes bigger steps.

**Drawing an area:** hold `⇧` to keep it square, or `⌥` to grow it from the point where you pressed. You can press either key while dragging. A very small area can still be moved by dragging its middle.

**Fill:** choose a color in the color box next to **Fill** and the area is filled straight away. **Fill** fills it again. **Transparent** only sets the color, so nothing is erased until you press **Fill**.

### Draw and explain

| Tool | Key | Tool | Key |
| --- | --- | --- | --- |
| Rectangle | `R` | Text | `T` |
| Rounded Rectangle | `U` | Speech Bubble | `C` |
| Ellipse | `O` | Oval Bubble | `Q` |
| Line | `L` | Step Number (1, 2, 3) | `N` |
| Arrow | `A` | Step Letter (A, B, C) | `K` |
| Double Arrow | `D` | Highlighter | `H` |
| Pencil | `P` | Spotlight (dims everything else) | `G` |
| | | Magnifier (enlarges a spot) | `M` |
| Smart Marker (highlights text neatly) | `⇧H` | | |

**Smart Marker (`⇧H`).** Drag across words and each line gets one neat highlight that fits the letters, instead of a wobbly hand-drawn bar. Press **Mark All Text** to highlight everything. It reads the text on your Mac, so give it a moment on a big picture.

**Hand-drawn and outlined lines.** Select a line, arrow or shape and use the **scribble** button for a hand-drawn look, or **Outline** to add a band of a contrasting color around it.

**Tips**

- Hold `⇧` while dragging to make a perfect square or circle, or to snap lines to 45°.
- Double-click text or a bubble to edit it. `↩` starts a new line; `Esc` finishes.
- You can move most things without changing tools: just drag them. With the Pencil, Redact Brush or Hide Text, switch to **Select Object** (`V`) first.

### Change what you added

| Action | How |
| --- | --- |
| Move a little | Arrow keys (`⌥` for bigger steps) |
| Delete | `⌫` |
| Duplicate | `⌘J` |
| Bring to front / send to back | `⌥⌘]` / `⌥⌘[` |
| More choices | Right-click the object |
| Undo / redo | `⌘Z` / `⇧⌘Z` |

When something is selected, a small bar floats just above it with **Duplicate**, **Bring to Front**, **Send to Back** and **Delete**. It moves with the object and stays inside the visible picture.

### Change the whole picture

Use the **Image** menu: rotate right (`⌘R`) or left (`⌘L`), rotate by any angle, flip, **Resize Image** (`⇧⌘R`), **Canvas Size** (`⇧⌘C`), or quickly resize to 25, 50, 75 or 200% (`⌃⌘1` to `⌃⌘4`).

**Zoom:** `⌘=` in, `⌘-` out, `⌘9` fit to window, `⌘0` actual size. The zoom control at the bottom right has a slider, plus and minus buttons, and a menu of presets (the percentage).

---

## 7. Hiding private information

<p align="center">
  <img src="docs/images/hide.png" alt="An email blurred, an API key covered with a solid bar and a secret pixelated" width="760">
</p>

> **For real secrets, such as passwords, keys and account numbers, use Solid.** Blurred or pixelated text can sometimes be worked out. A solid cover shows nothing.

### Hide Text (`W`): the quickest way

CaptureDeck reads the words in your picture, on your Mac.

1. Choose **Hide Text** and wait a moment while it reads.
2. Click a word to cover it.
   - **Drag** across several words to cover them all.
   - **`⌥`-click** or **double-click** to cover a whole line.
   - Click **Hide All Text** to cover everything it found.
3. Pick **Blur**, **Pixelate** or **Solid** in the options bar.

Always look over the result: text recognition can miss words.

### Other ways

| Tool | Key | Best for |
| --- | --- | --- |
| Redact Brush | `E` | Painting over faces, pictures or odd shapes |
| Blur | `B` | Blurring a rectangle |
| Pixelate | `X` | Pixelating a rectangle |

---

## 8. Copying text from pictures (OCR)

CaptureDeck can read the words in a screenshot, so you can copy them instead of retyping. Reading happens **on your Mac**.

### Capture Text: straight from the screen

1. Press `⌃⇧T`.
2. Drag a box around the words.
3. Let go. The text is on your clipboard, ready to paste.

No picture is saved. It also reads **QR codes and barcodes** inside the box, and copies what they hold. A link from a code is **never opened for you**. Check it before you visit it.

To see and correct the text first, set **Settings > Capture > Capture Text (OCR) > After capturing text** to show it.

### Extract Text (`J`): inside the editor

Choose the **Extract Text** tool. Every line it finds is outlined, and codes are outlined in orange.

| To | Do this |
| --- | --- |
| Copy one line or code | Click it |
| Copy part of the picture | Drag a box around it |
| Copy everything | **Copy All Text** |
| Read it over and correct it | **View & Edit**, then **Copy Text** (`⌘↩`) or **Save as Text File** |
| Make a PDF you can search | **Save PDF** |

### Other ways

- **A selected area:** select it, then click **Copy Text** in the options bar.
- **Menu:** **Image > Copy Text from Picture** (`⇧⌘T`), **View Text in Picture** or **Save as Searchable PDF**. The first two use your selection if you have one.
- **An image file:** open it in the editor, then use any of the ways above.

A **searchable PDF** looks just like your picture, but you can search, select and copy its words.

### Translate the text

The text windows (Capture Text, and **Show Text** in the editor) have a **Translate** button under the text.

1. Choose the language to translate into (it starts as your Mac's language) and press **Translate** (`⌘T`). The language of the text is detected for you, or choose it under **From**.
2. The window has two boxes. **Original** has its own **Copy Original** button, and **Translation** has its own **Copy Translation** button. Each button copies only the text in its box, says **Copied** when it has, and the window stays open so you can copy both. The filled blue button is the one `⌘↩` presses. Numbers, codes and blank lines are left as they were.
3. In the editor, **Replace Text in Picture** erases each line of text and writes its translation in the same place. The new text is normal, editable text, and one Undo puts the picture back.

**Where it is translated** (Settings → Editor → Translation → Translate):
- **Automatic, the default.** If the language is already installed on your Mac, Apple's translator is used: private, and it works offline. If it is not, the text is translated online instead, so you never wait for a download. The first time that happens CaptureDeck asks, once, to send the text to MyMemory (translated.net). Nothing else is sent, and your answer is remembered. Each result says "Translated on this Mac" or "Translated online".
- **On this Mac only.** Nothing is ever sent anywhere. It needs macOS 15, and macOS has to download each language the first time you use it.
- **Online only.** Always online, with no download, on any macOS. The free allowance is about 5,000 characters a day.

To translate straight after a screenshot, set **Settings → Capture → After capturing text** to *Show it and translate it*. Settings → Editor → Translation also sets the languages, and can copy each translation for you.

### Languages

<p align="center">
  <img src="docs/images/languages.png" alt="Thai, Arabic, Malay, Bengali, Hindi, Urdu, Sinhala and Tamil: each shown as the picture and what CaptureDeck read" width="760">
</p>

Text is read on your Mac, in the language of the picture, found automatically. Choose one in **Settings > Editor > Text recognition (OCR)** if a picture is misread.

| Language | How it is read |
| --- | --- |
| English, French, Italian, German, Spanish, Portuguese, Chinese, Cantonese, Korean, Japanese, Russian, Ukrainian, Vietnamese, Turkish, Indonesian, Czech, Danish, Dutch, Norwegian, Polish, Romanian, Swedish | By macOS |
| **Thai**, **Arabic**, **Malay** | By macOS, exactly in our checks |
| **Urdu** | By macOS as Arabic: the words are found, but some Urdu-only letters come out as their Arabic neighbours. Exact with the optional reader below |
| **Bengali, Hindi, Sinhala, Tamil** | macOS cannot read these. With the optional reader below they are found automatically or by choosing the language |

Arabic and Urdu are copied in the right order, from the right-hand end of each line.

**The optional reader.** To read Bengali, Hindi, Sinhala and Tamil (and Urdu exactly), run `./scripts/install-ocr-languages.sh` once. It installs the open-source Tesseract with Homebrew and downloads the language files (about 12 MB) into `~/Library/Application Support/CaptureDeck/tessdata`. Nothing is added to the app and nothing leaves your Mac. Without it, choosing one of these languages says what is missing instead of failing silently.

### Covered text stays covered

In the editor, text is read from the picture **as you see it**. Words hidden behind a **solid** cover cannot be read, copied or put into a PDF. Blurred or pixelated words may still be partly readable, so use **Solid** for secrets.

> This applies to CaptureDeck's editing. **Capture Text** reads whatever is visible on your screen inside the box you drag.

### Get better results

Set these in **Settings > Editor > Text recognition (OCR)**. They apply to Capture Text too.

| Setting | What it does |
| --- | --- |
| **Language** | Automatic usually works. Choose a language if words are misread. |
| **Keep line breaks** | Turn off to join the lines of each paragraph. |
| **Correct spelling** | Helps ordinary writing. Leave it off for code, names and numbers. |

Always check important numbers, names and codes: reading text from pictures can make mistakes. Text in **side-by-side columns** is read straight across, so copy one column at a time by dragging a box around it.

---

## 9. Picking colors and filling areas

### Set the color of anything

Every color box works the same way:

- **Click** it to choose from the palette. Your **recent colors** are in a row below it, and you can type or paste a **HEX code** (`#RRGGBB`, `RRGGBB` or `#RGB`) and press `↩`.
- **Right-click** it, or choose **Pick from screen**, to take a color from anywhere on your screen.

While using a drawing tool, you can also hold `⌥` and click the picture to borrow its color.

### Pick Color (`Y`): find a color's values

1. Choose **Pick Color**. A magnifier follows your pointer.
2. Click the exact pixel you want. For a precise pick, use the arrow keys to move the magnifier one pixel (`⌥` for ten), then press `↩`.
3. The options bar shows the color with its **HEX** and **RGB** values, and your recent colors as small circles. Click one to bring it back. From there you can:
   - **Copy HEX** or **Copy RGB**
   - **Fill with this color**. If an area is selected, it fills that area. Otherwise it takes you to the Paint Bucket.
   - **Pick from screen**, for a color outside the picture

### Paint Bucket (`I`): fill an area of similar color

1. Choose **Paint Bucket**.
2. Set **Fill color**.
3. Move over the picture. A preview shows what will be filled.
4. Click.

| Option | What it does |
| --- | --- |
| **Tolerance** | Raise it to include more shades. Lower it if too much gets filled. |
| **Opacity** | Makes the fill see-through. |
| **Transparent** | Choose it as the fill color to erase the area. A checkerboard shows the empty part. Opacity does not apply here. |

**To fill a box instead:** select it with **Rectangle Select**, then choose a color in the color box next to **Fill**. The area is filled at once. Use **Fill** to fill it again.

---

## 10. Saving and sharing images

<p align="center">
  <img src="docs/images/save-menu.png" alt="The Save menu: format buttons, a quality slider, and Save As and Save buttons" width="560">
</p>

| To | Do this |
| --- | --- |
| Copy the picture, or just the selected area | `⌘C` |
| Save | `⌘S` |
| Save as a new file or another format | `⇧⌘S` |
| Open an image file | `⌘O`, or drop it onto the capture panel |
| Edit an image from the clipboard | Menu bar icon > **Clipboard**, or `⌘V` in the editor |
| Close the current tab | `⌘W` |

- Images can be saved as **PNG**, **JPEG**, **HEIC**, **AVIF** or **TIFF** (HEIC and AVIF where your Mac can write them). The arrow beside **Save** shows each file's real size and a quality slider.
- **Editable project:** switch on *Also save an editable project*, or choose **Project** in the Save menu (or **File > Save Editable Project**), to get a `.deck` file. Open it later from **File > Open** or by double-clicking it, and every annotation, adjustment and Beautify setting is still editable; `⌘S` saves back to it. **A project keeps the original picture**, so anything you blurred, pixelated or covered can be recovered from it. CaptureDeck warns you before saving one that hides details. Share the picture, not the project.
- **Pin** keeps the picture floating above every window. Double-click it to close, scroll to resize, right-click for opacity.
- **Share** opens the macOS share sheet, shows the file in Finder, copies its path, or uploads to **imgbb** with your own API key (kept in the Keychain, used only when you press Upload).
- Each capture opens in its own tab.
- To save every screenshot automatically, turn on **Settings > Capture > Save the image to a file automatically**.
- Choose the folder, format and file names in **Settings > Output**.
- A file you opened from your disk is not overwritten unless you turn that on in **Settings > Editor**.

**Capture sound.** The **Sound** switch at the bottom of the menu bar panel turns the shutter sound on and off without opening Settings.

### Name your files your way

In **Settings > Output > File name**, use these codes:

| Code | Becomes | Code | Becomes |
| --- | --- | --- | --- |
| `$Y` | Year | `$h` | Hour |
| `$M` | Month | `$m` | Minute |
| `$D` | Day | `$s` | Second |
| `####` | A counter: 0001, 0002 | | |

You can also use `{app}` (the app you captured), `{window}` (its title), `{kind}`, `{random}` and `{uuid}`. A `/` makes a folder: `{yyyy}/{MM}/{app} $h.$m.$s` saves into year and month folders. If the app or window is not known, a neutral word is used, so a name is never empty.

---

### Keeping CaptureDeck up to date

In **Settings > General > Updates**, **Update CaptureDeck automatically** (off until you switch it on) checks the latest release on GitHub every few hours. The second time you open CaptureDeck it asks you once whether to turn this on. When there is a newer one it downloads it, checks it against the checksum published with the release and checks the app's signature and identity, and only then installs it: straight away when CaptureDeck is idle, or when it next quits. Nothing is replaced during a recording or while an editor is open, and the old copy is put back if anything goes wrong. A download that fails any check is thrown away.

**Check Now** asks straight away and shows the result: your version, whether you are up to date, and when it last checked. If an update is ready, **Restart to Update** installs it. If a check fails, **Download Page** opens the latest release so you can install it by hand.

The check downloads a small file published with the latest release. Only a standard web request goes to GitHub: no information about you is sent. Because release builds are signed ad hoc, macOS may ask you to allow Screen Recording again after an update.

### Upload to the cloud

Send a picture to your own storage and copy the link. Choose where in **Settings → Cloud Upload**: **S3-compatible storage** (Amazon S3, Cloudflare R2, MinIO and others) or **Google Drive**.

> **Google Drive is not switched on in version 0.5.2**, so its **Connect** button cannot be used yet. S3-compatible storage works.

1. **S3:** enter the endpoint, bucket and (if needed) region, then save your access key and secret key. They are kept in your Keychain. Press **Test connection**, which writes and removes a tiny file, to check everything is right.
2. **Google Drive:** press **Connect Google Drive** and sign in. CaptureDeck can only see files it creates itself, in a folder you name. **Disconnect** removes the saved sign-in from your Mac.
3. Press **Upload** on the capture preview, in the editor's **Share** menu (**Upload to**), or in the history menu. The link is copied, and clicking the message opens it.

The file name is a template, such as `{yyyy}/{MM}/{dd}/{app}-{random}` (a `/` makes folders), and you can upload in a different format from the one you save in. If a name could repeat, a random part is added, so an upload never replaces an earlier file. Automatic upload after every capture is available and **off** by default.

### Capture history

CaptureDeck keeps your screenshots so you do not have to save each one.

- **Open it.** Menu bar icon → **History** (`⌃⇧H`). **Recent** in the same panel reopens one of the latest few at once.
- **Find one.** Type in the search box. By default it searches the names. Turn on **Settings → History → Read the text in captures** to search the words in the pictures too.
- **Open and edit.** Double-click a capture to open it in the editor. Close the editor and your changes are saved with it. A small pencil on a thumbnail means it has edits you can still change.
- **Other actions.** Right-click for Copy Image, Save As, Show in Finder and Delete. Drag a thumbnail into any app to use it.
- **How much it keeps.** Settings → History sets the most captures (100), how long (30 days) and the most disk space (500 MB). The newest capture is always kept. Use 0 for no limit.
- **Private by design.** Everything stays on your Mac. If you blurred, covered or erased something, only the finished picture is kept, not the original under it (switch this off in Settings if you want the editable version). Turn the history off entirely, or clear it with the trash button in the history window.

## 11. Recording your screen

### Record in three steps

1. Press `⌃⇧R`. A 3-second countdown starts.
2. Do what you want to show.
3. Press `⌃⇧R` again to stop. The recording opens in [Studio](#12-editing-a-video-in-studio) to trim and save.

To call it off during the countdown, click the countdown, press `Esc` or press `⌃⇧R`.

### Choose what to record

In the menu bar panel, under **Record**, choose:

| Choice | What gets recorded |
| --- | --- |
| **Screen** | The screen your pointer is on |
| **Region** | A box you drag |
| **Window** | A window you click |
| **Last** | The same box as last time |

To choose what `⌃⇧R` records, use **Settings > Recording > What to record**. You can also give each choice its own shortcut in **Settings > Hotkeys**.

### While recording

<p align="center">
  <img src="docs/images/recording-controls.png" alt="The floating recording controls with the time, file size, microphone, pause, stop, start over and discard" width="300">
</p>

The floating controls sit at the bottom left, beside the Dock when there is room. **They never appear in your video.**

| Control | What it does |
| --- | --- |
| Time and size | How long you have recorded, and the size so far |
| Microphone | Mute or unmute (shown when the microphone is on) |
| Pause (`⌃⇧P`) | Pause and resume. Paused time is left out of the video. |
| Stop (`⌃⇧R`) | Finish; the recording opens in Studio |
| Start over | Throw this take away and begin again |
| Discard | Throw the recording away |

**Start over** and **Discard** ask for a second click. A bar shows how long you have: about 3 seconds. **Mini** size shows only the time, pause and stop.

The **menu bar icon** also shows what is happening: a blinking red dot while recording, and pause bars while paused. If you record the part of the screen with the menu bar, the icon appears in your video too.

### Sound

In **Settings > Recording > Audio**:

- **Record the Mac's sound** is on to start with. When you record one window, you still get all of your Mac's sound, not only that window's.
- **Record the microphone** is off to start with. Wear headphones, or the microphone also picks up your speakers.
- In Studio each has its own lane. The saved file combines them into one track so they play everywhere; for another video editor, you can choose to keep two tracks.

> **Before an important recording,** make a short test and play it back to check the sound.

### Help viewers follow along

In **Settings > Recording > Mouse pointer, clicks and keys**:

| Option | What viewers see |
| --- | --- |
| **Record the mouse pointer** | Your pointer. Turn off to hide it. |
| **Circle around the pointer** | A colored circle that follows the mouse. Choose its color, size and style. |
| **Animate mouse clicks** | A ripple on each click, with separate left and right colors |
| **Show pressed keys** | **Shortcuts and special keys only** hides ordinary typing. **Every key** shows what you type. |

Keys are not shown while a password field is active. With **Every key**, anything else you type appears in the video, so use it with care.

If you are recording **one window** and want any of these, turn one on **before** you start.

### Quality settings

The starting settings suit most recordings. If you want to change them:

| Setting | Choices | Advice |
| --- | --- | --- |
| **Frame rate** | 15 to 120 fps | 60 is smooth. 30 makes smaller files. Your screen limits the highest rate. |
| **Video codec** | HEVC, H.264, ProRes | HEVC gives small files. H.264 plays on more devices. ProRes is for editing and makes huge files. |
| **Quality** | Compact to Maximum | **High** keeps text crisp. |
| **Sharper colored text** | On or off | Helps small colored text. Larger files, and some devices cannot play them. |
| **Resolution** | Native or Standard | Native keeps every screen pixel. Standard makes smaller files. |
| **Frame timing** | Variable or Constant | Use Constant if your video editor needs it. |

Standard video compression is not mathematically lossless, even when it looks sharp.

### Safety nets

- If CaptureDeck or your Mac closes unexpectedly, the recording is offered back when CaptureDeck next opens. The last few seconds may be missing.
- Quitting during a recording finishes it first, and offers it at the next launch.
- You need at least **1 GB** of free space to start. If space runs very low, recording stops and keeps what it has.
- You can set an automatic time limit in **Settings > Recording > What to record**.

---

## 12. Editing a video in Studio

<p align="center">
  <img src="docs/images/studio.png" alt="The Studio window" width="820">
</p>

The picture is in the middle. **Play**, **Split**, **Delete** and **Freeze** sit under it and the timeline is along the bottom. The tools are along the top (**Media, Clip, Crop, Adjust, Transitions, Text, Cutout, Erase, Background, Effects, Audio, Export, History**); picking one opens its panel on the right. Your original files are never changed.

When you stop a recording, it opens in **Studio**, the video editor. (Turn off **Settings > Recording > Saving > Edit in Studio before saving** to save straight to the folder. If something went wrong while recording, Studio still opens.)

- **Save** puts the file in your recordings folder, normally **Movies/CaptureDeck**, and the recording is removed from its temporary place.
- **Save As** (`⌘E`) lets you choose another place.
- **Delete** removes the recording after asking you.
- Closing the window asks: **Save**, **Keep for Later** (CaptureDeck offers it again at the next launch) or **Delete**.
- The **Export** panel and the Save dialog show the **video size, length and file size** before you save. See [Saving](#saving).

### Trim, cut and speed up

- **Drag the yellow handles** on the timeline, or press `I` and `O` at the playhead, to choose the part to keep.
- **Split** at the playhead with `S` and **delete** a clip with `Delete`. **Split**, **Delete** and **Freeze** are also buttons next to Play.
- Click a clip to pick it (`Esc` unpicks). With none picked, Delete and Speed act on the clip under the playhead, outlined with dashes.
- Set a **speed** from 0.25× to 10× for that clip, or use it for every clip. **Smooth slow motion** blends between frames; **Keep voice pitch** stops voices sounding high or low.
- `Space` plays or pauses, `←` `→` move one frame (`⇧` one second).
- A message over the picture says what each action did, with an **Undo** button, or why it could not be done. `⌘Z` undoes any change, including zooms, labels, captions, sound and background.

### Several clips

Press **Add Media** (`⌘I`), or drop videos and pictures on the window or at a place on the timeline. Drag a clip along the timeline to move it, or use **Earlier** and **Later** in the Clip panel. Drag either end of a clip to trim it. A picture shows for 5 seconds; change that in **Media**. Music and `.srt` or `.vtt` files can be dropped in too.

### Crop, rotate and video shape

Open **Crop**. Choose a shape or a social media size for the whole video. **Crop** shows the clip whole: drag the box (Shift keeps its shape, Option resizes about the middle), then press Return. You can also rotate, flip, straighten, choose **Fit**, **Fill** or **Stretch**, zoom and move the picture, and pick what shows around it.

### Colour and transitions

**Adjust** has filters and sliders that change the picture as you drag; hold the eye button or `\` to compare. **Transitions**: click one (with a single clip, the video is split at the playhead to make room) and it plays at once; or drag it onto the point where two clips meet. Set its length, use it at every join, or add fades from and to black.

### Titles, pictures and captions

Open **Text** and click a style, or press `T` for a title. Drag it on the preview, pull the corner to resize, double-click to type. Set font, colour, panel, outline and movement in the panel, and drag its bar on the timeline to change when it shows. **Picture or logo** lays an image on top.

### Remove a background or an object

**Cutout** keeps people, or any subject (macOS 14 or later; it looks through the video once), and puts a colour, blur, picture or nothing behind. To export see-through, use MOV.

**Erase**: press **Mark something** and draw a box. **Fill** paints it from the surroundings and works best on plain or softly shaded areas. **Other moments** uses frames where the spot is uncovered, for popups over a still screen; it does not handle a moving camera. **Follow it as it moves** tracks an object.

### Undo and History

`⌘Z` and `⇧⌘Z` undo and redo without limit. **History** (`⌘Y`) lists every change; click one to go back to it.

### Exact cut

Trimmed footage is always removed completely: anything you edit is encoded again, so nothing from outside your trim stays hidden in the file. An unedited recording is copied as it is, which is fast and loses nothing.

### Choose a format

| Format | Best for |
| --- | --- |
| **MP4** | Sharing: the most widely supported choice |
| **MOV** | QuickTime and Mac video editors |
| **GIF** | Short, silent clips, 90 seconds or less |

ProRes recordings can be saved as MOV or GIF. After saving, you can **Show in Finder** or **Copy File**, then paste it into a chat or email.

### Live tools while recording

With **Edit in Studio before saving** on, these keys work while a recording runs (change them in **Settings > Hotkeys > While recording**):

- `⌃⇧M` **adds a marker.** It shows as a flag on Studio's ruler; press `[` or `]` to jump between markers.
- `⌃⇧Z` **zoom here.** Studio turns each one into a zoom around the pointer, which you can still change, move or remove.
- `⌃⇧D` **draw on screen.** The pointer becomes a pen; drag to draw, and what you draw fades after a few seconds. Press `⌃⇧D` or `Esc` to stop drawing. Drawings are kept apart from the picture, so Studio can show, resize or remove them.
- `⌃⇧S` **takes a screenshot** without stopping the recording.

### The timeline

Pinch, or use the magnifier buttons at the right of the ruler, to zoom in; drag along the ruler, or scroll with two fingers, to move. Dragging the playhead or the trim handles snaps to nearby cuts, splits and zooms (a thin line shows what it caught). Under the video are the sound and music lanes, then rows for speed, zooms, labels and captions. A cut stays visible as a hatched stretch: click it to put it back. **Freeze** (`F`) holds the picture at the playhead for two seconds, silently; click the snowflake chip to jump to it, and press `F` again to remove it.

### Sound and music

Under the video, the timeline has a lane for each sound track and one for music. A recording with both the Mac's sound and your microphone shows them as **Mac sound** and **Microphone**, so each can be adjusted on its own. Cuts and speed changes apply to the sound together with the picture.

- **Mute** a track with the speaker button on the left of its lane.
- **One part only:** split (`S`), click the part on a sound lane, then press `M` to mute it, or drag its line down or up (0% to 200%). Clicking a lane also opens the **Audio** panel.
- **Fade in and out:** drag the white dots at the ends of a sound lane, or choose a length in the panel.
- **Music or voice-over:** click **Add music or voice-over** on the music lane. Drag it to move it, drag its ends to trim it, and in the panel set its volume, fades, **Start at playhead** or **Repeat until the video ends**.

Saving a recording puts the Mac's sound and microphone into one track when that is chosen in **Settings > Recording**; otherwise an unedited save keeps them separate. Once you edit a recording, the saved file always has them mixed into one.

### Make it look good

Background, Pointer and Camera are in **Background**, Zoom in **Effects**, Sound in **Audio**, and labels and captions in **Text**. Everything shows in the preview and in the saved file, and is remembered for the video.

- **Background**: pick a look, then set padding, corners, shadow, window bar and shape.
- **Pointer** (recordings made with **Edit in Studio before saving** on): show or hide it, make it bigger, turn the click ripple on or off. CaptureDeck records only where the pointer was and where you clicked, never what you type.
- **Camera** (turn on **Settings > Recording > Camera**): place the bubble in a corner, pick its size and shape, mirror it or hide it. macOS asks for permission the first time.
- **Zoom**: **Zoom on clicks** adds a zoom at every recorded click; **Add here** adds one at the playhead. Choose how much each one magnifies, or remove it.
- **Captions**: **Make captions** listens to the video on this Mac (macOS asks to allow speech recognition the first time). Edit the lines, choose whether to show them on the video, and **Export** an `.srt` or `.vtt` for YouTube or a player. **Import** reads one you already have.
- **Sound**: see [Sound and music](#sound-and-music).

### Saving

Press **Export video**, or first choose where it is going. Under **Advanced** you can set MP4, MOV or GIF, the quality, and a size: **Original, 480p, 720p, 1080p, 2K (1440p) or 4K (2160p)**. The number is the picture's shorter side. A size larger than your video is marked **upscaled**: the file grows but the picture gets no sharper. Before you save, the window shows the picture size, length and file size. The file size is measured by encoding in the background, for MP4, MOV and GIF. Videos over 20 seconds, and GIFs longer than a few seconds, are worked out from samples, so treat the number as approximate. After saving: **Show in Finder**, **Copy** (to paste the file into a chat or email), drag it out, or **Upload**. **Replace original…** saves over the file you opened, after asking, and moves the old one to the Trash.

Keys: `Space` play or pause, `S` split, `Delete` remove a clip, `M` mute it, `F` freeze, `I` and `O` trim, `Esc` unpick, `⌘Z` undo, `J` and `L` play backwards and forwards (press again for 2× and 4×), `K` stop.

### More in Studio

Studio also opens any video: menu bar → **Studio**, or `⌃⇧V`. Choose **Open Video**, drop a file on the window, or press **Try it with a sample** to explore first. Your original file is never changed, and your edits are remembered for that video.

---

## 13. Settings

Open **Settings** from the menu bar icon.

**Backup and transfer** (bottom of the **General** page) saves your settings to a file, to keep as a backup or use on another Mac:

1. Click **Export** and save the file.
2. Copy it to the other Mac, for example with AirDrop or iCloud Drive.
3. There, open **Settings > General**, click **Import** and choose the file.

The file holds the settings you changed from their defaults, never passwords, upload keys, capture history or video edits. Importing changes only the settings in the file, and takes effect right away.

**Hide the menu bar icon** (Settings > General) keeps the menu bar clean. Open CaptureDeck again from Applications to bring Settings back.

**Links for other apps.** Turn on **Let other apps use capturedeck:// links** (Settings > General, off by default) and Raycast, Alfred, Shortcuts or a script can start things: `capturedeck://capture` (a region), `capturedeck://capture?mode=fullScreen` (also `activeWindow`, `allDisplays`, `windowObject`, `freehand`, `fixedSize`, `scrollingWindow`), `capturedeck://ocr`, `capturedeck://capture-last`, `capturedeck://record` (start or stop; `?source=display`, `region` or `window`), `capturedeck://open?path=/full/path/to/file`, `capturedeck://history`, `capturedeck://studio`, `capturedeck://settings`. It is off by default because any web page can open a link.

<p align="center">
  <img src="docs/images/settings.png" alt="CaptureDeck Settings with a sidebar and the Recording page" width="720">
</p>

1. Choose a page in the sidebar, or press `⌘F` and **search**. For example, type `sound` or `color`. Results appear a moment after you stop typing, with each setting's page named above it.
2. Make your changes. Changed settings are marked in orange.
3. Click **Apply**. Nothing changes until you do.

**Revert** forgets changes you have not applied. **Reset This Page** and **Reset All Settings** prepare the default values; click **Apply** to use them.

Groups marked **Applies while recording** can be changed during a recording. A few items in them wait until the next recording, and their descriptions say so.

| Page | What you will find |
| --- | --- |
| **General** | Start at login, start in the menu bar only, capture sound |
| **Capture** | What happens after a screenshot or text capture, delay, magnifier, scrolling speed |
| **Recording** | What to record, menu bar, floating controls, video, audio, pointer and keys, saving |
| **Hotkeys** | All global shortcuts. Click one, then press the new keys. `⌫` clears it; `Esc` cancels. |
| **Capture Panel** | Show or hide, see-through level, size and buttons |
| **Editor** | Cropping, saving, starting tool, text recognition and resizing |
| **Draw Tools** | The starting color and style of each tool |
| **Output** | Screenshot folder, file name and format |
| **Appearance** | Light, dark, or the same as your Mac |

---

## 14. Shortcut cheat sheet

### Works from any app

| Shortcut | Action |
| --- | --- |
| `⌃⇧1` | Full Screen |
| `⌃⇧2` | Region |
| `⌃⇧3` | Active Window |
| `⌃⇧4` | Window / Object |
| `⌃⇧5` | Freehand Region |
| `⌃⇧6` | Fixed Size |
| `⌃⇧8` | Repeat Last Capture |
| `⌃⇧9` | All Displays |
| `⌃⇧S` | Scrolling Window (press again to finish) |
| `⌃⇧T` | Capture Text (OCR) |
| `⌃⇧V` | Studio |
| `⌃⇧0` | Show or hide the capture panel |
| `⌃⇧R` | Start or stop recording |
| `⌃⇧P` | Pause or resume recording |

### Editor tools

`V` Select Object · `S` Rectangle Select · `F` Freehand Select · `R` Rectangle · `U` Rounded Rectangle · `O` Ellipse · `L` Line · `A` Arrow · `D` Double Arrow · `P` Pencil · `T` Text · `C` Speech Bubble · `Q` Oval Bubble · `N` Step Number · `K` Step Letter · `H` Highlighter · `E` Redact Brush · `W` Hide Text · `J` Extract Text · `Y` Pick Color · `I` Paint Bucket · `B` Blur · `X` Pixelate · `G` Spotlight · `M` Magnifier

---

## 15. If something goes wrong

| Problem | What to try |
| --- | --- |
| **Screenshots or recording do not work** | Allow **Screen Recording** in System Settings > Privacy & Security, then quit and reopen CaptureDeck. |
| **A shortcut does nothing** | Another app may be using it. Look for a note under it in **Settings > Hotkeys**, and choose a different one. |
| **Scrolling capture does not scroll** | Allow **Accessibility**. If the panel asks, scroll the page yourself. |
| **Scrolling capture stops early** | The page may have changed while scrolling. Let it finish loading, then try again at a slower speed. |
| **No Mac sound in a recording** | Check **Record the Mac's sound**, and play your video's sound while testing. |
| **No microphone sound** | Turn on **Record the microphone**, choose the right microphone, and allow it in System Settings. Check the mute button. |
| **The video will not play on another device** | Use **H.264** and turn off **Sharper colored text** for your next recording. |
| **Colored text looks soft** | Turn on **Sharper colored text**, and use **Native** resolution. |
| **"Frames dropped" appears** | Try a lower frame rate and close busy apps. |
| **The file is too big** | Pick a smaller size or **Smaller file** in Studio's Export tab, trim it, or next time use 30 fps, **Balanced** or **Compact** quality, or **Standard** resolution. |
| **OCR misreads words** | Choose the language in Settings > Editor > Text recognition, and capture the text larger if you can. |
| **OCR finds no text** | Zoom in on the page before capturing, or drag a tighter box around clear text. |
| **Key presses are not shown** | Turn on **Show pressed keys** and allow **Accessibility**. |
| **A GIF is refused or very large** | GIFs are limited to 90 seconds. Lower the frame rate or width, or save MP4. |
| **Make captions says there is no sound** | The video has no sound track to write down. |
| **The recording controls are hidden** | Check **Show the floating controls**. You can always use `⌃⇧R` or the menu bar icon. |
| **The app icon looks dark** | macOS can restyle icons to match your icon style in System Settings > Appearance. |

Still stuck? [Open an issue](https://github.com/jhrahman/CaptureDeck/issues) and say what you did, what you expected and what happened. Remove anything private from screenshots first.

---

## 16. Your privacy

- The camera, the microphone and speech recognition are used only when you turn them on or ask for them (camera and microphone while recording, speech when you press **Make captions**), and macOS asks first. Captions are made on this Mac.
- CaptureDeck works **on your Mac**. It has no account and no analytics. It goes online only when you ask: to check for a new version (if you switch on **Update CaptureDeck automatically** or press **Check Now**) and to upload a picture to imgbb (only when you press **Upload**). Nothing about you is sent.
- Reading pictures, for **OCR**, **Hide Text**, **Auto-redact** and **Remove BG**, happens on your Mac too. An upload service's API key is kept in the Keychain, never in a settings file or a project.
- Links in QR codes are never opened automatically.
- Screenshots go to your clipboard, and to a folder if you save them. Other apps and clipboard syncing features may be able to read what you copy.
- Unsaved recordings are kept in CaptureDeck's own folder until you save or discard them.
- Before you share anything, look over the whole picture or watch the whole video.

---

<p align="center"><a href="#contents">Back to the top</a> · <a href="README.md">About CaptureDeck</a></p>
