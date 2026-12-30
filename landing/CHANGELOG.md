# Changelog

## 0.1.0
- Added the responsive Next.js homepage with themed Flutter wordmarks, animated recorder artwork and reduced-motion support.
- Added full-size Flutter web screenshots of the recording setup and library.
- Documented local development and screenshot refresh steps.

- Added the timeline editor to the studio tour with a full-resolution product screenshot.

## Unreleased
- Moved the site into the RECedit repository under `landing/`. The old `rec-edit-webpage` repository will be deleted.
- One workflow now publishes the landing page and, under `app/`, the Flutter web app.
- Made every build a static export and removed `npm start`. Added the `SITE_URL` build setting next to `PAGES_BASE_PATH`.
- Added Start recording buttons that open the web app.
- Added search and social metadata, a social image, a sitemap, a robots file and JSON-LD.
- Replaced the 2.5 MB editor screenshot with a compressed WebP version (about 220 KB).
- Expanded the studio tour with capture, layout, editing, asset, library and export details.
- Added a searchable local MCP tool reference, permission guidance, workflow examples and GitHub source links.

- Redesigned recording setup and timeline editor as interactive screenshot tours with selectable detail views.
- Added a formats section for tutorials, full-length videos, reels, shorts and social posts, with platform logos on each card.
- Added floating platform logos and a "You’re the creator" message, linked to the MCP section, to the hero artwork.
- Explained MCP in plain language and grouped the tool reference into 11 categories with example requests.
- Redesigned the page around new dark-theme screenshots of the Mac app: a full-width hero, a six-step studio tour with close-ups, and feature tiles for the timeline, silence removal, layouts, assets, video details and export.
- Added sections for the phone camera, downloads (browser, Mac and Android) and common questions, and a header that stays in view on large screens.
- Replaced the old light screenshots and rebuilt the social image.
- Made the video formats one row to swipe on phones and tablets, added an About the developer section, and replaced the social image with the logo, headline and editor (`share.jpg`).
- Made the header one slim row on phones and tablets, with a menu button (`SiteNav.jsx`) in place of the sideways link row.
- Moved the hero buttons under the introduction, made them larger with record and download icons, and made them full width on phones.
- Moved the site to `recedit.xyz`, served from the domain root.
