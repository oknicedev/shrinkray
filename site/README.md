# ShrinkTank landing page

One self-contained page (`index.html`, no outside requests) with a live drag-and-drop demo.

| File | What it is |
|---|---|
| `index.html` | The page. Hand-written HTML, CSS and JS. |
| `og.jpg` | Social preview (1200×630), drawn by `swift scripts/assets/draw.swift og`. |
| `install.sh` | Copy of `scripts/install.sh`, served at `https://shrinktank.oknice.dev/install.sh`. |
| `build.mjs` | Refreshes the `install.sh` copy and sanity-checks the page. |

Preview: `python3 -m http.server 4174 --directory site`, then open http://localhost:4174.

Deploy: pushing to `main` deploys through Cloudflare Workers Builds (config in `wrangler.jsonc`,
build command `node site/build.mjs`). Check afterwards:
`curl -fsSL https://shrinktank.oknice.dev/install.sh | head -3`.
