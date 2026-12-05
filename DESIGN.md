---
name: Speedy
description: Local-first indoor cycling on your own smart trainer; the numbers come first.
colors:
  seed-teal: "#1FB5A0"
  primary-dark: "#83D5C5"
  on-primary-dark: "#003730"
  primary-container-dark: "#005046"
  on-primary-container-dark: "#9FF2E1"
  tertiary-dark: "#ACCAE5"
  on-tertiary-dark: "#133348"
  surface-dark: "#0E1513"
  surface-container-low-dark: "#171D1B"
  surface-container-highest-dark: "#303634"
  on-surface-dark: "#DEE4E1"
  on-surface-variant-dark: "#BEC9C5"
  outline-variant-dark: "#3F4946"
  primary-light: "#016B5D"
  surface-light: "#F5FBF8"
  surface-container-low-light: "#EFF5F2"
  on-surface-light: "#171D1B"
  warn-bg-dark: "#4A3B00"
  warn-fg-dark: "#FFD866"
  warn-bg-light: "#FFE9A8"
  warn-fg-light: "#3D2F00"
  data-target-amber: "#F59E0B"
  data-power-blue: "#3B82F6"
  data-power-smoothed-indigo: "#6366F1"
  data-cadence-green: "#10B981"
  data-speed-violet: "#A855F7"
  data-heart-red: "#EF4444"
  rider-you-blue: "#2563EB"
  rider-red: "#DC2626"
  rider-green: "#16A34A"
  rider-purple: "#9333EA"
  rider-orange: "#EA580C"
  rider-cyan: "#0891B2"
  rider-pink: "#DB2777"
typography:
  metric:
    fontFamily: "system-ui (Roboto on Android and web, Segoe UI on Windows, SF Pro on macOS)"
    fontSize: "48px (base; scaled to fill its tile)"
    fontWeight: 600
    lineHeight: 1
    fontFeature: "tnum"
  title-large:
    fontFamily: "system-ui"
    fontSize: "22px"
    fontWeight: 400
    lineHeight: "28px"
  title-medium:
    fontFamily: "system-ui"
    fontSize: "16px"
    fontWeight: 500
    lineHeight: "24px"
  body:
    fontFamily: "system-ui"
    fontSize: "14px"
    fontWeight: 400
    lineHeight: "20px"
  body-small:
    fontFamily: "system-ui"
    fontSize: "12px"
    fontWeight: 400
    lineHeight: "16px"
  label:
    fontFamily: "system-ui"
    fontSize: "14px"
    fontWeight: 500
    lineHeight: "20px"
rounded:
  sm: "4px"
  card: "12px"
  grid: "16px"
  ring: "20px"
  pill: "999px"
spacing:
  xs: "4px"
  sm: "8px"
  md: "12px"
  lg: "16px"
  xl: "24px"
components:
  metric-tile:
    backgroundColor: "{colors.surface-container-low-dark}"
    textColor: "{colors.on-surface-dark}"
    typography: "{typography.metric}"
    rounded: "{rounded.card}"
    padding: "12px"
  status-on-target:
    backgroundColor: "{colors.primary-container-dark}"
    textColor: "{colors.on-primary-container-dark}"
    rounded: "{rounded.pill}"
  status-off-target:
    backgroundColor: "{colors.warn-bg-dark}"
    textColor: "{colors.warn-fg-dark}"
    rounded: "{rounded.pill}"
  overlay-panel:
    backgroundColor: "{colors.surface-dark}"
    textColor: "{colors.on-surface-dark}"
    typography: "{typography.body-small}"
    rounded: "{rounded.card}"
    padding: "6px 10px"
  overlay-pill:
    backgroundColor: "{colors.surface-dark}"
    textColor: "{colors.on-surface-dark}"
    rounded: "{rounded.pill}"
  ride-controls-badge:
    backgroundColor: "{colors.tertiary-dark}"
    textColor: "{colors.on-tertiary-dark}"
    rounded: "{rounded.pill}"
    padding: "3px 10px"
  button-touch:
    height: "48px"
---

# Design System: Speedy

## Overview

**Creative North Star: "The Pain Cave Console"**

A dark room, a trainer, and one bright screen within reach. Everything here serves a rider whose heart rate is high and whose eyes are on the numbers: power, cadence and speed are the loudest things on screen, and the chrome around them recedes. The console is dark by default (Light and System are a choice in Preferences), and the rider tints it with one accent from a short list of seeds.

The visual layer today is **stock Material 3**, derived from a single seed colour with `ColorScheme.fromSeed`, on the platform's system font. Treat that as the current state, not a finished identity: an identity pass may replace the surface look, the type, and the data colours. What it must keep is the behaviour that makes the console usable mid-effort: big tabular numbers that fill their tile, controls large enough to hit when tired, a focus ring you can find from the bike with a controller, and status that never relies on colour alone.

