------------------------------------------------------------------------
-- MB_Companion - English (UK)
-- Keys are identifiers; the text is what the player sees. Placeholders
-- (%d / %s) must keep the SAME order and types as in enUS.lua.
-- Any key missing here silently falls back to the enUS text.
------------------------------------------------------------------------
-- AceLocale-3.0 folds enGB clients into enUS (see its source: enGB is
-- remapped to enUS at load time), so enGB players already get Locales/enUS.lua.
-- This file only exists as a place for UK-spelling overrides: if you ever
-- need one, GetLocale() returns "enGB" on those clients, so write them as
--     if GetLocale() ~= "enGB" then return end
--     local L = LibStub("AceLocale-3.0"):GetLocale("MB_Companion")
--     L["SOME_KEY"] = "British variant"
-- (direct assignment on the table returned by GetLocale is allowed).
if GetLocale() ~= "enGB" then return end
local L = LibStub("AceLocale-3.0"):GetLocale("MB_Companion")
-- no UK-specific wording is needed so far.
