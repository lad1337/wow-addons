# WoW Forever – home-made addons

Small addons for **WoW Forever** (Interface 16001). They sit in `Interface\AddOns` next to the
third-party addons; this repo tracks only these folders.

<table>
<tr>
<td width="80" align="center"><img src="docs/icons/CombatFrames.png" width="64" alt=""></td>
<td>
<b>Combat Frames</b> · <code>CombatFrames</code><br>
When a fight starts, your player, target and focus frames slide into a combat layout you set up, and
slide back when it ends. Works with BetterBlizzFrames / Edit Mode scaling.<br>
<sub>Setup: <code>/combatframes</code> or Settings → Combat Frames</sub>
</td>
</tr>
<tr>
<td align="center"><img src="docs/icons/QuestieSmartTracker.png" width="64" alt=""></td>
<td>
<b>Questie Smart Tracker</b> · <code>QuestieSmartTracker</code><br>
Makes Questie's quest tracker smarter: quests are split into your own sections (ready to turn in,
this zone, other zones, …) using rules, and sorted by distance to the <i>next</i> objective or by zone.
Sections and rules are set up with drag and drop.<br>
<sub>Setup: <code>/smarttracker</code> · <code>/qst on|off|why</code> · needs Questie</sub>
</td>
</tr>
<tr>
<td align="center"><img src="docs/icons/QuestiePvPHide.png" width="64" alt=""></td>
<td>
<b>PvP Hide</b> · <code>QuestiePvPHide</code><br>
Hides the Questie tracker – and any other frames you pick, Bartender4 bars included – while you're in
PvP combat, and brings them back afterwards.<br>
<sub>Setup: <code>/pvphide</code> or Settings → PvP Hide · needs Questie</sub>
</td>
</tr>
<tr>
<td align="center"><img src="docs/icons/PartyChatTab.png" width="64" alt=""></td>
<td>
<b>Party Chat Tab</b> · <code>PartyChatTab</code><br>
When you join a group, opens a "Party" chat tab that shows only group chat and loot, brings it to the
front and makes Enter talk in party/raid chat. Can keep the tab after you leave; when you leave, switches
back to a tab you pick (General by default, or the last one you were on) and Enter back to /say.<br>
<sub>Setup: <code>/partytab</code> or Settings → Party Chat · toggles from chat: <code>/partytab switch|keep|raid|money|instance</code>, <code>/partytab name &lt;tab name&gt;</code>, <code>/partytab leave [tab name|last]</code></sub>
</td>
</tr>
<tr>
<td align="center"><img src="docs/icons/HealthBarTextForever_Combat.png" width="64" alt=""></td>
<td>
<b>Health Bar Text Forever (Combat fork)</b> · <code>HealthBarTextForever_Combat</code><br>
Health and power text on the player, pet and target frames (value, percent, short or both) – this fork
shows it <i>only in combat</i>, keeping the frames clean otherwise.
Fork of <a href="https://github.com/Pirson-s-Addons/HealthBarTextForever">HealthBarTextForever</a> by Pirson's Addons.<br>
<sub>Setup: its own options panel in Settings</sub>
</td>
</tr>
<tr>
<td align="center"><img src="docs/icons/DetailsGroupReset.png" width="64" alt=""></td>
<td>
<b>Details Group Reset</b> · <code>DetailsGroupReset</code><br>
The Details! damage meter starts over only when you join a group: after each fight its windows go back
to Overall Data (everything since you joined), and Details' own overall resets (new dungeon, raid boss,
battleground) are switched off while it's on.<br>
<sub>Setup: <code>/detailsreset</code> or Settings → Details Reset · <code>/detailsreset now|join|overall|keep|quiet</code> · needs Details</sub>
</td>
</tr>
<tr>
<td align="center"><img src="docs/icons/MinimapDrawer.png" width="64" alt=""></td>
<td>
<b>Minimap Drawer</b> · <code>MinimapDrawer</code><br>
Collects the addon buttons around the minimap into a drawer that opens when you click its own minimap
button. Pick which buttons stay on the minimap instead and drag them into the order you want; new addons' buttons are collected automatically
(can be turned off). No background by default (optional background and border). The drawer button is a normal LibDBIcon minimap button, so it sits, looks and hides like your other buttons (works with
Leatrix Plus).<br>
<sub>Setup: <code>/drawer</code>, right-click the drawer button or Settings → Minimap Drawer · <code>/drawer open|scan|reset</code></sub>
</td>
</tr>
<tr>
<td align="center"><img src="docs/icons/AuctionPulse.png" width="64" alt=""></td>
<td>
<b>Auction Pulse</b> · <code>AuctionPulse</code><br>
A small widget, styled like the quest tracker, with your auctions and how they're doing in the market,
as a small table in foldable sections (undercut, no new prices, lowest price, expired): your price, its
percent of market value, the price that undercut you or "lowest", time left, and how many of the item are for sale on the auction house (when undercut also how many of those are cheaper than yours, <code>12/76</code>). Below: sold auctions waiting for mail (with countdown)
and in your mailbox, plus sold today and the total in the mail. Runs on Advanced Market
Tool's prices – your scans plus the ones other players share on its hidden channel – so it stays current
away from the auction house. Click an item to open it in Advanced Market Tool.<br>
<sub>Setup: <code>/apulse</code> (show/hide) or Settings → Auction Pulse · <code>/apulse lock|reset|options</code> · click the header to fold, right-click for settings · needs AdvancedMarketTool or AMT Core</sub>
</td>
</tr>
<tr>
<td align="center"><img src="docs/icons/PlayersOnline.png" width="64" alt=""></td>
<td>
<b>Players Online</b> · <code>PlayersOnline</code><br>
A small label you can put anywhere, showing how busy it is online compared with usual ("busy +30%"); its tooltip has the same per
level range. The game has no online total for addons and /who stops at 50, so it follows ten small groups of your faction (such as one
class and race at one level) with /who searches every 20 minutes, sent along with your clicks. Hidden, it doesn't count.<br>
<sub>Setup: <code>/online</code> (show/hide) or Settings → Players Online · <code>/online lock|reset|status|options</code> · drag to move, right-click for settings</sub>
</td>
</tr>
<tr>
<td align="center"><img src="docs/icons/AMTBridge.png" width="64" alt=""></td>
<td>
<b>AMT Bridge</b> · <code>AMTBridge</code><br>
Lets Advanced Market Tool be your auction tool while Forever Portfolio (and other addons that read
Auctionator) still gets prices <i>and</i> price history. With Auctionator turned off (recommended), AMT (or the bridge itself)
answers for it and the bridge adds Auctionator's price database (worked out from AMT's history) and its
"scan complete" event; Crafter's Journal's Scan button starts AMT's full scan. With Auctionator on, AMT's prices and missing history days are written into
Auctionator's database. Pick lowest buyout (like Auctionator) or AMT's market value as the price.
It also puts Crafter's Journal's shopping list on AMT's Shopping List and keeps it up to date as you buy (bags and mail counted,
merchant materials left out). Your own items there stay; what you change by hand on a synced item sticks until Crafter's Journal no longer needs it.
In the profession window it shows how many of each reagent are in your bags, bank and mail, and a button adds what the recipe still misses to that list (enchants too; for reagents you can craft yourself, their materials).
It also stops AMT (2.9.1) from recording an auction mail again, at full price, for every stack taken from it; purchases already
recorded that way are removed once, with a copy kept in <code>AMTBridgeDB.repeats</code>.<br>
<sub>Setup: <code>/amtbridge</code> (status) or Settings → AMT Bridge · <code>/amtbridge sync|list|list reset|debug|options</code> · needs AdvancedMarketTool or AMT Core</sub>
</td>
</tr>
<tr>
<td align="center"><img src="docs/icons/AMTAutomations.png" width="64" alt=""></td>
<td>
<b>AMT Automations</b> · <code>AMTAutomations</code><br>
TradeSkillMaster-style groups and operations for Advanced Market Tool, in an "Automations" tab of its window. Put items in groups
(by hand, from your bags, from a TSM <code>i:123,i:456</code> list, or with a filter like <code>type: cloth, quality &gt;= 2</code>) and give a group rules to
<i>post</i> (minimum, normal and maximum price, undercut, stack size, limit, keep some), <i>cancel</i> (undercut by at least so much, matched at the same price, only when enough are ahead of yours, only when the lost deposit is small enough, or could ask more now) and
<i>buy</i> (everything under a price, until you have enough). Subgroups use their parent's rules unless they have their own. Drag groups to reorder them: a run works through them in that order. Prices are
expressions such as <code>max(70% avg7, 120% vendorsell)</code>. At the auction house it looks the prices up, lists what to do and why, and each press of one
button (or key) does the next thing: the game takes one action per press. Never posts under vendor price; budget and gold reserve for buying.
Preview shows what it would do anywhere. "Sellers" lists who else sells your items and how often they matched or undercut you, with a "Who" button (answers in WhoTip Forever's window if you have it). "Results" shows what each group earned in 7 or 30 days: income, profit, lost deposits and spending, from AMT's records; click a group for the same per item, with a score from 0 to 100 (profit each, how many sold, how much of it sells, deposits), profit each and what stands out (sells at a loss, deposits eating the profit, mostly expiring). Graphs above the list show profit, income or items sold per day and by group or item. At a merchant, a button sells what you bought at the auction house for less than the merchant pays, and only that. Hides the game's repeated "Auction created." chat line when AMT reports the post itself.<br>
<sub>Setup: <code>/auto</code> · <code>/auto preview|groups|sellers|results|options|help</code> · key binding "Do next" or <code>/click AMTAutomationsGoButton</code> · needs AdvancedMarketTool · tests outside the game: <code>tests\run.ps1</code></sub>
</td>
</tr>
<tr>
<td align="center"><img src="docs/icons/AMTCore.png" width="64" alt=""></td>
<td>
<b>AMT Core</b> · <code>AMTCore</code><br>
Advanced Market Tool without its window: its price database, full scans, sales records and hidden
price-sharing network run in the background, so you can use another auction UI (Auctionator, Blizzard's)
and still get, and share, everyone's prices. Answers for Auctionator and for TradeSkillMaster (<code>TSM_API</code>:
DBMarket, DBMinBuyout, DBRecent, DBHistorical, region averages, VendorSell, custom prices like
<code>first(DBMinBuyout, DBMarket)</code>) while those are off. Reads the full scans and item searches your auction UI
makes, and runs its own full scan only once you've been idle at the AH for a bit. The engine is AMT's own code,
copied by <code>sync.ps1</code> (run it after AMT updates). With AMT itself turned on, AMT Core stays asleep and
copies AMT's data at logout, so you can switch over without losing anything. Keeps AMT's network map (<code>/amt map</code>), with a
column of numbers beside it: players and their versions, channel health, how fresh your prices are and how many came
from others, this session's traffic, and who you got the most prices from.<br>
<sub>Setup: <code>/amt</code> or Settings → AMT Core · <code>/amt map|scan|stop|bags|status|share|sales|buys</code> · turn AdvancedMarketTool off to use it</sub>
</td>
</tr>
<tr>
<td align="center"><img src="docs/icons/WhoTipForever.png" width="64" alt=""></td>
<td>
<b>WhoTip Forever</b> · <code>WhoTipForever</code><br>
Click a player name in chat (any tab) – or shift-click it – and their /who result – level, race, class, guild and zone – shows in a
window like the one an item link opens: it stays until you close it (X or Escape), can be dragged, and has
<i>Target</i>, <i>Inspect</i>, <i>Whisper</i> and <i>Invite</i> buttons (Target and Inspect need the player nearby and are greyed out in combat). A plain click can open the window instead of a whisper, together with it, or not at all. The window opens where you last had it (or at the cursor). Can keep the /who lines out of chat. Names with spaces are
looked up with the quoted name, and Blizzard's Who list stays shut. Idea from
<a href="https://www.curseforge.com/wow/addons/whotip">WhoTip</a> (Retail).<br>
<sub>Setup: <code>/whotip options</code> or Settings → WhoTip · <code>/whotip</code> toggles cursor / last position · <code>/whotip click|reset</code> · <code>/whotip &lt;name&gt;</code> looks someone up</sub>
</td>
</tr>
</table>

## Using them

- Copy an addon folder into `World of Warcraft\_forever_\Interface\AddOns` (or clone this repo there),
  then `/reload` in game.
- Turn one off in the in-game AddOns list rather than deleting its folder.

## Notes for development

- Each addon has `img\icon.tga` (64px, TOC `IconTexture`) and `img\logo.tga` (128px, options panel),
  uncompressed 32-bit TGA. The PNGs in `docs/icons` are copies for this README.
- New addon: add its folder to the allowlist in `.gitignore` (`!/<Name>/`) and a row here.
- More conventions are in `CLAUDE.md`.
