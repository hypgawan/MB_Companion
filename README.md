# MB_Companion

A **World of Warcraft 3.3.5a** (Wrath of the Lich King) addon to manage your **Playerbots** from a single window: group, crafting, inventory, bank, trade and equipment.

It is a **companion to [MultiBot Chatless](https://github.com/Wishmaster117/MultiBot-Chatless)**: it relies on the server-side bridge [mod-multibot-bridge](https://github.com/Wishmaster117/mod-multibot-bridge).

---

## Features

**Group**
- Lists **bots only** (human players are filtered out after checking with the bridge).
- Detailed cards for a 5-player group, compact list for a raid (`/mbc layout`).
- Each bot's gold and bag occupancy.

**Crafting**
- The bot's professions, skill level, recipes colored by difficulty, text search.
- Filters by difficulty, rarity, subcategory and equipment slot; collapsible categories.
- **Multiple crafts** run in sequence, with a stop button.
- **Buy the missing reagents** (same request as MultiBot's own buy button).

**Inventory**
- The bot's bags as one combined grid or one block per bag, a bag bar, and drag & drop to move, merge or swap items.
- **Swap equipped bags** from the bag bar (needs the [server patch](#bridge-patch)).
- Actions: **use**, **destroy** (with confirmation), **open** items, **sell everything sellable**.
- **Bank** and **guild bank**: deposit, withdraw, withdraw into a chosen slot (Shift: pick the amount).
- **Trade with the bot**: the addon starts the trade, mirrors the trade window and lets you add and remove items. Soulbound gear goes to the "will not be traded" slot, so you can enchant it.
- Bank / guild bank / trade panes are picked with icon tabs under the right-hand pane.

**Equipment**
- A character-sheet style window docked to the left of the main window, with the bot's **3D model**.
- **Equip** by drag & drop or right-click from the inventory; **unequip** by right-click or by dragging into the bags.
- An **ammo** slot to the right of the ranged slot.

**Quality of life**
- A draggable launcher button (left click: open/close, drag: move, right click: lock/unlock).
- A **"sell everything" button for the whole group** next to the launcher.
- **Sound effects** on interactions (can be turned off).
- Interface in **English, French, German and Spanish** (follows the client language).

---

## Requirements

- A **WoW 3.3.5a** client.
- An **AzerothCore** server running **mod-playerbots**.
- Server side: **[mod-multibot-bridge](https://github.com/Wishmaster117/mod-multibot-bridge)**, version of **December 17, 2026 or later**.
- Server side: the **[bridge patch](#bridge-patch)** shipped with this repository, **required to change equipped bags**.
- Client side: **[MultiBot Chatless](https://github.com/Wishmaster117/MultiBot-Chatless)** version of **December 24, 2026 or later**, installed and enabled (declared as a dependency in the `.toc`).

MB_Companion 1.1.3 does not work with older versions of MultiBot or the bridge: update both together.

Some features depend on the capabilities advertised by the bridge (exact inventory, equip / unequip, bulk sell, open items, trade). When one is missing, the addon says so instead of failing silently.

---

## Installation

Download this repository (**Code → Download ZIP**) or clone it.

### Server Side

#### Bridge patch

`mod-multibot-bridge-bagswap.patch` (at the root of this repository) modifies `mod-multibot-bridge` so that `ITEM_MOVE` requests can handle the equipped-bag slots. It is **required to equip, replace or remove a bag** from the bag bar. Everything else works without it; the addon shows an explicit message if you try to change a bag on an unpatched bridge.

> **Important:** The patch applies cleanly to the bridge as of December 29, 2026, but it has not been compiled or validated in game yet. Back up your module before proceeding.

1. Open a terminal (Git Bash, Command Prompt, PowerShell, or any CLI with Git installed).

2. Navigate to the `mod-multibot-bridge` module directory:

   ```bash
   cd /path/to/azerothcore/modules/mod-multibot-bridge
   ```

   Replace `/path/to/azerothcore` with the actual path to your AzerothCore installation.

3. Apply the patch:

   ```bash
   git apply /path/to/mod-multibot-bridge-bagswap.patch
   ```

   Replace `/path/to/mod-multibot-bridge-bagswap.patch` with the actual path to the downloaded patch file.

   > **Note:** If the patch file is already in the current module directory, you can simply run:
   >
   > ```bash
   > git apply mod-multibot-bridge-bagswap.patch
   > ```

4. Rebuild your AzerothCore `worldserver` to compile the changes.

5. Restart your server.

**Updating the bridge later:** the patch has to be applied again after each update. From the module directory:

```bash
git stash
git pull
git apply /path/to/mod-multibot-bridge-bagswap.patch
```

`git stash` sets aside every local change in that directory, including the previous copy of the patch. Then rebuild the `worldserver`.

### Client Side

1. Copy the **`MB_Companion`** folder into `World of Warcraft/Interface/AddOns/`.
2. Make sure MultiBot is in the same `AddOns` folder, then start the game.

> The folder must be named exactly `MB_Companion`.

---

## Usage

Open the window with the **launcher button** or the `/mbc` command.

| Command | Effect |
|---|---|
| `/mbc` (or `/mbcompanion`) | Open / close the window |
| `/mbc button` | Show / hide the launcher button |
| `/mbc reset` | Reset positions and settings |
| `/mbc layout auto\|party\|raid` | Force the group layout |
| `/mbc unverified on\|off` | Show or hide members not yet verified as bot / human |
| `/mbc sound on\|off` | Turn the sound effects on / off |
| `/mbc sound test` | Play every sound, with its name printed in the chat |
| `/mbc equip` | Diagnostic: what the client receives for the selected bot's equipment |

The window tabs (on the right edge) are **Group**, **Crafting** and **Inventory**. The small **Equipment** tab (under the bottom-left corner of the window) only appears on the Inventory page.

---

## Known limitations

- **Equipment is read by inspection**: the bot must be in your group and within inspect range. Out of range, the window shows the last gear it read. The bridge has no request that lists worn items.
- **The server picks the slot**: equipping a ring, trinket or one-handed weapon lets the server choose the destination slot; you cannot target "ring 2".
- **Ammo**: the bridge cannot equip ammo. The addon whispers the playerbots command `e <item link>` to the bot (the bot's reply and the echo of your whisper are hidden for a few seconds). The client cannot read a bot's ammo, so the slot shows the last ammo sent from the addon.
- **Equipping from the bank** is not available yet (withdraw the item first).
- **Random-property items** ("of the Monkey", dungeon satchel gear...): their stats only show if the client receives them. In bags and in the bank, tooltips are built from the bare item id and do not show the suffix. `/mbc equip` helps diagnose this.
- **No stack splitting**: a bridge limitation. Bank withdrawals are made in whole stacks.
- **Bank**: the server returns lines grouped by item, without positions, so it is shown as an item list rather than real slots.
- **Changing equipped bags** requires the [bridge patch](#bridge-patch). A replacement bag must be empty, large enough and of a type that accepts the contents; a bag must be empty to be removed. Not possible in combat.
- **Translations**: German, Spanish and French were written without review by native speakers. `enGB` clients use English.
- **Icons and sounds** use client 3.3.5a paths and sound names; a wrong path shows a green icon and a wrong name is silent. They are gathered at the top of the files concerned so they are easy to fix.

---

## Repository layout

```
README.md
LICENSE
mod-multibot-bridge-bagswap.patch   Patch for mod-multibot-bridge, required to change equipped bags
MB_Companion/
  MB_Companion.toc
  Core.lua  Sound.lua  Widgets.lua  Grid.lua  UI.lua
  Bridge/       Talks to MultiBot.Comm (request queues, response wrappers, own protocol requests, bot detection)
  Roster/       Group: data and view
  Craft/        Crafting: data, craft / purchase engine, view
  Inventory/    Inventory: snapshot, banks, trade, actions, view, dialogs
  Equipment/    Equipment: inspection reading, equip / unequip, window
  Locales/      enUS (default), frFR, deDE, esES, enGB
  Libs/         LibStub, AceLocale-3.0 (Ace3)
```

### For developers

- 3.3.5a client Lua (5.1): no `C_Timer`, no native `SetSize` / `SetShown` (helpers `ns.Size`, `ns.SetShown`, `ns.SetEnabled`), home-made timers `ns.After` / `ns.Cancel`.
- Everything lives in the global table `MB_Companion`; only the `Bridge/` layer talks to `MultiBot.Comm`. MultiBot's response callbacks are **wrapped** (consume what is ours, observe the rest, forward everything) and item actions are observed and refreshed with their own delays, never relying on callbacks.
- The exact inventory and the trade offers are requested by `Bridge/BridgeProtocol.lua` itself, with its own tokens, because MultiBot only serves the bot shown in its open inventory window.
- Strings live in `Locales/*.lua` (AceLocale). A new key goes into all four files with the same `%d` / `%s` placeholders; keys built at runtime go through `ns.T`.
- Saved data: `MB_CompanionDB`.

---

## Credits and licenses

- **MultiBot Chatless** and **mod-multibot-bridge**: [Wishmaster117](https://github.com/Wishmaster117). MB_Companion only exists thanks to them.
- **mod-playerbots** and **AzerothCore** for the bots and the server.
- **LibStub** and **AceLocale-3.0** (Ace3), bundled in `Libs/` under their original license (`Libs/LICENSE-Ace3.txt`).
- Author: **hypgawan**.

Distributed under the MIT License. See `LICENSE` for more information.
