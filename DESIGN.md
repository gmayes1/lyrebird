---
version: alpha
name: Lyrebird
description: "A Mac music window made of floating glass panels over a moving mosaic of the album cover."
rounded:
  panel: 26px
spacing:
  panel-gap: 10px
  content: 16px
  card: 8px
---

# Lyrebird design

Lyrebird is one window. The album cover fills it as a moving mosaic, and everything else floats over that on glass. It is always dark.

Layout follows Apple's [Human Interface Guidelines: Layout](https://developer.apple.com/design/human-interface-guidelines/layout), as revised on 9 September 2026. Read this file before changing anything people see. If it and Apple's page disagree, Apple's page wins: fix this file in the same change.

## Structure

| Part | Size | Code |
|---|---|---|
| Sidebar | 220 pt wide, can be hidden | `Sidebar` |
| Main column | at least 600 pt, takes the extra space | `ShelfView`, `CollectionView`, `ArtistView` |
| Now-playing sleeve | 288 pt wide, can be hidden | `SleeveView` |
| Transport | at the bottom of the main column | `TransportBar` |

- Panels are 10 pt apart with 26 pt corners, inside one `GlassEffectContainer`.
- The minimum width is worked out from the panels on show, and the minimum height is 560 pt. With every panel open the minimum is 1148 pt, so the default 1240 pt window fits every combination.
- `Gutter.content` (16) and `Gutter.card` (8) are the only insets for lists and cards. Animations come from `Motion`.

## Layout rules

### Hierarchy

- Put the most important thing near the top and the leading edge. Use leading and trailing, never left and right, so right-to-left languages work.
- Group related items with space first, then a shape or a separator. Align items to each other, and indent to show what belongs to what.
- Show the essentials and let people open the rest. Make it obvious when there is more to see.
- Controls float above content. Set them apart with Liquid Glass and a scroll edge effect, not with a solid or half-transparent bar behind them.
- Let backgrounds and full-screen art run to every edge, under bars and sidebars. Use `backgroundExtensionEffect()` where a sidebar would cover part of a picture.

### Adaptability

- Choose a layout from the size classes and the space available. Never choose it from the device model, the idiom, the screen size or the orientation.
- Handle all four combinations of regular and compact width and height.
- Keep every feature at every size. A smaller size may show less at once, but it can't remove something.
- Keep content and controls inside the safe areas and the system margins. Only backgrounds ignore them.
- Use text styles or `@ScaledMetric` so text follows Dynamic Type. As text grows, side-by-side items stack and rows get taller. Nothing is cut off.
- Scale art to fill without changing its proportions, and keep the important part in view.

### Mac

- Don't put controls or critical information at the bottom of a window. People often move windows so the bottom edge is off the screen.
- Don't draw anything important behind the camera housing.
- Windows resize freely. Give each one a sensible minimum and let its content use the extra space.

## Before you finish

1. Preview the smallest and the largest window or device, in light and dark where both exist.
2. Preview the default, the largest standard and the largest accessibility text sizes.
3. Preview a right-to-left language and a long one, such as Arabic and German.
4. Check that nothing important sits outside the safe area and nothing is cut off.
5. Keep layout arithmetic (columns, minimum widths, breakpoints) in pure functions, so it can be proved for every size instead of sampled. A proof covers the sums. It doesn't replace looking at the screen.
6. When you fix a known gap, delete it from the list below. When you leave a new one, add it.

## Known gaps

Found by reading the code on 25 December 2026. Not yet fixed. Line numbers will drift.

- The transport controls are at the bottom of the window (`Lyrebird/Views/RootView.swift:103`), which Apple advises against on the Mac. The Space key and the sleeve cover some of the same controls. Moving the bar is a design decision for the owner, so don't do it as a side effect.
- The sidebar is a custom `HStack` column, not a `NavigationSplitView`, so it doesn't collapse or resize the way system sidebars do.
- Two placeholder glyphs use fixed sizes (`Lyrebird/Views/ArtistView.swift:83`, `Lyrebird/Views/CollectionView.swift:288`).
