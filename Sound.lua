------------------------------------------------------------------------
-- MB_Companion - Sound effects
-- Every interaction asks for a KEY here; the table below is the only place that says what each
-- key sounds like. The values are sound names of the 3.3.5a client (PlaySound): the client's own
-- UI sounds, so they follow the player's "Sound effects" volume. An unknown name is silently
-- ignored by the client, which is why "/mbc sound test" plays every key one after the other.
--   /mbc sound on|off   switch the addon's sounds (saved)
--   /mbc sound test     play every key, with its name in the chat
------------------------------------------------------------------------
local ns = MB_Companion

local Sound = {}
ns.Sound = Sound

Sound.KEYS = {
  open      = "igCharacterInfoOpen",          -- the MB_Companion window opens
  close     = "igCharacterInfoClose",
  paneOpen  = "igBackPackOpen",               -- bank / guild bank / trade / equipment window opens
  paneClose = "igBackPackClose",
  popup     = "igMainMenuOpen",               -- amount prompt / confirmation
  tab       = "igCharacterInfoTab",           -- main tabs, profession buttons
  click     = "igMainMenuOption",             -- an ordinary button
  select    = "igQuestListSelect",            -- a row, a card, a bag, a menu entry
  pickup    = "igMainMenuOptionCheckBoxOn",   -- an item is picked up (drag starts)
  drop      = "igAbilityIconDrop",            -- an item is dropped on a target / an action succeeded
  cancel    = "igMainMenuOptionCheckBoxOff",  -- dropped on nothing
  equip     = "igAbilityIconDrop",            -- an item was equipped
  coin      = "LOOT_WINDOW_COIN_SOUND",       -- sold / bought
  done      = "igPlayerInvite",               -- a craft sequence is finished
  error     = "igPlayerInviteDecline",        -- a request failed or was refused
}

Sound.ORDER = { "open", "close", "paneOpen", "paneClose", "popup", "tab", "click", "select",
                "pickup", "drop", "cancel", "equip", "coin", "done", "error" }

local MIN_GAP = 0.08          -- the same key is never played twice within this many seconds
local lastPlayed = {}

function Sound.Enabled()
  return not (ns.db and ns.db.sounds == false)
end

-- background = true: only while the MB_Companion window is open (results of requests that may
-- arrive for actions started elsewhere, e.g. from MultiBot's own windows)
function Sound.Play(key, background)
  if not Sound.Enabled() then return end
  local name = Sound.KEYS[key]
  if not name or type(PlaySound) ~= "function" then return end
  if background and not (ns.UI and ns.UI.frame and ns.UI.frame:IsShown()) then return end
  local now = GetTime()
  if key == "error" then Sound.errorAt = now end      -- (Grid: a refused drop is not also a "drop")
  if lastPlayed[key] and now - lastPlayed[key] < MIN_GAP then return end
  lastPlayed[key] = now
  pcall(PlaySound, name)
end

-- play KEY when the button is clicked, whatever else its own click handler does
function Sound.Hook(frame, key)
  if frame and frame.HookScript then
    frame:HookScript("OnClick", function() Sound.Play(key) end)
  end
end

function Sound.Test()
  ns.Print("sound test: every key, one per second (switch the sounds off with /mbc sound off)")
  for i, key in ipairs(Sound.ORDER) do
    ns.After((i - 1) * 1.2, function()
      ns.Print(string.format("  %-9s %s", key, tostring(Sound.KEYS[key])))
      lastPlayed[key] = nil
      pcall(PlaySound, Sound.KEYS[key])
    end)
  end
end
