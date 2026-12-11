local ADDON = ...
local started = false

local function Init()
if started then return end
local LDB = LibStub and LibStub:GetLibrary("LibDataBroker-1.1", true)
if not LDB then return false end
started = true

BrokerSkillsDB = BrokerSkillsDB or {}
local db = BrokerSkillsDB
if db.mode == nil then db.mode = 1 end -- 1: "Skills 7/11", 2: icon only
local MODE_COUNT = 2

local sections = {}
local total, maxed = 0, 0
local scanning, ignoreUntil = false, 0

-- professions have their own plugin, so skip those headers here
local EXCLUDE = {
  [TRADE_SKILLS or "Professions"] = true,
  [SECONDARY_SKILLS or "Secondary Skills"] = true,
}

-- profession skills belong to Broker Professions: skip them here by name
-- (read from the game's own profession list, plus English names as a backup)
local PROF_NAMES = {}
local function BuildProfNames()
  wipe(PROF_NAMES)
  if GetProfessions and GetProfessionInfo then
    for _, idx in pairs({ GetProfessions() }) do
      local n = GetProfessionInfo(idx)
      if n then PROF_NAMES[n] = true end
    end
  end
  for _, n in ipairs({ "Alchemy", "Blacksmithing", "Enchanting", "Engineering", "Herbalism", "Leatherworking",
                       "Mining", "Skinning", "Tailoring", "Cooking", "Fishing", "First Aid", "Archaeology",
                       "Jewelcrafting", "Inscription", "Camping" }) do
    PROF_NAMES[n] = true
  end
end

local function IsProfessionHeader(name)
  return EXCLUDE[name] or (name and name:find("Profession"))
end

local function SkillColor(rank, max)
  if not max or max == 0 then return "888888" end
  local p = rank / max
  if p >= 1 then return "999999" end
  return format("ff%02x00", math.floor(255 * p))
end

local function Fmt(v)
  local c = SkillColor(v.rank, v.max)
  local mod = (v.modifier and v.modifier > 0) and format("|cff00ff00+%d|r", v.modifier) or ""
  if v.max <= 1 then
    return format("|cff%s%s|r", c, v.rank >= 1 and "Known" or "-")
  end
  return format("|cff%s%d|r%s|cff%s/%d|r", c, v.rank, mod, c, v.max)
end

----------------------------------------------------------------
-- skill API: modern C_SkillInfo first, Classic globals as a backup
----------------------------------------------------------------
local SI = C_SkillInfo

local function HasAPI()
  return (SI and SI.GetSkillLineInfo) or (GetNumSkillLines and GetSkillLineInfo)
end

-- normalized: { name, isHeader, collapsed, rank, modifier, max } or nil past the end
local function GetInfo(i)
  if SI and SI.GetSkillLineInfo then
    local t = SI.GetSkillLineInfo(i)
    if not t then return nil end
    return { name = t.name, isHeader = t.isHeader and true or false, collapsed = t.isCollapsed and true or false,
             rank = t.rank or 0, modifier = t.modifier or 0, max = t.maxRank or 0 }
  elseif GetSkillLineInfo then
    local name, header, isExpanded, rank, _, modifier, maxRank = GetSkillLineInfo(i)
    if not name then return nil end
    return { name = name, isHeader = header and true or false, collapsed = (header and not isExpanded) and true or false,
             rank = rank or 0, modifier = modifier or 0, max = maxRank or 0 }
  end
end

local function Count()
  if SI and SI.GetNumSkillLines then return SI.GetNumSkillLines() or 0 end
  if GetNumSkillLines then return GetNumSkillLines() or 0 end
  local n = 0
  while n < 500 and GetInfo(n + 1) do n = n + 1 end -- probe until the list ends
  return n
end

local function Expand(i)
  if SI and SI.ExpandSkillHeader then SI.ExpandSkillHeader(i)
  elseif ExpandSkillHeader then ExpandSkillHeader(i) end
end

local function Collapse(i)
  if SI and SI.CollapseSkillHeader then SI.CollapseSkillHeader(i)
  elseif CollapseSkillHeader then CollapseSkillHeader(i) end
end

local function Scan()
  wipe(sections)
  total, maxed = 0, 0
  if not HasAPI() then return false end

  scanning = true
  -- expand collapsed headers (bottom-up) so every skill is listed, restore afterwards
  local collapsed = {}
  for i = Count(), 1, -1 do
    local info = GetInfo(i)
    if info and info.isHeader and info.collapsed then Expand(i); collapsed[info.name] = true end
  end

  BuildProfNames()
  local seen = {}
  local cur
  for i = 1, Count() do
    local info = GetInfo(i)
    if info then
      if info.isHeader then
        if IsProfessionHeader(info.name) then cur = nil
        else cur = { name = info.name, list = {} }; sections[#sections + 1] = cur end
      elseif cur and info.name and not PROF_NAMES[info.name] and not seen[info.name] then
        seen[info.name] = true
        cur.list[#cur.list + 1] = { name = info.name, rank = info.rank, max = info.max, modifier = info.modifier }
        total = total + 1
        if info.max > 0 and info.rank >= info.max then maxed = maxed + 1 end
      end
    end
  end

  for i = Count(), 1, -1 do
    local info = GetInfo(i)
    if info and info.isHeader and collapsed[info.name] then Collapse(i) end
  end

  -- drop empty sections
  for i = #sections, 1, -1 do
    if #sections[i].list == 0 then table.remove(sections, i) end
  end

  scanning = false
  ignoreUntil = GetTime() + 0.3 -- expanding/collapsing fires skill events; ignore those
  return true
end

local obj = LDB:NewDataObject("Skills", {
  type = "data source",
  label = "Skills",
  text = "Skills",
  icon = "Interface\\Icons\\INV_Sword_04",
})

local RefreshPopup

local function Update()
  local ok = Scan()
  if not ok then
    obj.text = "No skill API"
  elseif db.mode == 2 then
    obj.text = ""
  elseif total == 0 then
    obj.text = "No skills"
  else
    obj.text = format("Skills |cff%s%d/%d|r", maxed == total and "999999" or "ffff00", maxed, total)
  end
  if RefreshPopup then RefreshPopup() end
end

local pending = false
local function QueueUpdate()
  if scanning or GetTime() < ignoreUntil or pending then return end
  if not C_Timer then Update(); return end
  pending = true
  C_Timer.After(0.3, function() pending = false; Update() end)
end

----------------------------------------------------------------
-- hover window (display only, so no secure/protected issues)
----------------------------------------------------------------
local popup = CreateFrame("Frame", "BrokerSkillsPopup", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
popup:SetFrameStrata("TOOLTIP")
popup:SetClampedToScreen(true)
popup:EnableMouse(true)
popup:Hide()
if popup.SetBackdrop then
  pcall(popup.SetBackdrop, popup, {
    bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
    edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
    tile = true, tileSize = 16, edgeSize = 14,
    insets = { left = 3, right = 3, top = 3, bottom = 3 },
  })
  if popup.SetBackdropColor then popup:SetBackdropColor(0, 0, 0, 0.92) end
end

local popupAnchor
local function IsOver(frame)
  if frame.IsMouseOver then return frame:IsMouseOver() end
  return MouseIsOver and MouseIsOver(frame)
end

popup:SetScript("OnUpdate", function(self, elapsed)
  self.t = (self.t or 0) + elapsed
  if self.t < 0.1 then return end
  self.t = 0
  if IsOver(self) or (popupAnchor and IsOver(popupAnchor)) then
    self.grace = 0
  else
    self.grace = (self.grace or 0) + 0.1
    if self.grace >= 0.3 then self:Hide() end
  end
end)

local lines = {}
local function GetLine(i)
  local l = lines[i]
  if l then return l end
  l = {}
  l.left = popup:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  l.right = popup:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  lines[i] = l
  return l
end

RefreshPopup = function()
  if not popup:IsShown() then return end
  local LINE_H = 15
  local y, idx, width = -10, 0, 150

  local function Put(leftText, rightText, header)
    idx = idx + 1
    local l = GetLine(idx)
    if header then y = y - (idx > 1 and 6 or 0) end
    l.left:SetFontObject(header and GameFontNormal or GameFontHighlight)
    l.left:ClearAllPoints()
    l.left:SetPoint("TOPLEFT", popup, "TOPLEFT", 10, y)
    l.left:SetText(leftText)
    l.right:ClearAllPoints()
    l.right:SetPoint("TOPRIGHT", popup, "TOPRIGHT", -10, y)
    l.right:SetText(rightText or "")
    l.left:Show(); l.right:Show()
    width = math.max(width, 10 + l.left:GetStringWidth() + 24 + l.right:GetStringWidth() + 10)
    y = y - LINE_H
  end

  if #sections == 0 then
    Put(HasAPI() and "No skills found." or "Skill functions not found on this client.", "", false)
  end
  for _, s in ipairs(sections) do
    Put(s.name, "", true)
    for _, v in ipairs(s.list) do Put(v.name, Fmt(v), false) end
  end
  for i = idx + 1, #lines do lines[i].left:Hide(); lines[i].right:Hide() end
  popup:SetSize(width, -y + 8)
end

local function ShowPopup(anchor)
  popupAnchor = anchor
  popup.grace = 0
  popup:ClearAllPoints()
  local _, cy = anchor:GetCenter()
  if cy and cy > (UIParent:GetHeight() / 2) then
    popup:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -2)
  else
    popup:SetPoint("BOTTOMLEFT", anchor, "TOPLEFT", 0, 2)
  end
  popup:Show()
  RefreshPopup()
end

function obj.OnEnter(frame) ShowPopup(frame) end
function obj.OnLeave() end
-- Left click opens the character sheet's Skills pane (the client names it SkillsFrame).
local function IsSkillsTab(tab)
  for _, key in ipairs({ "frame", "subFrame", "subframe", "name", "tooltipText", "tooltip" }) do
    local value = tab[key]
    if type(value) == "string" and value:lower():find("skill", 1, true) then return true end
  end
  return false
end

local function OpenSkillsPane()
  if not ToggleCharacter then return end
  if not (CharacterFrame and CharacterFrame:IsShown()) then
    securecall(ToggleCharacter, "PaperDollFrame")
  end
  for i = 1, 10 do
    local tab = _G["PaperDollSidebarTab" .. i]
    if tab and IsSkillsTab(tab) then
      securecall(tab.Click, tab)
      return
    end
  end
  if CharacterFrame_ShowSubFrame then
    securecall(CharacterFrame_ShowSubFrame, "SkillsFrame")
  end
end

function obj.OnClick(_, button)
  if button ~= "RightButton" then
    OpenSkillsPane()
    return
  end
  if button == "RightButton" then
    db.mode = (db.mode % MODE_COUNT) + 1
    Update()
  end
end

local f = CreateFrame("Frame")
for _, e in ipairs({ "SKILL_LINES_CHANGED", "CHAT_MSG_SKILL", "PLAYER_LEVEL_UP", "PLAYER_ENTERING_WORLD" }) do
  pcall(f.RegisterEvent, f, e)
end
f:SetScript("OnEvent", QueueUpdate)
Update()

-- /bsdump : looks for skill-related functions and tables on this client
SLASH_BROKERSKILLS1 = "/bsdump"
SlashCmdList["BROKERSKILLS"] = function()
  print("|cffffff00BrokerSkills|r C_SkillInfo:", tostring(C_SkillInfo), "C_SkillInfo.GetSkillLineInfo:", tostring(C_SkillInfo and C_SkillInfo.GetSkillLineInfo), "GetNumSkillLines:", tostring(GetNumSkillLines))
  print("sections:", #sections, "skills:", total, "maxed:", maxed)
  local found = {}
  for k, v in pairs(_G) do
    if type(k) == "string" and (k:find("Skill") or k:find("Proficien")) and not k:find("^TradeSkill") and not k:find("^ProfessionsFrame") then
      local tv = type(v)
      if tv == "function" or (tv == "table" and k:find("^C_")) then found[#found + 1] = k .. " (" .. tv .. ")" end
    end
  end
  table.sort(found)
  print("skill-related globals:", #found)
  for i = 1, math.min(#found, 60) do print("  " .. found[i]) end
  for _, name in ipairs({ "C_SkillLine", "C_SkillLines", "C_CharacterSkills", "C_Skills" }) do
    local t = _G[name]
    if type(t) == "table" then
      local keys = {}
      for k in pairs(t) do keys[#keys + 1] = tostring(k) end
      table.sort(keys)
      print(name .. ": " .. table.concat(keys, ", "))
    end
  end
end

return true
end

-- LibDataBroker comes from another addon, so wait until everything has loaded
local starter = CreateFrame("Frame")
starter:RegisterEvent("PLAYER_LOGIN")
starter:SetScript("OnEvent", function()
  if not Init() then
    print("|cffffff00Broker Skills:|r LibDataBroker-1.1 not found. Install a Broker display addon.")
  end
end)
