# CaptureDeck editor redesign: handoff for Claude Code

These `.dc.html` files are design references, not code to ship. Read them for layout, spacing, colours, copy and behaviour, then rebuild them in SwiftUI/AppKit. They only render inside Claude's design viewer.

Accent: #1D87A9 (primary button #16708D). Tokens are in the `<style>` block of each file (`--bg`, `--panel`, `--accent`...). Map them to `DesignSystem/EditorTheme.swift`.

## Boards
| File | What it shows |
|---|---|
| Main.dc.html | Tabbed editor: Annotate / Redact / Image / Beautify, pinned Select-Area-Lasso, right inspector |
| Redact.dc.html | Redact tab, Auto-redact scan/review/hide flow |
| Beautify.dc.html | Looks row + background/layout/shadow/window panel |
| Save-Menu.dc.html | Save split button menu, formats, quality, editable project |
| Share-Menu.dc.html | Share menu, Drive and imgbb upload flows |
| Settings.dc.html | Settings, Recording page |
| Editor-flat-ribbon.dc.html | Current v0.3.0 ribbon, for comparison |

## Where it lands in the repo
- Tabs: add a `tabs` list above `groups` in `EditorToolRegistry` (`Sources/EditorUI/EditorTool.swift`); pinned group = select, rectangleSelect, lasso.
- Ribbon + tab strip: `ToolRibbonView.swift`. Options bar: `ToolOptionsView.swift`.
- Title bar: move crop/rotate/flip out of `NSToolbar` (`EditorWindowController.swift`) into the Image tab; use `NSMenuToolbarItem` for Save and Share.
- Right inspector (Adjust, Beautify, Auto-redact, Stamp, Remove BG): new `NSHostingView`, 296-320 pt.
- Formats: `ImageFileFormat` in `Platform/FileSaver.swift` has png/jpeg/tiff only. Add heic, webp, avif cases + encoders.
- Auto-redact: `EditorEngine/TextDetector.swift` (words) + regex for emails/phones/cards/keys; faces need Vision face detection; names need NaturalLanguage. Hide modes = `RedactionMode` (blur, pixelate, solid).
- Beautify/Adjust: apply non-destructively in `EditorDocument.flattenedImage()`.
- Free single-key shortcut: only Z. Stamp = Z, Measure = Shift+M, Auto-redact = Shift+E.
- Upload (Drive, imgbb) does not exist yet. Keep API keys in Keychain.