Density follows the screen. Wide windows put the dashboard beside a map or the 3D world; narrow and portrait windows stack. The rider arranges the tiles; defaults should already be good.

**Key Characteristics:**
- Dark-first, one rider-chosen accent, Material 3 tonal roles throughout.
- Numbers are the hero: tabular figures, scaled to fill their tile.
- Touch-sized controls (48px) on phones and tablets; a slimmer bar on desktop.
- Overlays on maps and the 3D world float as translucent surface pills and panels.
- Visual identity is provisional; behaviour and legibility rules are not.

## Colors

One accent seed, Material-derived tonal roles, plus a separate fixed set of data colours for charts and riders.

### Primary
- **Pain Cave Teal** (seed-teal): the default seed. Material derives the whole scheme from it; in the dark theme the working primary is a soft mint (primary-dark) and the on-target container a deep teal (primary-container-dark). The rider may swap the seed for Blue (#2196F3), Green (#4CAF50), Orange (#FF9800), Red (#F44336), Pink (#E91E63) or Purple (#9C27B0) in Preferences; everything below that is a Material role follows the seed.

### Tertiary
- **Controller Slate Blue** (tertiary-dark): marks the panel a game controller is currently driving: the 3px ring around it and the "ride controls" badge on the ring's top edge.

### Neutral
- **Cave Floor** (surface-dark): the dark page background, and at 90% opacity the fill of every overlay on a map or 3D world.
- **Tile Stone** (surface-container-low-dark): card and metric tile fill.
- **Chalk** (on-surface-dark): primary text and numbers; also the focus ring colour.
- **Dust** (on-surface-variant-dark): secondary text, and the note that replaces a unit when a value is blank ("No sensor").
- **Seam** (outline-variant-dark): dashboard grid edges while arranging tiles.
- Light theme equivalents are derived the same way (surface-light, surface-container-low-light, on-surface-light, primary-light).

### Status
- **Off-Target Amber** (warn-bg / warn-fg, dark and light pairs): "off target" against the ERG target. Material has no warning role, so this pair is hand-set at about 8:1 contrast in both brightnesses. On target uses the theme's own primary container pair.

### Data and riders (recorded, not locked)
- **Chart series:** ERG target amber, power blue, 3s power indigo, cadence green, speed violet, heart rate red.
- **Riders:** you are the strong blue dot (rider-you-blue) on the map, elevation profile, standings and in the 3D world; other riders and Compete ghosts take red, green, purple, orange, cyan, pink by slot, cycling after six.
- These are fixed hex values, independent of the accent seed. They are the current choice, open to change in an identity pass; keep each one consistent everywhere it appears in the meantime.

### Named Rules
**The Colour Is Never Alone Rule.** Status carries an arrow, a sign, or a word as well as a colour. "Off target" is amber and also says which way and by how much.

**The One Seed Rule.** Interface colour comes from Material roles derived from the rider's seed. Don't add hand-picked interface hex values; the only fixed values are the status amber pair and the data and rider colours.

## Typography

**Display Font:** the platform system font (Roboto on Android and web, Segoe UI on Windows, SF Pro on macOS)
**Body Font:** the same
**Label/Mono Font:** none distinct; numbers use tabular figures of the system font

**Character:** Undesigned so far: the Material 3 type scale on the system face, with one custom style for the metric number. A future identity pass may bring a display face for the numbers.

### Hierarchy
- **Metric** (600, 48px base scaled to fill the tile, line-height 1, tabular figures): every live number. The tile shrinks or grows it with the space it has, so size comes from the layout, not a fixed value.
- **Title Large** (400, 22px, 28px): secondary readings inside tiles, such as the ERG target.
- **Title Medium** (500, 16px, 24px): the unit beside a metric (scaled with it), section heads.
- **Body** (400, 14px, 20px): tile labels ("Power", "Cadence"), list text.
- **Body Small** (400, 12px, 16px): overlay standings, swatch captions.
- **Label** (500, 14px, 20px): buttons, chips, gear readout.

### Named Rules
**The Steady Digits Rule.** Any number that updates live uses tabular figures, so digits don't jitter as values change. The theme sets tabular figures on every text role, so themed text gets this for free; a hand-built `TextStyle` (chart painters, `metricNumberStyle`) must set it itself.

**The Fill The Box Rule.** A metric's size comes from its tile. Don't hard-code a bigger font to make a number stand out; give its tile more room.

## Layout

- **Breakpoints:** a window 720px or wider gets the left dock beside the page (72px icons only, 208px with labels, remembered); narrower gets it as a drawer behind a menu button. 1000px or wider is the wide layout: dashboard beside map or world, side by side. Below that, including portrait, everything stacks. Wide content stops growing at 1400px.
- **Touch vs desktop:** Android, iOS and Fuchsia are touch UIs and get 48px minimum controls; desktop keeps a slimmer control bar.
- **Dashboard grid:** tiles the rider can rearrange into sides; while arranging, each side shows a 16px-radius outline that turns primary when a tile hovers over it.
- **Fill the window:** on the dashboard, the header (view switch, record bar) stays put and grid rows stretch to fill the height left, from 100px up to a 240px cap; both sides share one row height so they end level. Only the tiles scroll when even 100px rows don't fit. While arranging, and in windows under 480px tall, rows stay at 100px and the whole page scrolls.
- **Spacing rhythm:** 4 / 8 / 12 / 16 / 24px. 16px is the common page and panel padding, 12px the metric tile padding, 24px the roomy padding for dialogs and empty states.

## Elevation & Depth

Left open while the visual layer is provisional. Currently the app is mostly flat: depth comes from Material 3 tonal surfaces (a card is one tone above the page), not shadows. Panels that sit over a map or the 3D world float as the page surface at 90% opacity (85% for some world-view labels) with no shadow. The one shadow is the rider marker on the map (blur 4, black at 45%), which lifts the dot off the map tiles.

## Shapes

Material's soft corners. Cards and overlay panels use 12px. The dashboard grid outline is 16px, and the ride ring around the active panel is 20px. Anything small and floating (status chip, map and world labels, the ride-controls badge, chart legend chips) is a full pill (999px). Hairline 3 to 4px radii appear only on tiny chart marks.

## Components

### Buttons
- **Character:** Big, plain, findable.
- **Shape and style:** stock Material 3 (filled, outlined, text, elevated, icon). On touch UIs they are at least 48px.
- **Hover:** an on-surface tint at 16% over the button.
- **Pressed / Focus:** an on-surface tint at 24%, and when focused a 3px on-surface ring drawn outside the button, so a controller user can find focus from the bike.
- Material's own hover and focus tints are deliberately overridden as too faint.

### Metric Tile (signature)
- A card (12px radius, tile-stone fill, 12px padding) with the label in body text on top, and below it the metric number with its unit on a shared baseline, scaled to fill the remaining space.
- When the value is blank the unit is replaced by a short reason in Dust ("No sensor", "Add profile"), scaled with the number.

### ERG Stepper Tile
- A card (8px padding) with − and + as full-height tonal paddles (16px radius; 56px wide on desktop, 72px on touch) either side of the target. The target, or the grade on the road, is a metric number in primary that grows with the tile. Above it is the ERG/Road switch, or the plan's note; below it is the step size, or the gear bar on the road. The paddles grow with the tile, so a bigger tile is easier to hit mid-effort.
- Narrow tiles, such as the Map and Chart views' metric strip, size the paddles from the width available: the middle keeps 120px where possible, and a paddle never goes below the tap minimum (48px touch, 40px desktop). The gear bar drops to its "Gear n" label below 120px of middle. Under 64px of middle (the strip on a phone), the target sits above "Gear n" when on the road, then − and + side by side with 4px padding and a 4px gap, so a 108px tile still gives two 48px buttons. The phone strip's top row is power 2 : ERG 2 : time 1, which keeps the tile at least that wide on a 360px screen. The ERG/Road switch and step size then stay on the dashboard's tile.

### Target Status Chip
- A pill under a power reading: primary-container pair when on target, the amber pair when off, always with an arrow and signed difference.

### Map and World Overlays
- Surface at 90% opacity, 12px panels for multi-line content (group standings: rank, rider colour dot, name, distance) and pills for single labels. No shadow, no border.

### Ride Ring
- The panel a controller drives gets a 3px tertiary ring (20px radius) with a pill badge on its top edge; the active panel gets a 1.5px primary ring.

### Navigation
- A left dock (rail) at 720px and wider, icons only (72px) or with labels (208px), the choice remembered; a drawer behind a menu button below 720px.

### Choosers
- Theme mode is a Material segmented button (Dark / Light / System). Palette is a row of 44px colour circles with a check on the current one; choosing applies and saves immediately.

## Do's and Don'ts

### Do:
- **Do** take every interface colour from the Material role derived from the rider's seed (primary, primaryContainer, surface, onSurfaceVariant, outlineVariant).
- **Do** use tabular figures for every live number, and let the tile size the number.
- **Do** give every control on a touch UI at least 48px, and keep the 3px on-surface focus ring.
- **Do** pair every status colour with an arrow, sign, or word.
- **Do** float overlays on maps and the 3D world as 90%-opacity surface panels (12px) or pills.
- **Do** check new screens in both dark and light themes.

### Don't:
- **Don't** add hand-picked interface hex values; the only fixed colours are the amber status pair and the data and rider colours.
- **Don't** reuse a data or rider colour for interface meaning (a blue button is not "power").
- **Don't** fall back to Material's faint default hover and focus tints on buttons.
- **Don't** use a fixed font size to emphasise a metric; resize its tile.
- **Don't** treat the stock Material look as the finished identity; it is a placeholder an identity pass may replace.
