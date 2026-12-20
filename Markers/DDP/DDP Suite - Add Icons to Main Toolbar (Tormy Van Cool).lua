-- DDP Suite - Add Icons to Main Toolbar (Tormy Van Cool).lua
-- Safely appends DDP Master Generator & DDP Reader & Converter with custom TVC icons
-- to REAPER's Main Toolbar, preserving all default or user-customized toolbar buttons.

local sep = package.config:sub(1, 1)
local resPath = reaper.GetResourcePath()
local kbPath   = resPath .. sep .. "reaper-kb.ini"
local menuPath = resPath .. sep .. "reaper-menu.ini"

local TARGET_SCRIPTS = {
  {
    fileName = "DDP Marker Editor (Tormy Van Cool).lua",
    label    = "DDP Master Generator",
    icon     = "tvc_DDP_Master_Generator.png",
    cmdStr   = nil
  },
  {
    fileName = "DDP Reader & Converter (Tormy Van Cool).lua",
    label    = "DDP Reader & Converter",
    icon     = "tvc_DDP_Reader_n_Converter.png",
    cmdStr   = nil
  }
}

-- Complete REAPER factory Main Toolbar items (used when [Main toolbar] has not been customized yet)
local DEFAULT_MAIN_TOOLBAR = {
  "item_0=40023 New project",
  "item_1=40025 Open project",
  "item_2=40026 Save project",
  "item_3=-1",
  "item_4=40021 Project settings...",
  "item_5=-1",
  "item_6=40029 Undo",
  "item_7=40030 Redo",
  "item_8=-1",
  "item_9=40364 Toggle metronome",
  "item_10=41156 Toggle auto-crossfade",
  "item_11=1156 Toggle item grouping",
  "item_12=40309 Set ripple editing per-track/all/off",
  "item_13=40070 Toggle move envelope points with media items",
  "item_14=-1",
  "item_15=1157 Toggle snapping",
  "item_16=40145 Toggle grid lines",
  "item_17=-1",
  "item_18=40319 Toggle locking",
  "item_19=-1"
}

-- 1. Lookup Command IDs (_RS...) in reaper-kb.ini
local kbFile = io.open(kbPath, "r")
if not kbFile then
  reaper.ShowMessageBox("Could not open reaper-kb.ini in:\n" .. resPath, "DDP Toolbar Setup", 0)
  return
end

for line in kbFile:lines() do
  local rsHash, scriptRelPath = line:match('^SCR%s+%d+%s+%d+%s+(%S+)%s+".-"%s+"(.-)"')
  if rsHash and scriptRelPath then
    local baseName = scriptRelPath:match("([^/\\]+)$")
    for _, item in ipairs(TARGET_SCRIPTS) do
      if baseName == item.fileName then
        item.cmdStr = "_" .. rsHash
      end
    end
  end
end
kbFile:close()

local missing = {}
for _, item in ipairs(TARGET_SCRIPTS) do
  if not item.cmdStr then
    table.insert(missing, "• " .. item.fileName)
  end
end

if #missing > 0 then
  reaper.ShowMessageBox(
    "The following script(s) were not found in REAPER's Action List:\n\n"
    .. table.concat(missing, "\n")
    .. "\n\nPlease install both DDP scripts via ReaPack first, then run this setup script again.",
    "DDP Toolbar Setup - Missing Scripts",
    0
  )
  return
end

-- 2. Read reaper-menu.ini (and backup if present)
local menuFile = io.open(menuPath, "r")
local content = menuFile and menuFile:read("*all") or ""
if menuFile then menuFile:close() end

if content ~= "" then
  local bak = io.open(menuPath .. ".bak", "w")
  if bak then bak:write(content); bak:close() end
end

local lines = {}
for line in (content .. "\n"):gmatch("([^\r\n]*)\r?\n") do
  table.insert(lines, line)
end
if #lines > 0 and lines[#lines] == "" then table.remove(lines) end

