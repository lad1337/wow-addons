# WoW Forever AddOns folder

## Rules
- Everything in this folder is **third-party** and gets overwritten by addon updates. **Do not edit third-party addons.** Change behaviour by writing a separate custom addon that hooks them (e.g. via `QuestieLoader:ImportModule`, `hooksecurefunc`).
- Our custom addons live directly in this folder as normal folders. **`README.md` is the list** of them (icon + what each does); the `.gitignore` allowlist names the same folders. Everything not in those is third-party.
- After a change, `/reload` in game is enough (even for new addon folders).

## Git (always)
- **This AddOns folder is a git repo** (branch `main`) with an allowlist `.gitignore`: `/*` is ignored and only our files are un-ignored (`!/CombatFrames/` etc., plus `README.md`, `CLAUDE.md`, `docs/`, `.gitignore`, `.gitattributes`). Third-party addons are never tracked.
- **Always use git for custom-addon work:** check `git status` before starting, and commit each finished change (one logical change per commit, message says what and why). Never leave work uncommitted at the end of a task.
- Use Git for Windows (`C:\Program Files\Git\cmd\git.exe`, on PATH; signed in to GitHub via Git Credential Manager). If a shell doesn't find `git`, refresh PATH from the Machine/User environment first.
- Remote: `origin` = https://github.com/lad1337/wow-addons (private). Push `main` after committing.
- New custom addon: create its folder here, add `!/<Name>/` to `.gitignore`, add a row to `README.md` (with a PNG of its logo in `docs/icons/<Name>.png`), commit. If a new folder doesn't show up in `git status`, the allowlist line is missing. When an addon's behaviour or commands change, update its README row too.

## Custom addon conventions
- `## Interface: 16001`, `SavedVariables: <Addon>DB`, `AddonCompartmentFunc` for the minimap compartment.
- Options: `Settings.RegisterCanvasLayoutCategory` + `RegisterAddOnCategory`. Category name embeds the icon: `|TInterface\\AddOns\\<Addon>\\img\\icon:16:16|t  Short Name` — keep the name short or it truncates and the icon misaligns.
- Panel logo: 64x64 texture at `TOPRIGHT -16, -12` from `img\logo`.
- Images: `img\logo.tga` (128px) and `img\icon.tga` (64px), uncompressed 32-bit bottom-up BGRA TGA, drawn with System.Drawing in PowerShell scripts. TOC `IconTexture` changes need a full client restart.
- Combat lockdown: don't touch protected frames in combat; Questie's tracker update is blocked in combat. Guard Blizzard frame reads with `pcall` / `issecretvalue`.

## Environment
- Windows, PowerShell 5.1. **Lua 5.1.5** (the game's Lua version; winget `rjpcomputing.luaforwindows`) is in `C:\Program Files (x86)\Lua\5.1`: `lua.exe` runs scripts, `luac.exe -p <file>` checks syntax without running. Use the full path if a shell does not find them. Syntax-check every changed `.lua` file.
- Standalone Lua has no WoW API. `AMTAutomations\tests\run.ps1` runs that addon's tests against a pretend client; frames, layout and combat lockdown still need testing in game.
- If WoW is running, it locks loaded texture files (moves of `img\*.tga` fail until the client closes).
