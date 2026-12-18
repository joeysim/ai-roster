# Liquid Glass Review — AI Roster

**Scope.** Popover (`PopoverView.swift`), Settings (`SettingsView.swift`, `SettingsWindowController.swift`), glass primitives (`GlassKit.swift`), menu bar label (`AIRosterApp.swift`). Reference: WWDC25 session 219. Screens: `/tmp/aiusage-screens/`.

## Session-219 principles that apply here

1. **Two layers.** Glass belongs to the navigation/control layer floating above content. Lists and tables stay in content; glass there competes with controls and muddies hierarchy.
2. **No glass on glass.** Stacked glass reads cluttered. Elements over glass use fills, transparency, or vibrancy — not another sheet of glass.
3. **One variant.** Regular adapts and stays legible anywhere; Clear only works over media-rich content with a dimming layer. This app uses Regular only.
4. **Adaptive legibility.** Small controls flip light/dark; large containers (menus, sidebars) adapt without flipping. Shadows deepen over text; tint and dynamic range shift to keep labels legible.
5. **Concentricity.** Nested radii follow inner = outer − padding so controls nest into rounded corners.
6. **One floating plane per scope.** Related controls share one glass plane and morph between states.
7. **Selective tinting.** Tint only the primary action; other color lives in content. Opaque fills break the material.
8. **Accessibility ships with native glass.** Reduce Transparency → frostier; Increase Contrast → near-b/w plus a contrast border; Reduce Motion → no elastic morphs. Use scroll-edge effects under floating glass.

## Audit

| Principle | Current code | Verdict |
|---|---|---|
| Glass only in control layer | `GlassPanelBackground` is the whole popover, rows included (`PopoverView.swift:14`) | **Violates** |
| No glass on glass | `glassHoverRow`, `GlassSegmentedControl`, `GlassIconButton`, `GlassPillButtonStyle`, `GlassBubble` all sit on the glass panel; `GlassBubble` adds a second material (`.hudWindow`) (`GlassKit.swift:66–330`) | **Violates** |
| Adaptive, no hardcoded look | White→dark tint gradient + specular/caustic, dark-biased, ignores `colorScheme` (`GlassKit.swift:34–64`) | **Violates** |
| Legibility | `.secondary`/`.tertiary` at 10 pt over glass; `Color.primary` assumes a dark panel, so Light Mode puts black text on a dark sheet | **Partial** |
| Concentricity | Row hover 14 pt at 4 pt inset (ok); Settings rows 14 pt at 8 pt inset, unrelated to window radius | **Partial** |
| Scope grouping | Worst/Grouped, refresh, gear are three separate glass blobs (`PopoverView.swift:30–53`) | **Violates** |
| Selective tinting | Prominent pill is `white.opacity(0.92)` — an opaque fill (`GlassKit.swift:256`) | **Violates** |
| Accessibility modifiers | `accessibilityReduceMotion` guarded in three places; no Reduce Transparency or Increase Contrast handling in `Sources/AIRoster` | **Violates** |
| Motion | Thumb, spin, and number transitions guarded; `glassHoverRow` animates unconditionally (`GlassKit.swift:296`) | **Partial** |
| Scroll edge | The 8+ account `ScrollView` meets the header with no edge effect (`PopoverView.swift:66–72`) | **Missing** |

Matches to keep: semantic green/yellow/red already live in the content layer; capsules share continuous curvature; the menu bar label is system chrome (`AIRosterApp.swift:73–88`) and needs no glass.

## Prioritized changes

1. **P0 — Separate content from chrome** (`PopoverView.swift`, `GlassKit.swift`). Render the account list on a standard/opaque surface with `Color.primary` text; replace `glassHoverRow`'s gradient, border, and shadow with a flat hover fill. Removes the worst glass-on-glass.
2. **P0 — Group controls into one glass scope** (`PopoverView.swift` header, `SettingsView.swift` toolbar). Use `GlassEffectContainer` + `.glassEffectID` (macOS 26) or one capsule cluster for Worst/Grouped + refresh + gear, and one glass segment for the tabs. Drop the per-button glass backgrounds.
3. **P0 — Replace the opaque white pill with an accent-tinted glass pill** (`GlassPillButtonStyle`); keep "Add account" as the single tinted primary action.
4. **P1 — Make tints adaptive.** Drive panel/tint colors from `@Environment(\.colorScheme)`, or drop the hand-rolled overlays on macOS 26 so `glassEffect` and standard materials handle both appearances.
5. **P1 — Accessibility fallbacks.** Handle `accessibilityReduceTransparency` (opaque panel) and `colorSchemeContrast` (near-b/w + 1 pt border); guard `glassHoverRow` with `accessibilityReduceMotion`.
6. **P1 — Concentricity + scroll edge.** Derive Settings row radius from the window radius (outer 20 → rows 12 at 8 pt inset); add a scroll-edge effect on the popover `ScrollView` (macOS 26).
7. **P2 — Tooltip.** Replace the second-material `GlassBubble` with a plain vibrancy callout (no glass-on-glass).

## Taste decisions to keep

Dense worst-first rows, single-line metadata, no cards; Worst/Grouped default with provider headers; green/yellow/red at 70/90 in content; compact 340 pt no-scroll popover; account management only in Settings; template favicons, 16 pt menu bar, 13 pt text. The fix flattens decoration, not density.
