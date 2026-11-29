# Vicu UI Assets

Unified source directory for brand marks, custom UI icons, and app screenshots.

## Directory Layout

- `brand/` — Canonical Vicu "V" brand assets:
  - `vicu-logo.svg` — Full-color composite vector mark (coral-red dip + emerald-green rally)
  - `vicu-logo-transparent.png` — 512×512 transparent PNG
  - `vicu-app-icon-light.png` — 512×512 light-background App Icon PNG
  - `vicu-mark-mono.svg` — Monochrome cutout "V" vector mark (Live Activities / small monochrome contexts)
  - `layers/VLeftDip.svg`, `layers/VRightRally.svg` — Separate iOS 26 Icon Composer vector layers
- `icons/tabs/` — Custom bottom tab bar vector SVGs (`TabHome`, `TabMarkets`, `TabOrders`, `TabMore` + filled variants)
- `screenshots/` — App Store / README / website screenshots (`light/`, `dark/`, `website/`)

## Platform Build-Time Targets

Xcode requires compiled assets in their native project locations, so keep these in sync when updating `assets/`:

| Platform | Target Path | Source in `assets/` |
| --- | --- | --- |
| iOS App Icon (Icon Composer) | `Resources/AppIcon.icon/` | `brand/layers/VLeftDip.svg`, `brand/layers/VRightRally.svg` |
| iOS Asset Catalog | `Resources/Assets.xcassets/` | `brand/vicu-mark-mono.svg`, `icons/tabs/*.svg` |
