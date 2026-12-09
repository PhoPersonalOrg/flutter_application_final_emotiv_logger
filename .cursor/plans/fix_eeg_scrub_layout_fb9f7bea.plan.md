---
name: Fix EEG scrub layout
overview: Fix the `hasSize` crash by restructuring `EegStackedLanePlot` so `LayoutBuilder` sits outside a finite `SizedBox`, and the scrub `GestureDetector` no longer wraps an expanding `Stack` in a size-to-child chain.
todos:
  - id: restructure-build
    content: "Restructure EegStackedLanePlot.build: outer LayoutBuilder → finite SizedBox → optional GestureDetector → Stack expand"
    status: completed
isProject: false
---

# Fix EEG scrub LayoutBuilder hasSize crash

## Cause

Last night’s scrub wrap in [`lib/plot/eeg_stacked_lane_plot.dart`](lib/plot/eeg_stacked_lane_plot.dart) inserts:

`SizedBox(width: infinity)` → (size-to-child) → `LayoutBuilder` → `GestureDetector` → `Stack(fit: expand)`

`SizedBox` with a child **sizes itself from the child** after passing constraints. The scrub path needs `LayoutBuilder` only for drawable width, but placing it **inside** that size-to-child chain with `StackFit.expand` leaves the gesture/`LayoutBuilder` render objects without a settled size → the `hasSize` assertions you hit (lines 95 / 100).

Without scrub, the old tree (`SizedBox` → `Stack(expand)`) worked; scrub is what broke it.

## Fix

Rewrite `build` so constraint flow is:

```mermaid
flowchart TD
  parent[Parent constraints]
  lb[LayoutBuilder]
  sb["SizedBox(height, finite width)"]
  gd[GestureDetector if scrub]
  stack["Stack(fit: expand)"]
  parent --> lb --> sb --> gd --> stack
```

Concrete changes in [`lib/plot/eeg_stacked_lane_plot.dart`](lib/plot/eeg_stacked_lane_plot.dart) only:

1. Always use an outer `LayoutBuilder`.
2. Inside it, build `SizedBox(height: height, width: constraints.maxWidth)` (finite width from parent — no `width: double.infinity` size-to-child trap).
3. Put `ClipRRect` / `ColoredBox` / `RepaintBoundary` / `Stack(expand)` **inside** that `SizedBox`.
4. If `scrubEnabled && onPanPixels != null`, wrap the stack with `GestureDetector` and compute `plotWidth` from the same `constraints.maxWidth` (same gutter math as today).
5. Keep painter, palette, badge, and scrub callback API unchanged.

No feature-flag rollback; scrub stays. No test/DTD runs unless you ask.
