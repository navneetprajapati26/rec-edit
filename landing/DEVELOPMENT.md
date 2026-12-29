# Landing page development

Setup, build settings and deployment are in [README.md](README.md). Paths here are
relative to `landing/` unless they start with `../`.

## Structure

- `app/layout.jsx` holds the metadata and imports the global styles in
  `app/style.css`.
- `app/site.mjs` reads `PAGES_BASE_PATH` and `SITE_URL`, and holds the GitHub link
  and site description. `app/sitemap.js` and `app/robots.js` use it.
- `app/page.jsx` is the home page: a typographic hero with an animated recorder
  illustration, the formats section, the studio tour, the feature sections, the MCP
  explanation and the JSON-LD data. Ente's short headlines and product-led sections
  informed the hierarchy.
- The `formats` list in `app/page.jsx` draws each canvas from the built-in layouts in
  `../lib/features/editor/edit_model.dart`. Update both together.
- `app/PlatformLogos.jsx` holds the platform logos as inline single-color SVG paths
  from Simple Icons. RECedit exports files and does not upload to these platforms, so
  keep the copy clear about that. The footer carries the trademark note.
  In the hero they float as bubbles inside the orange poster, sized with container
  units so the artwork scales as one piece.
- `app/StudioStage.jsx` renders the two screenshot tours. Each detail button zooms
  the image around a control or timeline region; Whole workspace resets the view.
- `app/ToolBrowser.jsx` shows the MCP tools by category, with an example request for
  each and a search across all of them. `app/tools.json` is a snapshot of all 210 tool
  headings, descriptions and permissions from `../MCP_TOOLS.md`. Refresh it when that
  registry changes.
- `app/toolCategories.mjs` puts each tool in one category. After adding, renaming or
  removing a tool, update its list: the build stops if a tool is missing, unknown or
  listed twice. It also hides generated descriptions that only repeat the tool name.
- The page is static HTML so search engines can read it. It links to the Flutter
  app at `app/` and does not embed it in an iframe.

## Style and images

- The SVG logos come from `../assets/logo`. The system color scheme selects the
  wordmark. Orange is `#FF5F20` and the light wordmark uses `#393030`.
- `public/og.jpg` is the 1200 × 630 social image. `favicon.png` and `icon-192.png`
  are the site icons.
- Reduced-motion preferences disable animation and smooth scrolling.
- The setup and library JPEGs show the Flutter web app in a clean Chrome profile.
  To refresh them, run `fvm flutter build web` in the repository root, serve
  `../build/web`, and capture All Recordings and New Recording with no personal
  recordings or selected devices.
- The timeline editor section uses `public/editor.webp`, a compressed copy of
  the supplied editor screenshot. Its full-size link keeps the timeline labels readable.

## Manual checks

- Resize below 720 px, switch the system theme and enable reduced motion.
- Pick a few MCP tool groups, then search for `webcam`.
- Use the studio tour and open each full-size screenshot.
- After a deploy, open the landing page, follow Start recording to `app/`, and
  check that `og.jpg` and `sitemap.xml` load.
