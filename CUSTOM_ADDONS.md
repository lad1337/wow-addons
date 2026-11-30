# Custom addons

Home-made addons for WoW Forever (Interface 16001). They sit in `Interface\AddOns`
next to the third-party ones and are the only folders tracked by the git repo there
(allowlist in `.gitignore`), so an update that clobbers one can be undone with git.

To disable one temporarily, use the in-game AddOns list rather than moving folders.

| Addon | What it does | Slash / options | Depends on |
|---|---|---|---|
| CombatFrames | Slides player/target/focus frames into a combat layout when a fight starts and back afterwards. Follows BBF / Edit Mode scaling (level circle gets a `1 - scale` correction). | `/combatframes`, Settings → Combat Frames | — (reads BBF if present) |
| QuestieSmartTracker | Splits Questie's tracker into user-defined sections with rules; sorts by distance to the next objective (fallback: quest finisher) or by zone. Drag-and-drop options page. | `/smarttracker`, `/qst on\|off\|why`, Settings → Smart Tracker | Questie |
| QuestiePvPHide | "PvP Hide": hides Questie's PvP quest clutter; config panel, Bartender4 support. | Settings → PvP Hide | Questie |
| PartyChatTab | Opens a "Party" chat tab (group chat + loot) when you join a group, brings it to the front and sets Enter to party/raid chat (instance chat optional, off by default); optionally keeps the tab after you leave. | `/partytab` (`money`, `raid`, `keep`, `switch`, `instance`, `name`) | — |
| HealthBarTextForever_Combat | Fork of HealthBarTextForever that shows health bar text only in combat. | Its own options panel | — |

Each addon has the usual TOC with `## IconTexture: Interface\AddOns\<Addon>\img\icon`
(64px) and an options-panel logo `img\logo` (128px), both uncompressed 32-bit TGA.
