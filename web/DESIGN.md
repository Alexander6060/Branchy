---
name: Branchy website
description: Web typography, Git lanes and controls for the Branchy landing page.
colors:
  mint: "#53ebbb"
  petrol: "#0d2828"
  ground: "#060f10"
  text: "#f3faf8"
  detail: "#b7c8c6"
  line: "#d0fff61c"
  selected: "#18423c"
  download-ink: "#05221c"
typography:
  display: { fontFamily: "Onest, system-ui", fontSize: "clamp(4.25rem, 7vw, 6rem)", fontWeight: 600, lineHeight: 1.04, letterSpacing: "-0.04em" }
  headline: { fontFamily: "Onest, system-ui", fontSize: "clamp(2.25rem, 3.7vw, 3.25rem)", fontWeight: 600, lineHeight: 1.08, letterSpacing: "-0.04em" }
  body: { fontFamily: "system-ui, sans-serif", fontSize: "1.075rem", fontWeight: 400, lineHeight: 1.6 }
  label: { fontFamily: "system-ui, sans-serif", fontSize: "0.9375rem", fontWeight: 500 }
rounded:
  row: "8px"
  control: "11px"
spacing:
  icon: "10px"
  section: "clamp(84px, 9vw, 138px)"
components:
  download:
    backgroundColor: "{colors.mint}"
    textColor: "{colors.download-ink}"
    rounded: "{rounded.control}"
    padding: "0 25px"
  navigation:
    typography: "{typography.label}"
  view-selected:
    backgroundColor: "{colors.selected}"
    textColor: "{colors.mint}"
    rounded: "{rounded.row}"
  worktree-example:
    backgroundColor: "{colors.petrol}"
    textColor: "{colors.text}"
  draft:
    textColor: "{colors.text}"
    padding: "12px"
---

# Design System: Branchy website

## Overview

**Creative North Star: "Junction"**

The website borrows the split B and Git lanes from the [Mac app](../DESIGN.md). The lanes pass behind the app window. Keep the centre clear for the heading and download link.

**Key characteristics**

- Ringed branch tips on mint and indigo lanes
- A single frame for the Atlas screenshots

## Colors

Mint marks the download, keyboard focus and selected labels. Pair those labels with a dark teal fill. Use petrol for the worktree example and closing section against the darker page background.

## Typography

Set headings and the wordmark in Onest. Use the system face for copy and controls. At 760px and below, scale the main heading with `clamp(2.85rem, 12vw, 4.25rem)` and set body copy to 1rem.

## Layout

Centre the preview at 86% width, up to 1120px. Hide branch labels at 960px and below. At 760px and below, widen the preview to 94%, move the lanes down and stack the worktree example and FAQ into single columns.

## Elevation & Depth

**The fixed tip rule.** Keep branch tips aligned with their labels as the strands tilt with the pointer.

Use a still image for reduced motion or missing WebGL 2. Reserve the shadow and translucent rim for the app window.

## Components

Keep the preview at 2440 × 1428 proportions when switching views. Update the caption and alternative text together. At 560px and below, keep the enlarge control visible.

The active worktree shares the view selector's colours and adds a ring around its dot. Show its folder beneath the branch name. Restore each worktree's draft when the visitor returns to it.

## Do's and Don'ts

- **Do** keep the version and Mac requirements next to the first download.
- **Don't** let the decorative graph intercept clicks or taps.
