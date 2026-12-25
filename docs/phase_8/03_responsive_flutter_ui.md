# 03 — Responsive Flutter UI

Breakpoint utilities live in [responsive.dart](file:///Users/navneetprajapati/experiment/me/sr_tool/lib/core/platform/responsive.dart).

| Class | Width | Primary Layout |
| --- | --- | --- |
| `compact` | `< 600 px` | Mobile home + bottom nav + CapCut-inspired mobile editor with bottom sheets |
| `medium` | `600–899 px` | Tablet `NavigationRail` + adaptive studio/editor |
| `expanded` | `900–1199 px` | Compact desktop workspace |
| `desktop` | `1200–1599 px` | Full 3-column desktop editor with splitters |
| `largeDesktop` | `>= 1600 px` | Wide desktop workspace |

## Adaptive Screens
- `LibraryScreen`: Bottom navigation bar & FAB on phones; `NavigationRail` on medium tablets; 195 px sidebar on desktop.
- `StudioScreen`: Sources & Layout open in modal bottom sheets on phones; 2-column or 3-column panels on tablets and desktops.
- `EditorScreen`: Stacked preview + transport + scrollable timeline + bottom horizontal tool strip on phones; resizable Adobe-inspired workspace on desktop.
- `TimelineView`: Switches toolbar to a horizontal `SingleChildScrollView` below 680 px to prevent overflow.