-- 3. Check if [Main toolbar] already exists
local inMainToolbar = false
local mainStartIdx, mainEndIdx = nil, nil
local maxItemIdx = -1
local existingCmds = {}

for i, line in ipairs(lines) do
  local sec = line:match("^%[(.+)%]$")
  if sec then
    if sec == "Main toolbar" then
      inMainToolbar = true
      mainStartIdx = i
    elseif inMainToolbar then
      mainEndIdx = i - 1
      inMainToolbar = false
    end
  elseif inMainToolbar then
    local idxStr, cmdVal = line:match("^item_(%d+)=(%S+)")
    if idxStr then
      local idxNum = tonumber(idxStr)
      if idxNum > maxItemIdx then maxItemIdx = idxNum end
      existingCmds[cmdVal] = true
    end
    local iconIdx = line:match("^icon_(%d+)=")
    if iconIdx and tonumber(iconIdx) > maxItemIdx then
      maxItemIdx = tonumber(iconIdx)
    end
  end
end
if inMainToolbar then mainEndIdx = #lines end

-- 4. Build new lines: preserve existing [Main toolbar] OR initialize with factory defaults first
local addedCount = 0
local newLines = {}

if not mainStartIdx then
  for _, defLine in ipairs(DEFAULT_MAIN_TOOLBAR) do
    table.insert(newLines, defLine)
  end
  maxItemIdx = 19
end

for _, item in ipairs(TARGET_SCRIPTS) do
  if not existingCmds[item.cmdStr] then
    maxItemIdx = maxItemIdx + 1
    table.insert(newLines, string.format("item_%d=%s %s", maxItemIdx, item.cmdStr, item.label))
    table.insert(newLines, string.format("icon_%d=%s", maxItemIdx, item.icon))
    addedCount = addedCount + 1
  end
end

if addedCount == 0 then
  reaper.ShowMessageBox(
    "Both DDP buttons are already present in your Main Toolbar!",
    "DDP Toolbar Setup",
    0
  )
  return
end

if mainStartIdx then
  for offset, newLine in ipairs(newLines) do
    table.insert(lines, mainEndIdx + offset, newLine)
  end
else
  if #lines > 0 then table.insert(lines, "") end
  table.insert(lines, "[Main toolbar]")
  for _, newLine in ipairs(newLines) do
    table.insert(lines, newLine)
  end
end

local outFile = io.open(menuPath, "w")
if not outFile then
  reaper.ShowMessageBox("Error: Cannot write to reaper-menu.ini", "DDP Toolbar Setup", 0)
  return
end
outFile:write(table.concat(lines, "\n") .. "\n")
outFile:close()

local ans = reaper.ShowMessageBox(
  string.format(
    "Successfully appended %d DDP button(s) with custom TVC icons to your Main Toolbar!\n\nClick OK to restart REAPER now (or Cancel to restart manually later).",
    addedCount
  ),
  "DDP Toolbar Setup Complete",
  1 -- OK / Cancel
)

if ans == 1 then -- OK clicked
  local exeDir = reaper.GetExePath()
  local osName = reaper.GetOS()

  if osName:match("Win") then
    -- Windows (handles both standard and portable installs)
    local exePath = exeDir .. "\\reaper.exe"
    reaper.ExecProcess('"' .. exePath .. '" -newinst', -2)
  elseif osName:match("OSX") or osName:match("macOS") then
    -- macOS: launch a new instance after 1 second so the current one closes cleanly first
    local appBundle = exeDir:gsub("/Contents/MacOS$", "")
    os.execute('(sleep 1 && open -n "' .. appBundle .. '") &')
  else
    -- Linux
    local exePath = exeDir .. "/reaper"
    os.execute('(sleep 1 && "' .. exePath .. '" -newinst) &')
  end

  reaper.Main_OnCommand(40004, 0) -- File: Quit REAPER
end

