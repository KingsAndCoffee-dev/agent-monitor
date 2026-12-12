# Web link

Files: `site/app/index.html`, `app.js`, `reader.js`; look shared in `app.css`, `render.js`. Deployed by `.github/workflows/pages.yml`.

- **Inputs:** the `.claude` folder the visitor chooses; optional `grok-usage.json` and `agy*.json` files.
- **Process:** `reader.js` applies the Claude rules of `windows/Core` (it is a separate copy: change both).
- **Output:** the same card data the downloaded version draws.

## Rules
- Nothing can be chosen until the permission box is ticked.
- The page's Content-Security-Policy has `connect-src 'none'`. Keep it: nothing opened may be uploaded.
- No prompt, reply or command text is kept or shown.
- Cannot show plan limits or sign-in status; say so on the page.
- Live updates need the folder picker (Chrome, Edge); others get a snapshot.
