# Custom addons

Home-made addons for WoW Forever (Interface 16001). They live here, outside
`Interface\AddOns`, so addon managers/updates never overwrite them.

**To enable one:** copy (or junction) its folder into `_forever_\Interface\AddOns`, then `/reload` (enough on this client, even for new folders).
**To disable:** remove it from `Interface\AddOns` again; this folder stays the source of truth.

```powershell
# example: link one back in without copying
cmd /c mklink /J "C:\Program Files (x86)\World of Warcraft\_forever_\Interface\AddOns\CombatFrames" "C:\Program Files (x86)\World of Warcraft\_forever_\CustomAddOns\CombatFrames"
```

| Addon | What it does | Slash / options | Depends on |
|---|---|---|---|
| CombatFrames | Slides player/target/focus frames into a combat layout when a fight starts and back afterwards. Follows BBF / Edit Mode scaling (level circle gets a `1 - scale` correction). | `/combatframes`, Settings → Combat Frames | — (reads BBF if present) |
| QuestieSmartTracker | Splits Questie's tracker into user-defined sections with rules; sorts by distance to the next objective (fallback: quest finisher) or by zone. Drag-and-drop options page. | `/smarttracker`, `/qst on\|off\|why`, Settings → Smart Tracker | Questie |
| QuestiePvPHide | "PvP Hide": hides Questie's PvP quest clutter; config panel, Bartender4 support. | Settings → PvP Hide | Questie |
| PartyChatTab | Opens a "Party" chat tab (group chat + loot) when you join a group, brings it to the front and sets Enter to party/raid chat (instance chat optional, off by default); optionally keeps the tab after you leave. | `/partytab` (`money`, `raid`, `keep`, `switch`, `instance`, `name`) | — |
| HealthBarTextForever_Combat | Fork of HealthBarTextForever that shows health bar text only in combat. | Its own options panel | — |

Each addon has the usual TOC with `## IconTexture: Interface\AddOns\<Addon>\img\icon`
(64px) and an options-panel logo `img\logo` (128px), both uncompressed 32-bit TGA.
