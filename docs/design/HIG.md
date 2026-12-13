# Silica Human Interface Guidelines

How Silica looks, reads and behaves. Every built-in screen follows this
document; third-party apps get it for free by building on `silica_ui::kit`.
The values below are the design tokens in `system/desktop/ui/src/tokens.rs`;
when the two disagree, the code is wrong. Goldens (`tools/golden.sh`) hold
every screen to this document.

## 1. Principles

1. **The content is the interface.** Chrome is translucent and recedes;
   windows, documents and pages carry the colour.
2. **Say what the person can do, in their words.** No service names, protocol
   names, capability jargon or raw numbers outside System Report.
3. **Show only what is true.** A value the system cannot measure is not shown.
   A control that cannot act is not drawn.
4. **Everything live.** State changes appear without a Refresh button; a
   service restarting shows a designed state, not a stale value.
5. **Keyboard, screen reader, any language, any scale** — from the first
   widget, never as a later pass.

## 2. Layout

There is no top menu bar. The Dock at the bottom of the screen holds apps on
its left and the status cluster on its right (time and date, network, sound,
privacy, Control Center). Window controls sit on the right of the title bar.

**Spacing scale (logical px):** 4, 8, 12, 16, 20, 24, 32. Content insets are
16 in windows, 20 in sheets and popovers. Related controls are 8 apart, groups
16, sections 24. Nothing is placed by an unexplained number.

**Sizes:** controls 28 tall (regular) and 22 (small); list rows 32 (single
line) and 44 (with subtitle); title bar 44; sidebar 220 wide; Dock icons 48
(user setting 32–80).

**Text never truncates silently.** Layout measures shaped text. If space runs
out, labels wrap; single-line values end in an ellipsis and expose the whole
string as their accessible value and tooltip.

**Mirroring:** in right-to-left locales the whole layout mirrors, including
window controls and the Dock order; media controls and clocks do not.

## 3. Type

Noto Sans (Regular, Medium, Bold) and Noto Sans Mono, with Noto fallbacks per
script. Shaped with kerning and ligatures. Minimum UI size 11.

| Style | Size / line | Weight | Use |
| --- | --- | --- | --- |
| Large title | 34 / 41 | Bold | First-run, empty states |
| Title | 26 / 32 | Bold | Page headings |
| Title 2 | 20 / 25 | Bold | Section headings in content |
| Title 3 | 17 / 22 | Medium | Sheet and popover headings |
| Callout | 15 / 20 | Regular | Secondary headings, prominent values |
| Body | 13 / 17 | Regular | Default text, controls, rows |
| Footnote | 12 / 16 | Regular | Descriptions under rows |
| Caption | 11 / 14 | Medium | Dock labels, badges, timestamps |

Emphasis uses weight (Medium), never a different size inside a line.

## 4. Colour

Two appearances, **Light** and **Dark**, plus an **accent** the person picks
(Blue default; Purple, Pink, Red, Orange, Yellow, Green, Graphite). Colours are
named by role, never by hue: `label`, `secondary_label`, `tertiary_label`,
`separator`, `control_fill`, `accent`, `destructive`, `success`, `warning`,
`window_background`, `content_background`. Body text meets WCAG 4.5:1 against
its background in both appearances, including over glass (the material's
adaptive tint guarantees it). Increase Contrast raises every pair to 7:1 and
draws control borders.

## 5. Shape and depth

Corners are concentric: an inner radius equals the outer radius minus the
inset between them.

| Element | Radius |
| --- | --- |
| Window | 16 |
| Dock, panels | 22 |
| Sheets, popovers, cards | 12 |
| Controls, fields, list selections | 8 |
| Buttons in toolbars, tags, Dock tooltip | capsule |

Elevation is a stack of two soft shadows (ambient + key) per level:
0 flat content, 1 cards and controls, 2 unfocused windows and the Dock,
3 the focused window, 4 popovers and menus, 5 sheets and alerts. The focused
window is always the deepest window shadow on screen. Windows also carry a 1 px
inner rim (light in Dark, dark in Light) so edges read on any wallpaper.

## 6. Materials (glass)

Glass is drawn by the compositor behind regions an app declares; apps never
blur. Materials, thinnest to thickest: `hud`, `dock`, `popover`, `toolbar`,
`sidebar`, `panel`. Each samples what lies beneath, blurs it in linear light,
lifts saturation, adds the appearance tint, bends a narrow band along its edge
(refraction) and catches a specular rim on its top edge. Text on glass uses
`label` colours; the material darkens or lightens itself under busy content so
text stays legible.

**Reduce Transparency** replaces every material with its opaque token colour.
Glass is used for chrome only — never for documents, text fields or list
contents.

## 7. Motion

Durations: 120 ms (hover, press), 200 ms (popovers, toggles), 320 ms (windows,
sheets, Dock). One spring for movement (response 0.32 s, damping 0.86).
Motion explains where something came from or went (a window minimizes into its
Dock icon; a popover grows from its button). **Reduce Motion** replaces
movement with a 120 ms fade. Nothing animates while idle.

## 8. Controls

Buttons: primary (accent fill, one per view, default for Return), secondary
(control fill), plain (text only), destructive (red text; red fill only in the
confirming alert). Labels are verbs in sentence case ("Move to Trash", not
"OK"). Toggles change a setting immediately; checkboxes choose options that are
applied with a button. Every control has a visible focus ring (accent, 3 px,
outside the shape) when reached by keyboard, a pressed state, a disabled state
and an accessible name.

## 9. Windows

New windows open centred on the active display at the size the app declares,
cascading only if another window already sits there; the size and place a
person leaves a window at is remembered per app. Title bars are part of the app
(toolbar material) with drag regions the app declares. Controls on the right:
minimize, zoom, close as glass circles that show their symbol on hover. Double-
clicking the title bar zooms. Dragging to a screen edge tiles.

## 10. Writing

- Sentence case for buttons, labels, descriptions and messages ("Move to
  Trash", "Show seconds in the clock"). Title case only for app names, window
  titles and Settings page names ("Software Update").
- Second person, present tense, short: "Your files are encrypted on this disk."
- Name what the person sees, never what implements it. Banned outside System
  Report: service and process names (`netd`, `fsd`, `sessiond`, `pkgstore`),
  protocol and IDL terms (`cap`, `capability`, `endpoint`, `badge`, `grant`,
  `scope`), kernel terms, hexadecimal device ids, MTU, TIME_WAIT, slot letters.
  The privacy UI says "Can read and change your files", not "Home Vault (RW)".
  The list the hardcoding gate enforces is `docs/design/banned-terms.txt`.
- Numbers in human units with the locale's formatting ("3.2 GB free").
- Errors say what happened and what to do: "Couldn't connect to the internet.
  Check that the cable is plugged in." Never a status code alone.
- Empty states say what will appear and how to make it appear.
- Every string lives in the app's message catalog; plurals and arguments use
  the catalog's formatting, never string concatenation.

## 11. Icons

Symbols are drawn from SVG sources in `system/desktop/ui/icons/` on a 16 px
grid with 1.5 px strokes, rasterized at build for each scale. App icons are a
rounded square (squircle) with a two-tone glyph and a soft inner highlight;
every app ships one in its manifest, and an app without one gets the generic
icon, never a letter.

## 12. Accessibility

Every widget publishes one accessibility node (role, name, value, actions).
Tab moves through every control in reading order; arrow keys move inside
groups; Return activates the default button; Escape cancels sheets and
popovers. Text Size scales every type style. Zoom, Increase Contrast, Reduce
Motion and Reduce Transparency apply system-wide and live.
