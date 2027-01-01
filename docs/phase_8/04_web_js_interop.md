# 04 — Web JS Interop

RECedit Web uses **modern `dart:js_interop`** (no deprecated `dart:html` or legacy `dart:js`).

## Files
- [web_backend.dart](file:///Users/navneetprajapati/experiment/me/sr_tool/lib/core/platform/web_backend.dart) — `@JS('recedit.*')` external bindings returning `JSPromise<JSString>`, `JSNumber`, `JSString`.
- [media_widgets_web.dart](file:///Users/navneetprajapati/experiment/me/sr_tool/lib/core/platform/media_widgets_web.dart) — `HtmlElementView.fromTagName(tagName: 'div', onElementCreated: ...)` attaching live `<video>` / `<canvas>` surfaces directly to the DOM so raw video frames never cross Dart.
- [bridge_client_web.dart](file:///Users/navneetprajapati/experiment/me/sr_tool/lib/features/mcp/data/bridge_client_web.dart) — Extension-type wrapper around browser `WebSocket`.

## Wasm Readiness
`fvm flutter build web --release --no-pub` reports **Wasm dry run succeeded**.
