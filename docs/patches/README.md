# Patches to third-party addons

Some third-party addons only need changes that a separate hook addon can't make, such as a TOC `## Interface` line. Each change is kept here as a patch, so it can be applied again after an update overwrites the addon.

Apply from the AddOns folder:

```powershell
git apply -p0 docs/patches/<file>.patch
```

| Patch | Addon | Why |
|---|---|---|
| `TSMPriceCharts-forever.patch` | TSM Price Charts 0.3.5-alpha (CurseForge, built for TBC Anniversary) | Adds Interface `16001`. WoW Forever uses the modern `C_AuctionHouse` (as Retail does), not the legacy `QueryAuctionItems` list, so the patch adds a scan reader for it: it hooks `SendSearchQuery`/`SendSellSearchQuery` and reads the commodity and item search-result events. Also uses `SetGradient` where `SetGradientAlpha` is missing, and drops the `SetValue(0)` calls that ran Blizzard's scrollbar handler (which errors on Forever) before the addon set its own. Item tooltips hook in through `TooltipDataProcessor`, since `OnTooltipSetItem` does not exist on Forever. The frame walk that finds TSM's Browse controls for **Scan tracked** skips secret values and non-TSM frames. Also (a feature, not a port fix): the tracked-items list nests items under their TSM groups with collapsible headers, pinned items on top; and item tooltips get a 30-day price chart hung underneath them (Settings toggle, on by default), with the tooltip text cut to one line per source. |
