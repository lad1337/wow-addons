# WoW Forever AddOns folder

## Rules
- Everything in this folder is **third-party** and gets overwritten by addon updates. **Do not edit third-party addons.** Change behaviour by writing a separate custom addon that hooks them (e.g. via `QuestieLoader:ImportModule`, `hooksecurefunc`).
- Our custom addons (table below) live directly in this folder as normal folders. The full list with descriptions is `CUSTOM_ADDONS.md`; keep it up to date.
- After a change, `/reload` in game is enough (even for new addon folders).

## Git (always)
- **This AddOns folder is a git repo** (branch `main`) with an allowlist `.gitignore`: `/*` is ignored and only our files are un-ignored (`!/CombatFrames/` etc., plus `CLAUDE.md`, `CUSTOM_ADDONS.md`, `.gitignore`, `.gitattributes`). Third-party addons are never tracked.
- **Always use git for custom-addon work:** check `git status` before starting, and commit each finished change (one logical change per commit, message says what and why). Never leave work uncommitted at the end of a task.
- Use Git for Windows (`C:\Program Files\Git\cmd\git.exe`, on PATH; signed in to GitHub via Git Credential Manager). If a shell doesn't find `git`, refresh PATH from the Machine/User environment first.
- Remote: `origin` = https://github.com/lad1337/wow-addons (private). Push `main` after committing.
- New custom addon: create its folder here, add `!/<Name>/` to `.gitignore`, add it to this table and `CUSTOM_ADDONS.md`, commit. If a new folder doesn't show up in `git status`, the allowlist line is missing.

## Our custom (home-made) addons
These folders are ours (tracked in git). Everything else in this folder is third-party.

| Addon | Purpose | Commands | Depends on |
|---|---|---|---|
| CombatFrames | Slides player/target/focus frames to a combat layout and back; follows BBF/Edit Mode scaling | `/combatframes` | — (reads BBF) |
| QuestieSmartTracker | Questie tracker sections + rules, sorted by distance to next objective or zone | `/smarttracker`, `/qst on\|off\|why` | Questie |
| QuestiePvPHide | Hides Questie PvP quest clutter; Bartender4 support | Settings → PvP Hide | Questie |
| PartyChatTab | Opens a "Party" chat tab (group chat + loot) on join, switches to it + party chat; tab stays after leaving (`keep`) | `/partytab` | — |
| HealthBarTextForever_Combat | Fork of HealthBarTextForever: health bar text only in combat | own options panel | — |

When adding or removing one, update this table, `CUSTOM_ADDONS.md` and the `.gitignore` allowlist.

## Custom addon conventions
- `## Interface: 16001`, `SavedVariables: <Addon>DB`, `AddonCompartmentFunc` for the minimap compartment.
- Options: `Settings.RegisterCanvasLayoutCategory` + `RegisterAddOnCategory`. Category name embeds the icon: `|TInterface\\AddOns\\<Addon>\\img\\icon:16:16|t  Short Name` — keep the name short or it truncates and the icon misaligns.
- Panel logo: 64x64 texture at `TOPRIGHT -16, -12` from `img\logo`.
- Images: `img\logo.tga` (128px) and `img\icon.tga` (64px), uncompressed 32-bit bottom-up BGRA TGA, drawn with System.Drawing in PowerShell scripts. TOC `IconTexture` changes need a full client restart.
- Combat lockdown: don't touch protected frames in combat; Questie's tracker update is blocked in combat. Guard Blizzard frame reads with `pcall` / `issecretvalue`.

## Environment
- Windows, PowerShell 5.1. **No Lua interpreter** — syntax can only be checked by reading carefully and testing in-game.
- If WoW is running, it locks loaded texture files (moves of `img\*.tga` fail until the client closes).
