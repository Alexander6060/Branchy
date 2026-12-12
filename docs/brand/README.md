# Branchy identity

<img src="branchy-icon.svg" width="144" alt="A mint B with a diagonal split on a deep teal background">

A single diagonal cut forks the spine of a bold capital B. The diagonal runs parallel to the inside edge of the upper bowl. The same silhouette works at menu bar size and on the Dock.

| Source | Use |
| --- | --- |
| [branchy.svg](branchy.svg) | Transparent mark in deep green ink for light backgrounds. |
| [branchy-icon.svg](branchy-icon.svg) | Full-bleed app artwork in mint `#53EBBB` on petrol `#0D2828`. The build script applies the rounded Dock mask. |
| [branchy-menu.svg](branchy-menu.svg) | Single black path on transparency. Import as a template image so macOS supplies the foreground color. |

All three files use the same hand-authored, closed vector path in a 96-unit coordinate system. Each SVG centers the original 68 × 76 mark at (48, 48) with a transform. The app and transparent mark use 78% scale. The 19-point menu template uses 90% for legibility. Edit the path once and copy its `d` value to the other variants. There are no embedded bitmaps, fonts, scripts or external dependencies.

The [icon script](../../Scripts/Icon.swift) renders the source SVG at the sizes required by iconutil. The menu bar loads the template SVG directly. Verify the Dock at multiple sizes and check the menu item in both appearances, selected and unselected. See [Apple’s icon guidance](https://developer.apple.com/design/human-interface-guidelines/app-icons/).
