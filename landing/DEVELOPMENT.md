# Landing page development

Setup, build settings and deployment are in [README.md](README.md). Paths here are
relative to `landing/` unless they start with `../`.

## Structure

- `app/layout.jsx` holds the metadata and imports the global styles in
  `app/style.css`.
- `app/site.mjs` reads `PAGES_BASE_PATH` and `SITE_URL`, and holds the GitHub link
  and site description. `app/sitemap.js` and `app/robots.js` use it.
- `app/page.jsx` is the home page, in this order: hero with the editor screenshot,
  formats, studio tour, Publish tab, feature tiles, phone camera, MCP, downloads, questions and the
  closing call to action. It also holds the JSON-LD data.
- `release` in `app/site.mjs` sets the version shown on the page and the Mac and Android
  download links. After a release, raise it and check the file sizes in the download cards.
- The `formats` list in `app/page.jsx` draws each canvas from the built-in layouts in
  `../lib/features/editor/domain/edit_model.dart`. Update both together.
- `app/PlatformLogos.jsx` holds the platform logos as inline single-color SVG paths
  from Simple Icons. RECedit exports files. Only the Mac app uploads, and only to YouTube, Instagram and
  LinkedIn, so keep the copy clear about that. The small print in the Publish section says what `release` can
  do: correct it (and the first question) when a version with the Publish tab and LinkedIn is out. The footer carries the trademark note.
  In the hero they are the round bubbles under the screenshot.
- `app/StudioTour.jsx` is the six-step tour. Each step has one screenshot and close-up
  buttons that zoom to a part of it; the zoom origins are in the `steps` list.
- `app/Shot.jsx` renders the screenshots: `Shot` for a whole window (with a smaller copy
  for phones) and `Crop` for a detail.
- `app/ToolBrowser.jsx` shows the MCP tools by category, with an example request for
  each and a search across all of them. `app/tools.json` is a snapshot of all 218 tool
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
- `public/share.jpg` is the 1200 × 630 image WhatsApp and LinkedIn show for a shared link. `favicon.png` and `icon-192.png`
  are the site icons.
- Reduced-motion preferences disable animation and smooth scrolling.
- `public/shots/` holds the screenshots, all from the Mac app in its dark theme. Whole
  windows are 2480 × 1560 WebP files without the title bar, each with a `-1240` copy.
  The `crop-*` files are details cut from them (and from Settings) for the feature tiles.
- `crop-publish-*` and `crop-notice` show the real Publish tab with made-up accounts, drawn by a temporary
  widget test at twice the size, so that no real account or upload is needed. Never show real account names.
- To refresh them, set Settings → General → Appearance to Dark, use a 1240 × 812 window
  on a Retina display, and capture the same screens. Do not publish the phone pairing
  code, an MCP token, or device, window and file names that are private. When a crop
  changes size, update its `width` and `height` in `app/page.jsx`.
- The phone in the phone camera section is drawn with CSS; it is not a screenshot.
- `share.jpg` shows the logo, the headline and the editor. Apps keep an old image for days, so
  save a changed one under a new name and update it in `app/layout.jsx` and `app/page.jsx`.
- The developer link is `developer` in `app/site.mjs`.

## Manual checks

- Resize below 720 px, switch the system theme and enable reduced motion.
- Pick a few MCP tool groups, then search for `webcam`.
- On a phone, open the menu, follow a link and check that the menu closes.
- On a phone, swipe the video formats from left to right.
- Go through the six tour steps, try a close-up in each and open a full-size screenshot.
- Open each question, and check that both download links start a download.
- After a deploy, open the landing page, follow Start recording to `app/`, and
  check that `share.jpg` and `sitemap.xml` load.
