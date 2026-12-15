# The stage and the glass

## The stage

Everything dock2 draws is in one window, `StageWindow`: a borderless, non-activating `NSPanel` at the Dock's level, covering the screen, on every Space. It joins full-screen Spaces only while dock2 has the keyboard.

- A borderless, non-opaque window passes clicks, moves and scrolls through every fully transparent pixel, and catches them on anything with alpha above zero (on glass, a point or two past its shape). So covering the screen costs the apps beneath nothing, and a stage that never resizes never rebuilds its glass mid-motion.
- That holds only while nothing sets `ignoresMouseEvents`. Set at all, even to false, it makes the whole window catch the mouse, and nothing public puts it back.
- The window can become key, but never asks to.
- Hover comes from global and local mouse monitors, not a tracking area. dock2 is never the active app, so a tracking area hears only some moves. Each event carries the window under the pointer (`mouseEventWindowUnderMousePointer`), so a menu or another app's window above the dock unhovers it. While a system menu is up, `PointerMonitor` reposts each move into dock2's own queue, or the menu's highlight waits for the next move that happens to arrive.
- Anything below a backdrop in the window is refracted by it, so icons and dots sit above the glass's view, never beside it in one layer. They live in the glass's `overlay`, a layer of the same tree with Core Animation's private `allowsGroupBlending` off. A compositing filter blends only with what its own group drew, so a dot's plus-lighter anywhere else shows plain grey.

## The glass

The Dock's platter and label are Liquid Glass, rendered by the window server from what's behind the window. `NSGlassEffectView` reaches the same renderer, a `CABackdropLayer` running the `glassBackground` filter over a signed-distance-field shape. But it offers only AppKit's fixed recipes, none of them the Dock's, and over the desktop it leaves the specular rims off. So `GlassLayer` builds the tree itself: a backdrop whose source is a `CASDFLayer` of the shapes, an SDF layer beneath it for what it casts, and one per rim.

- `GlassRecipe` holds the numbers. The platter's and label's were fitted to the real Dock in both appearances, over the wallpaper and over a high-contrast pattern. The pane's are the system's own recipe for a sidebar's `.searchable` field, read off the tree AppKit builds, with the departures `GlassRecipe.pane` names.
- SDF layers keep `contentsScale` 1: the rims were fitted at that scale.
- Shapes are rounded rects, merged smoothly. `setShapes` moves them on one curve or spring from where they show. `play` hands the window server a keyframe track per element, sampled ahead. A played shape never turns: Core Animation interpolates an element's transform by its angle but a path's points in straight lines, so a shadow following a turning shape would take another way than the glass.
- The tree is built at the layer's size, and a resize or a change in the number of shapes rebuilds it, ending whatever it was playing. So `GlassView` resizes its glass as its own frame changes, and the puck's shape always exists, as a speck when it holds nothing.
- Everything the panel's motion plays commits in one transaction (`Motion.together`). A change with no transaction around it reaches the screen as it commits, and a glass built a frame ahead of its motion shows bare.
- A `CASDFEffect` throws on a key it doesn't know, while a layer or a filter takes any key and does nothing with it. Whether a key exists is read from a setter or `inputKeys`, never found by writing it.
- Every private class, filter and key is a case in `PrivateSurface.swift`, and a write can only name a case, so `dock2 debug audit` checks exactly what the code uses. A missing class falls back to `NSGlassEffectView` (the shelf to reflecting nothing), and a missing key goes unwritten.
- On an HDR display `MaxLuma` applies rather than `MaxLumaSDR`. The recipes set it as AppKit's own dark recipes do.

## macOS 26

Tahoe lacks some of the private names dock2 uses (`dock2 debug audit` lists them), among them `sourceSublayerDefinesBounds`, the rims' halo, and `glassBackground`'s luma caps, in-filter highlight, ring shadow and blur fill. Every recipe was fitted on macOS 27.

- Without `sourceSublayerDefinesBounds`, a backdrop covers its whole frame (the stage) and catches the mouse across the screen. So there `GlassLayer` keeps the backdrop's bounds to the shapes (`keepsExtent`), over the whole way of a motion until it ends. It branches on the key, not the version. The hit area is then a rectangle round the shapes, so a rounded corner or the gap to the puck takes a click.
- Without its luma cap, the dark platter takes white behind it to 199 of 255 in a VM, where macOS 27 in a VM gives 179.

## The shelf

The Snow Leopard style has no glass. `Shelf` draws the floor in the overlay, and `Mirrors.swift` reflects through two more private classes:

- `ScreenMirror` is a `CABackdropLayer` filtered by `displacementMap`. The map is drawn in the window's colour space (converted, its green leaks into red and the reflection leans), at 16 bits and four rows a point (at 8 bits the shift moves in steps of about 0.4 pt). The backdrop is never inside a masked layer, which is drawn apart at its own size and scales the shift.
- `LayerMirror` is a `CAPortalLayer` onto the tiles, drawn only if it comes after them in the tree. Once on screen it stops drawing when its frame or transform is set again, so a move puts a new portal in its place.

## The system's display settings

`DisplayOptions` follows them as they change. Reduce Transparency fills the union of the shapes with the window background, and Increase Contrast strokes it. That union is one path, which can't interpolate from one subpath to two, so the puck's outline grows where it ends rather than budding. Under Reduce Motion nothing slides, morphs, pops or rises: things fade where they stand. Any of the three turns the field's form into the plain capsule.

## Reading the system's glass

A look the system draws is a recipe that can be read, so read it before fitting one by eye. A probe in the scratchpad hosts the real control and walks its layers from `contentView.superview`: each `CABackdropLayer`'s `filters`, by the names in `CAFilter`'s `inputKeys` (`inputColorMatrix` is an `NSValue` of 20 floats), and each `CASDFLayer`'s `effect` through `class_copyPropertyList`. Force the appearance with `NSApp.appearance`. A probe's field came within a level of System Settings' own.

- Draw the recipe with `GlassLayer` and compare it with the probe by pixel columns, over the same ground. A light field's numbers move with what it lies on.
- `make(_:)` a `CASDF…` object and read its defaults before trusting a property's name: the diffuse scales are 0 unless set, and an unset filter input reads `nil`.
- Find what an input does by removing it and diffing two captures. A screenshot clips at 255, so it can't show what `inputMaxHeadroom` or a clamp over 1 do on an EDR display.
- Measure over a black and a white backdrop before calling a recipe stable.
