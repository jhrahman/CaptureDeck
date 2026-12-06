# Prompt for Claude Code

Paste this into Claude Code from the CaptureDeck repo root:

---
Replace the current page at `docs/tvc/` (served at https://jhrahman.github.io/CaptureDeck/tvc/) with the redesigned product page in `capturedeck-tvc-page/` (index.html + app.js).

Requirements:
1. Keep it a static page (no build step) so GitHub Pages serves it as-is. Put `index.html` and `app.js` in the same folder as the existing `capturedeck-tvc.mp4`; the video is loaded from `./capturedeck-tvc.mp4`.
2. Replace the placeholder logo SVG in the nav with the real CaptureDeck "Record Lens" logo from the app's assets (D inside C with viewfinder corners). Keep the brand teal `#1D87A9` exactly.
3. In the main Download button, replace the laptop icon with Apple's official logo mark (SVG from Apple's marketing resources), coloured with `var(--onbrand)`.
4. Replace the mock editor screenshot in the "editor" section with a real screenshot of the CaptureDeck editor, and make the tool lists under the Annotate / Redact / Image / Beautify tabs (in `app.js`, `TABS`) match the tools the app really has. Remove any I assumed that do not exist.
5. Check every claim on the page (capture modes, shortcuts, "free", "open source") against the app and the repo, and correct the copy.
6. Keep: dark + light theme toggle (CSS variables in `:root` and `:root[data-theme="light"]`), the theater-mode film player (dims the page, Esc or click outside closes), accessible focus rings, 44px touch targets.
7. Add a poster frame from the film as the thumbnail on the film block, and add Open Graph / Twitter meta tags using it.
8. Verify the download links: `https://github.com/jhrahman/CaptureDeck/releases/latest/download/CaptureDeck.dmg` only works if the release asset is named exactly `CaptureDeck.dmg`.
---
