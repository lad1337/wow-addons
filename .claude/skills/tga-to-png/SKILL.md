---
name: tga-to-png
description: Convert an addon's TGA logo/icon (WoW texture) to PNG, e.g. for the README icons in docs/icons. Use when adding a custom addon to README.md, when an addon's logo changes, or whenever a .tga needs to be viewed or shown outside the game.
---

# TGA → PNG

GitHub and most viewers can't show `.tga`, so README icons are PNG copies in `docs/icons/<AddonFolder>.png`.

## Usage

```powershell
& ".claude\skills\tga-to-png\tga2png.ps1" -In "<Addon>\img\logo.tga" -Out "docs\icons\<Addon>.png" [-Size 128]
```

- Run from the AddOns folder (repo root).
- `-Size` (optional) resizes to a square of that many pixels; use `128` so all README icons match (e.g. HealthBarTextForever_Combat's `img\logo_htf.tga` is 512px).
- Prefer the addon's `img\logo.tga` (128px) over `img\icon.tga` (64px) — it looks sharper in the README, which shows it at 64px.

## Limits

- Only uncompressed 32-bit TGA (type 2, 32 bpp) — what our logo scripts write. RLE-compressed or 24-bit files throw `unsupported TGA`; extend the script if one turns up.
- Both bottom-up and top-down origin (header byte 17, bit 0x20) are handled.

## After converting

1. Look at the PNG (Read tool) to check orientation and colours.
2. Reference it in `README.md` as `<img src="docs/icons/<Addon>.png" width="64" alt="">`.
3. Commit and push (see CLAUDE.md).
