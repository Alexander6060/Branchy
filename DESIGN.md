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

<!-- impeccable:design-map -->
Name: Branchy
Colors: primary: accent rgb(0% 43% 36%); secondary: indigo rgb(23% 24% 61%); neutral: detail rgb(30% 34% 36%); primary: accent-dark rgb(26% 84% 70%); primary: mint #53EBBB (+6 more in the sidecar)
Spacing: symbol 4px, compact 6px, control 8px, group 12px, toolbar 16px, inspector 18px
Radius: ref 4px, editor 5px, menu-row 6px, search 7px, sidebar 8px
North Star: "Junction"
Rules:
- The HEAD Rule. Give HEAD a solid teal label.
- The Code Rule. Use the system monospaced face for source, line numbers, hashes and file status codes.
Don't:
- Don't move the HEAD label when a developer inspects an older commit.
- Don't paint a fixed background behind the menu bar mark.
Do:
- Do show the branch and folder together wherever developers choose a worktree.
- Do keep line markers and file status codes visible alongside color.
Map: Sources/Branchy/App/Palette.swift
Map: Sources/Branchy/History/HistoryTable.swift
Map: docs/brand/README.md
[Full design guide](.impeccable/design-full.md)
