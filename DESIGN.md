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

This file takes Apple's [Human Interface Guidelines: Layout](https://developer.apple.com/design/human-interface-guidelines/layout), as revised on 9 September 2026, and settles what it means for Lyrebird. Read it before changing anything people see. If it and Apple's page disagree, Apple's page wins: fix this file in the same change.

## Structure

| Part | Size | Code |
|---|---|---|
| Sidebar | 220 pt wide, can be hidden | `Sidebar` |
| Main column | at least 600 pt, takes the extra space | `ShelfView`, `CollectionView`, `ArtistView` |
| Now-playing sleeve | 288 pt wide, can be hidden | `SleeveView` |
| Transport | at the top of the main column | `TransportBar` |

- Panels are 10 pt apart with 26 pt corners, inside one `GlassEffectContainer`.
- The minimum width is worked out from the panels on show, and the minimum height is 560 pt. With every panel open the minimum is 1148 pt, so the default 1240 pt window fits every combination.
- `Gutter.content` (16) and `Gutter.card` (8) are the only insets for lists and cards. Animations come from `Motion`.

## Part by part

| Part | What leads | Rule |
|---|---|---|
| Transport | What is playing, then Play, then volume | Play is the largest and the only prominent button. It never moves or hides |
| Search | Centered over the main column | It follows the column when a panel opens or closes |
| Sidebar | Liked Songs and Albums, then playlists | Search appears in it only while there is a search |
| Main column | The collection's cover and name, then its tracks | A row is title, artist, then length at the trailing edge |
| Artist | The artist's name and picture | Then what to play, then albums |
| Sleeve | The cover, large | Then pairing, the title and what's next. It scrolls when the window is short |

**What gives way as the window narrows**

1. The main column narrows to 600 pt.
2. The person hides the sleeve or the sidebar. Lyrebird never hides one for them, because the window can't get narrower than the panels on show need.
3. In the transport, the song's name and volume narrow. Play, Previous and Next don't.

- **The mosaic is the only background.** It runs under everything, including the toolbar. Don't give a list, a header or the toolbar a fill.
- **Three sheets of glass at most:** sidebar, sleeve, and the transport's pills. Rows and album covers are content and sit directly on the main column. Apart from Play, a button on a panel is plain, because glass on glass is hard to read.
- **Lists scroll under the transport** with a soft edge effect. That is what separates them, so don't add a line.
- **Nothing to press at the bottom of the window**, because people push that edge off the screen.
- **Color comes from the album cover,** so it can be anything. Never use it alone to say that shuffle or repeat is on.
- **Right to left:** panels swap sides. Previous, Play and Next stay as they are, and so does the scrubber, because time in media doesn't mirror.
- **Setup** is one column, 520 pt wide, with one step's button at a time.

**Adding a view?** It opens in the main column and gets there from the sidebar or a link. Don't add a fourth panel.

## Before you finish

1. Try every combination of sidebar and sleeve at the smallest window and at full screen.
2. Play something with a white cover, then a black one, and read every label.
3. Try a very long title, a playlist with thousands of songs, and Reduce Transparency.
4. Try Arabic and German.
5. When you fix a known gap, delete it from the list below. When you leave a new one, add it.

## Known gaps

Found by reading the code on 25 December 2026. Not yet fixed. Line numbers will drift.

- The transport bar was moved from the bottom to the top without Xcode, so the new position has not been built or seen running. Check the "Playing on" banner, which now hangs below the bar and can cover the top of a list, and the devices popover, which now opens downward.
- The reconnect card sits at the bottom of the sidebar (`Lyrebird/Views/RootView.swift`, `ReconnectCard`), where a window's edge can hide it.
- The sidebar is a custom `HStack` column, not a `NavigationSplitView`, so it doesn't collapse or resize the way system sidebars do.
- Two placeholder glyphs use fixed sizes (`Lyrebird/Views/ArtistView.swift:83`, `Lyrebird/Views/CollectionView.swift:288`).
