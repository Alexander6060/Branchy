---
name: Branchy
description: A native macOS workspace for Git repositories, branches and worktrees.
colors:
  accent: "rgb(0% 43% 36%)"
  accent-dark: "rgb(26% 84% 70%)"
  indigo: "rgb(23% 24% 61%)"
  indigo-dark: "rgb(61% 66% 100%)"
  amber: "rgb(72% 28% 5%)"
  amber-dark: "rgb(100% 63% 38%)"
  detail: "rgb(30% 34% 36%)"
  detail-dark: "rgb(72% 76% 78%)"
  mint: "#53EBBB"
  petrol: "#0D2828"
  ink: "#123433"
typography:
  subject: { fontFamily: "system-ui", fontSize: "19px", fontWeight: 600 }
  pane: { fontFamily: "system-ui", fontSize: "15px", fontWeight: 600 }
  body: { fontFamily: "system-ui", fontSize: "13px", fontWeight: 400 }
  selected: { fontFamily: "system-ui", fontSize: "13px", fontWeight: 500 }
  column: { fontFamily: "system-ui", fontSize: "12px", fontWeight: 500 }
  metadata: { fontFamily: "system-ui", fontSize: "12px", fontWeight: 400 }
  ref: { fontFamily: "system-ui", fontSize: "11px", fontWeight: 600 }
  code: { fontFamily: "ui-monospace, monospace", fontSize: "12px", fontWeight: 400 }
  gutter: { fontFamily: "ui-monospace, monospace", fontSize: "11px", fontWeight: 400 }
rounded:
  ref: "4px"
  editor: "5px"
  menu-row: "6px"
  search: "7px"
  sidebar: "8px"
spacing:
  symbol: "4px"
  compact: "6px"
  control: "8px"
  group: "12px"
  toolbar: "16px"
  inspector: "18px"
components:
  button-prominent:
    backgroundColor: "{colors.accent}"
  button-standard:
    typography: "{typography.body}"
  button-plain:
    textColor: "{colors.accent}"
  button-borderless:
    textColor: "{colors.accent}"
  button-link:
    typography: "{typography.code}"
  worktree-selected:
    rounded: "{rounded.sidebar}"
    padding: "7px"
  history-search:
    rounded: "{rounded.search}"
    padding: "0px 8px"
  head-ref:
    backgroundColor: "{colors.accent}"
    typography: "{typography.ref}"
    rounded: "{rounded.ref}"
    height: "20px"
    padding: "0px 6px"
  history-selected:
    typography: "{typography.selected}"
    height: "36px"
  patch-line:
    typography: "{typography.code}"
    padding: "2px 6px 2px 0px"
---

# Design System: Branchy

## Overview

**Creative North Star: "Junction"**

Branchy draws Git history like a transit diagram. Follow a colored line through a merge, read the branch name beside its tip and check the working folder in the sidebar.

Native Mac controls keep the workspace familiar. The diagonal split in the B connects the Dock icon to the menu bar. Inside the window, the graph and the changes in a file carry most of the color.

**Key characteristics**

- Branch names paired with working paths
- Continuous lanes through compact rows
- Flat panes with fine dividers

## Colors

The adaptive pairs match [Palette.swift](../Sources/Branchy/App/Palette.swift) and [HistoryTable.swift](../Sources/Branchy/History/HistoryTable.swift). The `-dark` suffix selects the Dark Aqua variant.

### Primary

Teal marks the first lane, HEAD, selection, primary actions and additions. The Dock icon uses mint on petrol. The standalone B uses deep green ink on light backgrounds.

### Secondary

Indigo and amber trace the next two lanes. Wider graphs continue with system blue, pink, purple, teal and brown. In changes, system red marks deletions and orange flags conflicts and operations in progress.

### Neutral

Use the system text background for reading surfaces and primary and secondary labels for the main hierarchy. The slate detail color keeps line numbers, hunk headers and commit prompts legible in both appearances.

**The HEAD Rule.** Give HEAD a solid teal label. Tint other reference labels with their lane color at 13% opacity. Selecting another commit moves the row highlight and leaves HEAD in place.

## Typography

Use the Mac system face for names, messages and controls. A semibold subject leads the inspector. Smaller semibold titles identify panes. In the table, medium weight distinguishes column headings and the selected subject. Keep references compact and dates aligned with monospaced digits.

**The Code Rule.** Use the system monospaced face for source, line numbers, hashes and file status codes. Keep branch names in the same proportional face as commit messages.

## Layout

The tokens and panel previews use one CSS pixel per logical Mac point. In SwiftUI use points, with native text styles and control sizing where the system supplies them.

The workspace opens at 1390 × 845 points with a minimum of 1030 × 600. The sidebar resizes from 210 to 380 points around an ideal width of 252. Align pane titles across the split. The history inspector can hide or resize from 305 to 440 points, ideally 325. The Changes file list ranges from 242 to 332 points, ideally 292.

Measure history columns after subtracting graph width. Show the author from 435 points and SHA from 575. Preserve at least 295 points beside the graph with horizontal scrolling. Keep the date at the trailing edge.

## Elevation & Depth

The sidebar has a 7% teal wash. A selected worktree sits on the system text background. Fine dividers separate panes and rows. macOS supplies the depth and transitions for sheets, menus and popovers. Content panes have no custom shadows.

## Shapes

Use the same closed path for all [three versions of the B](../docs/brand/README.md). Preserve the diagonal gap through the spine. Supply the menu bar version as a monochrome template so macOS can tint it.

Keep table rows square. Use the smallest corner radius on reference labels and the largest on sidebar selections. Circles identify commits and author initials.

## Components

### Navigation

Group worktrees under repository disclosures. Set the active branch in semibold above its abbreviated path. Truncate long paths in the middle and expose the full path on hover. Repeat the branch and path in the menu bar popover, with a 10% teal tint on the active row.

### History

Draw vertical lanes through the row center with curved joins and a narrow canvas-colored gap at crossings. Use a dot for an ordinary commit, a hollow circle for a merge and a ring around a dot for HEAD, references and worktree tips. Tips take precedence over merges. A dashed segment indicates omitted ancestry.

Hover adds a 5% primary wash. Selection adds a 15% teal wash and a 3-point leading bar. Arrow keys move the selection. Return or a double click opens the diff.

### Search and actions

Give history search a magnifier, a faint fill and a teal focus stroke. Show Clear when the field has text. Use native prominent buttons for commits and confirmations, standard buttons for actions such as View diff, and plain or borderless controls beside the item they affect. Parent hashes act as links.

### Changes

Keep old and new line numbers beside the code. Pair plus and minus symbols with a 10% line tint and a 22% tint on changed words. Keep the commit form below the file list. During a conflict, show the operation and unresolved count above the split and keep Continue disabled until the conflicts are resolved.

## Do's and Don'ts

- **Do** show the branch and folder together wherever developers choose a worktree.
- **Do** keep line markers and file status codes visible alongside color.
- **Don't** move the HEAD label when a developer inspects an older commit.
- **Don't** paint a fixed background behind the menu bar mark.
