-- DDP Suite - Marker Editor (Tormy Van Cool).lua
-- Interactive ReaImGui Generator & Auto-Marker Writer for REAPER (v1.8)
-- Features:
--   1. Built-in Undo/Redo Stack (CTRL+Z / CTRL+Y) + Automatic REAPER Timeline Undo Sync
--   2. Real-Time Timeline Sync (Automatically reflects markers deleted, moved, or edited on REAPER's timeline)
--   3. Dynamic PLAY / STOP Toggle Button + Seek Play Toggle (Smooth Rounded Button Corners)
--   4. Marker Click-to-Locate: With Seek Play OFF moves green Edit Cursor only; With Seek Play ON jumps playback immediately
--   5. Custom Background Image (Black_BG_Panel_2.png) & Right-Docked Logo (TVC_logo_emb.png)
--   6. Full-Width Widescreen Layout (1760x700) with Dynamic Table Height & Stretchable Columns
--   7. Runtime ReaImGui Dependency Check (with automatic ReaPack prompt)
--   8. Album (@) Marker Visible & Editable Both in Header AND as Dedicated Row in the Table
--   9. Full Album (@) and Per-Track (#) Red Book / CD-Text Fields in Exact Custom Order
--  10. Full Red Book + Extended Genre Library (Dropdown + Custom Text)
--  11. Strict Red Book Timing & Pre-gap Enforcement (75 fps CD Frames)
--  12. CD-Text Character Sanitizer (ASCII Safe) & Live Byte Counter (3000-byte QC limit)
--  13. Brand Text Block (Arial): "DDP" / "Master Generator" / "by Tormy Van Cool" drawn as live vector text
--  14. Album (@) marker can be removed (X button) / re-added, and follows deletions made on REAPER's timeline
--  15. Marker numbers follow the ruler order: Index 0 (!) of track 1 = 1, songs (#) = 2.., Album (@) = last (the app shows the same numbers)
--  18. Track 1's Index 0 (!) marker (always marker 1, at 0:00) is listed in the table as its own row
--  19. UPC/EAN exists only on the Album (@), in its header field (one UPC/EAN per disc, as in Red Book / CD-Text); tracks carry the ISRC
--  16. Track 1 always gets its Index 0 / pre-gap (!) marker at 0:00; (!) markers for tracks 2+ are optional (checkbox, OFF by default)
--  17. Deleting a track or the @ album in the window also removes its marker(s) from the REAPER timeline immediately
--  20. First-run Main Toolbar setup (adds the DDP buttons with icons, asks once, remembers the answer) + "Toolbar Setup" button

-- Dependency Check: ReaImGui
if not reaper.ImGui_CreateContext then
  local res = reaper.ShowMessageBox(
    "This script requires 'ReaImGui' (ReaScript binding for Dear ImGui).\n\nWould you like to open ReaPack to install it now?",
    "Missing Dependency: ReaImGui",
    4 -- Yes / No
  )
  if res == 6 and reaper.ReaPack_BrowsePackages then
    reaper.ReaPack_BrowsePackages("ReaImGui")
  elseif res == 6 then
    reaper.ShowMessageBox(
      "ReaPack was not found.\nPlease install ReaPack from reapack.com, then install 'ReaImGui'.",
      "ReaPack Not Found",
      0
    )
  end
  return
end

-- ===================================================================================
-- DDP Suite - Main Toolbar Setup (integrated from "DDP Suite - Add Icons to Main Toolbar")
-- At every start of the editor it checks whether the "DDP Master Generator" and "DDP Reader & Converter"
-- buttons are on REAPER's Main Toolbar. If they are, nothing happens. If they are not, it offers to append them
-- (with the custom TVC icons).
--   * the toolbar itself is the only thing that is checked: nothing is ever written to reaper-extstate.ini,
--     so uninstalling and reinstalling the suite (or removing the buttons) just works
--   * existing toolbar buttons are never touched, reaper-menu.ini is backed up before it is changed
--   * answering "No" is remembered only until REAPER is closed (so the question does not repeat every time
--     the editor is opened during the same session)
--   * the "Toolbar Setup" button inside the editor runs it again whenever needed
-- ===================================================================================
local TB_EXT_SECTION = "TVC_DDP_Suite"
local TB_EXT_KEY     = "main_toolbar_declined" -- session-only memory of a "No" (never persisted to disk)
local tbStartupNote  = nil -- note for the editor status bar (first-run result or why it was skipped)
local tbStartupWarn  = false

-- Complete REAPER factory Main Toolbar items (used when [Main toolbar] has not been customized yet)
local TB_DEFAULT_MAIN_TOOLBAR = {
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

-- dryRun = true : only check, write nothing.
-- Returns status, info:
--   "already" : both buttons are already on the Main Toolbar
--   "missing" : info = list of script file names not found in REAPER's Action List
--   "error"   : info = error message
--   "pending" : (dryRun) info = number of buttons that would be added
--   "added"   : info = number of buttons added
local function tbSetupMainToolbar(dryRun)
  local sep = package.config:sub(1, 1)
  local resPath  = reaper.GetResourcePath()
  local kbPath   = resPath .. sep .. "reaper-kb.ini"
  local menuPath = resPath .. sep .. "reaper-menu.ini"

  local targets = {
    {
      fileName = "DDP Suite - Marker Editor (Tormy Van Cool).lua",
      label    = "DDP Master Generator",
      icon     = "tvc_DDP_Master_Generator.png",
      cmdStr   = nil
    },
    {
      fileName = "DDP Suite - Reader-Converter (Tormy Van Cool).lua",
      label    = "DDP Reader & Converter",
      icon     = "tvc_DDP_Reader_n_Converter.png",
      cmdStr   = nil
    }
  }

  -- 1. Lookup Command IDs (_RS...) in reaper-kb.ini
  local kbFile = io.open(kbPath, "r")
  if not kbFile then
    return "error", "Could not open reaper-kb.ini in:\n" .. resPath
  end

  for line in kbFile:lines() do
    local rsHash, scriptRelPath = line:match('^SCR%s+%d+%s+%d+%s+(%S+)%s+".-"%s+"(.-)"')
    if rsHash and scriptRelPath then
      local baseName = scriptRelPath:match("([^/\\]+)$")
      for _, item in ipairs(targets) do
        if baseName == item.fileName then
          item.cmdStr = "_" .. rsHash
        end
      end
    end
  end
  kbFile:close()

  local missing = {}
  for _, item in ipairs(targets) do
    if not item.cmdStr then
      table.insert(missing, item.fileName)
    end
  end
  if #missing > 0 then
    return "missing", missing
  end

  -- 2. Read reaper-menu.ini
  local menuFile = io.open(menuPath, "r")
  local content = menuFile and menuFile:read("*all") or ""
  if menuFile then menuFile:close() end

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
    for _, defLine in ipairs(TB_DEFAULT_MAIN_TOOLBAR) do
      table.insert(newLines, defLine)
    end
    maxItemIdx = 19
  end

  for _, item in ipairs(targets) do
    if not existingCmds[item.cmdStr] then
      maxItemIdx = maxItemIdx + 1
      table.insert(newLines, string.format("item_%d=%s %s", maxItemIdx, item.cmdStr, item.label))
      table.insert(newLines, string.format("icon_%d=%s", maxItemIdx, item.icon))
      addedCount = addedCount + 1
    end
  end

  if addedCount == 0 then return "already", 0 end
  if dryRun then return "pending", addedCount end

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

  -- 5. Backup (only now that a change is really going to be made), then write
  if content ~= "" then
    local bak = io.open(menuPath .. ".bak", "w")
    if bak then bak:write(content); bak:close() end
  end

  local outFile = io.open(menuPath, "w")
  if not outFile then
    return "error", "Error: Cannot write to reaper-menu.ini"
  end
  outFile:write(table.concat(lines, "\n") .. "\n")
  outFile:close()

  return "added", addedCount
end

-- Restart REAPER (new instance first, so the new toolbar is read at startup; handles standard and portable installs)
local function tbRestartReaper()
  local exeDir = reaper.GetExePath()
  local osName = reaper.GetOS()

  if osName:match("Win") then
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

-- Offer to restart REAPER so the new buttons appear. Returns true when REAPER is quitting.
-- With unsaved changes REAPER is NOT restarted automatically (quitting could be cancelled at the save prompt,
-- which would leave two REAPER windows open).
local function tbOfferRestart(addedCount)
  if reaper.IsProjectDirty(0) > 0 then
    reaper.ShowMessageBox(
      string.format(
        "Successfully appended %d DDP button(s) with custom TVC icons to your Main Toolbar!\n\nYour project has unsaved changes, so REAPER will not be restarted automatically.\nPlease save your work and restart REAPER to see the new buttons.",
        addedCount
      ),
      "DDP Toolbar Setup Complete",
      0
    )
    return false
  end

  local ans = reaper.ShowMessageBox(
    string.format(
      "Successfully appended %d DDP button(s) with custom TVC icons to your Main Toolbar!\n\nClick OK to restart REAPER now, or Cancel to restart later: the buttons will appear the next time REAPER starts.",
      addedCount
    ),
    "DDP Toolbar Setup Complete",
    1 -- OK / Cancel
  )
  if ans == 1 then
    tbRestartReaper()
    return true
  end

  reaper.ShowMessageBox(
    "The DDP buttons have been added to your Main Toolbar.\n\nThey will appear the next time you start REAPER.",
    "DDP Toolbar Setup",
    0
  )
  return false
end

-- Startup check (called once, BEFORE the editor window opens).
-- Returns true when REAPER is restarting (the editor must not open).
local function tbFirstRun()
  -- "No" is remembered for this REAPER session only (persist = false below)
  if reaper.GetExtState(TB_EXT_SECTION, TB_EXT_KEY) ~= "" then return false end

  local status, info = tbSetupMainToolbar(true)
  if status == "already" then
    return false -- both buttons are on the Main Toolbar: nothing to do
  elseif status == "missing" then
    -- scripts not registered in the Action List (yet): no dialog, but say so in the status bar
    local names = {}
    for _, name in ipairs(info) do table.insert(names, name) end
    tbStartupNote = "Toolbar setup skipped: not found in the Action List: " .. table.concat(names, ", ")
      .. ". Press \"Toolbar Setup\" for details."
    tbStartupWarn = true
    return false
  elseif status ~= "pending" then
    tbStartupNote = "Toolbar setup skipped: " .. tostring(info):gsub("\n", " ") .. " Press \"Toolbar Setup\" for details."
    tbStartupWarn = true
    return false
  end

  local ans = reaper.ShowMessageBox(
    "The \"DDP Master Generator\" and \"DDP Reader & Converter\" buttons are not on your Main Toolbar yet.\n\n"
    .. "Would you like to add them (with their icons)?\n\n"
    .. "Your existing toolbar buttons are kept. REAPER has to restart to show the new buttons, "
    .. "and you will be asked before that happens.\n\n"
    .. "If you answer No, you will be asked again the next time REAPER starts. "
    .. "You can also use the \"Toolbar Setup\" button in this editor at any time.",
    "DDP Suite - Toolbar Buttons",
    4 -- Yes / No
  )
  if ans ~= 6 then
    reaper.SetExtState(TB_EXT_SECTION, TB_EXT_KEY, "1", false) -- this session only
    return false
  end

  local st, info2 = tbSetupMainToolbar(false)
  if st == "added" then
    tbStartupNote = string.format("Toolbar setup: %d DDP button(s) added. They will appear the next time you start REAPER.", info2)
    return tbOfferRestart(info2)
  end

  reaper.ShowMessageBox(type(info2) == "string" and info2 or "Toolbar setup failed.", "DDP Toolbar Setup", 0)
  return false
end

-- Manual run ("Toolbar Setup" button). Returns statusMessage, isWarning.
local function tbManualSetup()
  local status, info = tbSetupMainToolbar(false)

  if status == "already" then
    reaper.ShowMessageBox("Both DDP buttons are already present in your Main Toolbar!", "DDP Toolbar Setup", 0)
    return "Toolbar setup: both DDP buttons are already on the Main Toolbar.", false

  elseif status == "missing" then
    local list = {}
    for _, name in ipairs(info) do table.insert(list, "• " .. name) end
    reaper.ShowMessageBox(
      "The following script(s) were not found in REAPER's Action List:\n\n"
      .. table.concat(list, "\n")
      .. "\n\nPlease install both DDP scripts via ReaPack first, then try again.",
      "DDP Toolbar Setup - Missing Scripts",
      0
    )
    return "Toolbar setup: script(s) not found in the Action List.", true

  elseif status == "error" then
    reaper.ShowMessageBox(info, "DDP Toolbar Setup", 0)
    return "Toolbar setup failed.", true
  end

  -- "added"
  tbOfferRestart(info)
  return string.format("Toolbar setup: %d DDP button(s) added. They will appear the next time you start REAPER.", info), false
end

-- Run the first-run check now, before any window is created
if tbFirstRun() then return end

local ctx = reaper.ImGui_CreateContext('DDP Master Generator by Tormy Van Cool - v1.8')

-- Load Custom Assets from Dedicated Subfolder
local scriptPath = ({reaper.get_action_context()})[2]:match("^(.*[/\\])") or ""
local assetsPath = scriptPath .. "DDP Marker Editor Assets/"

local bgImg   = reaper.ImGui_CreateImage(assetsPath .. "Black_BG_Panel_2.png")
local logoImg = reaper.ImGui_CreateImage(assetsPath .. "TVC_logo_emb.png")

if bgImg   then reaper.ImGui_Attach(ctx, bgImg)   end
if logoImg then reaper.ImGui_Attach(ctx, logoImg) end

-- Brand text fonts (Arial) - ReaImGui version-safe
local function ptToPx(pt) return math.floor(pt * 96 / 72 + 0.5) end

local ver = ({reaper.ImGui_GetVersion()})[3] or "0.0.0"
local verMinor = tonumber(ver:match("^%d+%.(%d+)")) or 0
local NEW_FONT_API = (verMinor >= 10)

local BRAND_PX_DDP    = ptToPx(53.4)
local BRAND_PX_MASTER = ptToPx(14)
local BRAND_PX_BY     = ptToPx(7)

local function createFont(size, flags)
  local f
  if NEW_FONT_API then
    f = reaper.ImGui_CreateFont('Arial', flags)
  else
    f = reaper.ImGui_CreateFont('Arial', size, flags)
  end
  reaper.ImGui_Attach(ctx, f)
  return f
end

local BOLD_ITALIC = reaper.ImGui_FontFlags_Bold() | reaper.ImGui_FontFlags_Italic()
local fontDDP    = createFont(BRAND_PX_DDP,    BOLD_ITALIC)
local fontMaster = createFont(BRAND_PX_MASTER, BOLD_ITALIC)
local fontBy     = createFont(BRAND_PX_BY,     reaper.ImGui_FontFlags_None())

local function pushFont(f, size)
  if NEW_FONT_API then reaper.ImGui_PushFont(ctx, f, size)
  else reaper.ImGui_PushFont(ctx, f) end
end

-- Colors are 0xRRGGBBAA
local COL_DDP    = 0xFF4C0FFF  -- 255, 76, 15
local COL_MASTER = 0x08A0FFFF  -- 8, 160, 255
local COL_BY     = 0xFFFFFFFF  -- 255, 255, 255

-- Brand block position: distance from the window's RIGHT edge to the block's left edge,
-- and vertical offset from the window top (tune these two to nudge the whole block)
local BRAND_RIGHT_OFFSET = 420
local BRAND_TOP_OFFSET   = 30

local function drawBrandText()
  local dl = reaper.ImGui_GetWindowDrawList(ctx)
  local winX, winY = reaper.ImGui_GetWindowPos(ctx)
  local winW = reaper.ImGui_GetWindowSize(ctx)

  local x0 = winX + winW - BRAND_RIGHT_OFFSET
  local y0 = winY + BRAND_TOP_OFFSET

  -- "DDP"
  pushFont(fontDDP, BRAND_PX_DDP)
  reaper.ImGui_DrawList_AddText(dl, x0+100, y0 + 20, COL_DDP, "DDP")
  reaper.ImGui_PopFont(ctx)

  -- "Master Generator" (indented, as in your layout)
  local xSub = x0 + 50
  pushFont(fontMaster, BRAND_PX_MASTER)
  reaper.ImGui_DrawList_AddText(dl, xSub+100, y0 + 86, COL_MASTER, "Master Generator")
  reaper.ImGui_PopFont(ctx)

  -- "by Tormy Van Cool"
  pushFont(fontBy, BRAND_PX_BY)
  reaper.ImGui_DrawList_AddText(dl, xSub+100, y0 + 106, COL_BY, "by Tormy Van Cool")
  reaper.ImGui_PopFont(ctx)
end

-- Complete Genre List
local GENRE_LIST = {
  -- Official Red Book / Sony CD-Text Specification Codes
  "Not Used",
  "Not Defined",
  "Adult Contemporary",
  "Alternative Rock",
  "Childrens Music",
  "Classical",
  "Contemporary Christian",
  "Country",
  "Dance",
  "Easy Listening",
  "Erotic",
  "Folk",
  "Gospel",
  "Hip Hop",
  "Jazz",
  "Latin",
  "Musical",
  "New Age",
  "Opera",
  "Operetta",
  "Pop Music",
  "RAP",
  "Reggae",
  "Rock Music",
  "Rhythm & Blues",
  "Sound Effects",
  "Sound Track",
  "Spoken Word",
  "World Music",

  -- Extended Classical, Opera & Acoustic
  "Baroque",
  "Chamber Music",
  "Choral",
  "Contemporary Classical",
  "Early Music",
  "Impressionist",
  "Minimalism",
  "Modern Classical",
  "Orchestral",
  "Renaissance",
  "Romantic",
  "Sacred Music",
  "Solo Instrumental",
  "Symphonic",

  -- Extended Rock, Metal & Punk
  "Acoustic Rock",
  "Alternative",
  "Art Rock",
  "Black Metal",
  "Blues Rock",
  "Classic Rock",
  "Death Metal",
  "Doom Metal",
  "Emo",
  "Experimental Rock",
  "Folk Rock",
  "Garage Rock",
  "Glam Rock",
  "Gothic Metal",
  "Gothic Rock",
  "Grunge",
  "Hard Rock",
  "Hardcore Punk",
  "Heavy Metal",
  "Indie Pop",
  "Indie Rock",
  "Industrial",
  "Industrial Metal",
  "Math Rock",
  "Metalcore",
  "New Wave",
  "Noise Rock",
  "Post-Hardcore",
  "Post-Metal",
  "Post-Punk",
  "Post-Rock",
  "Power Metal",
  "Progressive Metal",
  "Progressive Rock",
  "Psychedelic Rock",
  "Punk Rock",
  "Shoegaze",
  "Ska",
  "Ska Punk",
  "Sludge Metal",
  "Soft Rock",
  "Southern Rock",
  "Stoner Rock",
  "Symphonic Metal",
  "Thrash Metal",

  -- Extended Electronic & Club
  "Acid House",
  "Ambient",
  "Bass Music",
  "Breakbeat",
  "Chillout",
  "Chiptune",
  "Dark Ambient",
  "Deep House",
  "Downtempo",
  "Drone",
  "Drum and Bass",
  "Dub",
  "Dubstep",
  "Electro",
  "Electronic",
  "Electronica",
  "Eurodance",
  "Experimental Electronic",
  "Future Bass",
  "Garage / UK Garage",
  "Glitch",
  "Hardstyle",
  "House",
  "IDM",
  "Jungle",
  "Lo-Fi",
  "Minimal Techno",
  "Progressive House",
  "Psytrance",
  "Synthpop",
  "Synthwave",
  "Tech House",
  "Techno",
  "Trance",
  "Trip Hop",

  -- Extended Jazz, Blues, Soul & Funk
  "Acid Jazz",
  "Avant-Garde Jazz",
  "Bebop",
  "Big Band",
  "Blues",
  "Bossa Nova",
  "Chicago Blues",
  "Contemporary Jazz",
  "Cool Jazz",
  "Delta Blues",
  "Disco",
  "Electric Blues",
  "Free Jazz",
  "Funk",
  "Fusion",
  "Hard Bop",
  "Latin Jazz",
  "Modal Jazz",
  "Motown",
  "Neo-Soul",
  "Smooth Jazz",
  "Soul",
  "Swing",
  "Vocal Jazz",

  -- Extended Hip Hop, R&B & Urban
  "Boom Bap",
  "Conscious Hip Hop",
  "Contemporary R&B",
  "Drill",
  "G-Funk",
  "Gangsta Rap",
  "Grime",
  "Instrumental Hip Hop",
  "Old School Hip Hop",
  "Trap",

  -- Extended Pop, Folk, Country & World
  "Acoustic",
  "Afrobeat",
  "Americana",
  "Bluegrass",
  "Celtic",
  "Chanson",
  "City Pop",
  "Contemporary Folk",
  "Dance-Pop",
  "Dream Pop",
  "Electropop",
  "Flamenco",
  "Indie Folk",
  "Italian Pop",
  "K-Pop",
  "J-Pop",
  "Outlaw Country",
  "Reggaeton",
  "Salsa",
  "Samba",
  "Singer-Songwriter",
  "Tango",
  "Traditional Folk",

  -- Stage, Screen, Spoken & Utility
  "Audiobook",
  "Comedy",
  "Documentary",
  "Educational",
  "Field Recordings",
  "Film Score",
  "Holiday / Christmas",
  "Meditation",
  "Podcast",
  "Radio Drama",
  "Test Tone / Calibration",
  "Video Game Music"
}

-- Official Sony CD-Text Languages
local CD_TEXT_LANGUAGES = {
  "English",
  "Italian",
  "French",
  "German",
  "Spanish",
  "Portuguese",
  "Dutch",
  "Swedish",
  "Norwegian",
  "Danish",
  "Finnish",
  "Russian",
  "Polish",
  "Czech",
  "Hungarian",
  "Greek",
  "Turkish",
  "Japanese",
  "Korean",
  "Chinese"
}

-- Red Book & CD-Text Constants
local MIN_TRACK_SECONDS   = 4.0      -- Minimum 4 seconds per track (300 frames)
local MIN_FIRST_PREGAP    = 2.0      -- Track 1 mandatory minimum 2s pre-gap (150 frames)
local CD_TEXT_SAFE_LIMIT  = 2500     -- Warning threshold in bytes
local CD_TEXT_HARD_LIMIT  = 3000     -- Safe Red Book subchannel R-W CD-Text ceiling (~3 KB)

-- Data Model (Album @)
local albumData = {
  pos = nil, -- nil = auto-calculate from project end / last track + 4s
  TITLE = "Untitled Album",
  PERFORMER = "",
  SONGWRITER = "",
  COMPOSER = "",
  ARRANGER = "",
  MESSAGE = "",
  IDENTIFICATION = "",
  EAN = "",
  GENRE = "",
  LANGUAGE = "English",
  enabled = true,  -- false = no @ marker will be written (and the table row is hidden)
  written = false  -- true = an @ marker currently exists on the timeline
}

local tracks = {}
local selectedMarker = nil -- track index (1..N) or "ALBUM"
local seekPlayEnabled = false
local autoSanitizeCDText = true
local writePregapMarkers = false -- false = no '!' before tracks 2+ (track 1 always gets its '!' at 0:00)
local statusMessage = "Ready."
local statusIsWarning = false

-- Timeline Sync & Undo/Redo Stack State
local lastProjectChangeCount = -1
local lastDDPSnapshot = ""
local isWritingMarkers = false
local undoStack = {}
local redoStack = {}
local MAX_UNDO_HISTORY = 50
local reconcileWrittenFlags -- defined below (needs the timeline helpers)

-- REAPER marker number of track i: track 1's Index 0 (!) is marker 1, so the first song is 2, and so on
-- (each optional (!) before tracks 2+ also takes a number)
local function trackMarkerNumber(i)
  local n = 1 + i
  if writePregapMarkers then
    for j = 2, i do
      if tracks[j] and tracks[j].pregap and tracks[j].pregap > 0 then n = n + 1 end
    end
  end
  return n
end

-- Deep copy helper for Undo/Redo snapshots
local function deepCopyTable(orig)
  if type(orig) ~= "table" then return orig end
  local copy = {}
  for k, v in pairs(orig) do
    copy[k] = deepCopyTable(v)
  end
  return copy
end

-- Save current GUI state onto Undo stack before mutating tracks/album
local function pushUndoState(actionLabel)
  table.insert(undoStack, {
    label = actionLabel or "Edit",
    albumData = deepCopyTable(albumData),
    tracks = deepCopyTable(tracks),
    selectedMarker = selectedMarker
  })
  if #undoStack > MAX_UNDO_HISTORY then
    table.remove(undoStack, 1)
  end
  redoStack = {}
end

-- Restore previous state from Undo stack (CTRL+Z)
local function performUndo()
  if #undoStack == 0 then
    -- Fallback to REAPER native Undo if local GUI stack is empty
    reaper.Main_OnCommand(40029, 0) -- Edit: Undo
    return
  end

  table.insert(redoStack, {
    label = "Redo",
    albumData = deepCopyTable(albumData),
    tracks = deepCopyTable(tracks),
    selectedMarker = selectedMarker
  })

  local snap = table.remove(undoStack)
  albumData = snap.albumData
  tracks = snap.tracks
  selectedMarker = snap.selectedMarker
  statusIsWarning = false
  statusMessage = "Undid: " .. snap.label
  reconcileWrittenFlags()
end

-- Re-apply state from Redo stack (CTRL+Y / CTRL+SHIFT+Z)
local function performRedo()
  if #redoStack == 0 then
    reaper.Main_OnCommand(40030, 0) -- Edit: Redo
    return
  end

  table.insert(undoStack, {
    label = "Edit",
    albumData = deepCopyTable(albumData),
    tracks = deepCopyTable(tracks),
    selectedMarker = selectedMarker
  })

  local snap = table.remove(redoStack)
  albumData = snap.albumData
  tracks = snap.tracks
  selectedMarker = snap.selectedMarker
  statusIsWarning = false
  statusMessage = "Redid action."
  reconcileWrittenFlags()
end

-- UTF-8 to Safe ASCII / CD-Text Sanitizer
local UTF8_MAP = {
  ["À"]="A", ["Á"]="A", ["Â"]="A", ["Ã"]="A", ["Ä"]="A", ["Å"]="A", ["Æ"]="AE",
  ["Ç"]="C", ["È"]="E", ["É"]="E", ["Ê"]="E", ["Ë"]="E",
  ["Ì"]="I", ["Í"]="I", ["Î"]="I", ["Ï"]="I", ["Ñ"]="N",
  ["Ò"]="O", ["Ó"]="O", ["Ô"]="O", ["Õ"]="O", ["Ö"]="O", ["Ø"]="O", ["Œ"]="OE",
  ["Ù"]="U", ["Ú"]="U", ["Û"]="U", ["Ü"]="U", ["Ý"]="Y", ["ß"]="ss",
  ["à"]="a", ["á"]="a", ["â"]="a", ["ã"]="a", ["ä"]="a", ["å"]="a", ["æ"]="ae",
  ["ç"]="c", ["è"]="e", ["é"]="e", ["ê"]="e", ["ë"]="e",
  ["ì"]="i", ["í"]="i", ["î"]="i", ["ï"]="i", ["ñ"]="n",
  ["ò"]="o", ["ó"]="o", ["ô"]="o", ["õ"]="o", ["ö"]="o", ["ø"]="o", ["œ"]="oe",
  ["ù"]="u", ["ú"]="u", ["û"]="u", ["ü"]="u", ["ý"]="y", ["ÿ"]="y",
  ["’"]="'", ["‘"]="'", ["“"]='"', ["”"]='"', ["–"]="-", ["—"]="-", ["…"]="...",
  ["|"]="-", ["="]="-"
}

local function sanitizeCDText(str)
  if not str or str == "" then return "" end
  local out = str
  for utfChar, asciiChar in pairs(UTF8_MAP) do
    out = out:gsub(utfChar, asciiChar)
  end
  out = out:gsub("[^\032-\126]", "")
  return out
end

-- Estimate total CD-Text payload size in bytes (including Red Book 18-byte packet overhead)
local function estimateCDTextBytes()
  local textBytes = 0

  local cdTextFields = { "TITLE", "PERFORMER", "SONGWRITER", "COMPOSER", "ARRANGER", "MESSAGE", "IDENTIFICATION", "GENRE" }
  if albumData.enabled then
    for _, k in ipairs(cdTextFields) do
      local v = albumData[k]
      if v and v ~= "" then
        textBytes = textBytes + #v + 1
      end
    end
  end

  for _, t in ipairs(tracks) do
    for _, k in ipairs(cdTextFields) do
      local v = t[k]
      if v and v ~= "" then
        textBytes = textBytes + #v + 1
      end
    end
  end

  local packs = math.ceil(textBytes / 12) + 4
  return packs * 18, textBytes
end

-- Helper: Snap seconds to exact Red Book CD frame (1/75s)
local function snapToCDFrame(seconds)
  local frames = math.floor(seconds * 75 + 0.5)
  return frames / 75.0
end

-- Helper: Convert seconds to Red Book MM:SS:FF (75 fps)
local function formatCDTime(seconds)
  local totalFrames = math.floor(seconds * 75 + 0.5)
  local frames = totalFrames % 75
  local totalSeconds = math.floor(totalFrames / 75)
  local secs = totalSeconds % 60
  local mins = math.floor(totalSeconds / 60)
  return string.format("%02d:%02d:%02d", mins, secs, frames)
end

-- Calculate effective Album (@) marker position
local function getEffectiveAlbumPos()
  local minAlbumPos = (#tracks > 0) and (tracks[#tracks].pos + MIN_TRACK_SECONDS) or MIN_TRACK_SECONDS
  local projectLen = snapToCDFrame(reaper.GetProjectLength(0))
  local basePos = albumData.pos or math.max(minAlbumPos, projectLen)
  return snapToCDFrame(math.max(minAlbumPos, basePos))
end

-- Get position (in seconds) of currently selected marker
local function getSelectedMarkerPos()
  if selectedMarker == "ALBUM" and albumData.enabled then
    return getEffectiveAlbumPos()
  elseif selectedMarker == "INDEX0" then
    return 0.0
  elseif type(selectedMarker) == "number" and tracks[selectedMarker] then
    return tracks[selectedMarker].pos
  elseif #tracks > 0 then
    return tracks[1].pos
  end
  return nil
end

-- Select a marker and move Edit Cursor; if Seek Play is ON, also jump active playback immediately
local function selectMarkerAndLocate(markerKey, pos, labelText)
  selectedMarker = markerKey
  local isPlaying = (reaper.GetPlayState() & 1) ~= 0
  local doSeek = seekPlayEnabled and isPlaying

  reaper.SetEditCurPos(pos, true, doSeek)
  reaper.UpdateTimeline()
  statusIsWarning = false

  if doSeek then
    statusMessage = string.format("Seeked playback to %s [%s]", labelText, formatCDTime(pos))
  else
    statusMessage = string.format("Located Edit Cursor to %s [%s]", labelText, formatCDTime(pos))
  end
end

-- Toggle PLAY / STOP from the selected marker position
local function togglePlayStopFromSelectedMarker()
  local isPlaying = (reaper.GetPlayState() & 1) ~= 0

  if isPlaying then
    reaper.OnStopButton()
    statusIsWarning = false
    statusMessage = "Playback stopped."
    return
  end

  local pos = getSelectedMarkerPos()
  if not pos then
    statusIsWarning = true
    statusMessage = "No marker selected to play from!"
    return
  end

  if selectedMarker == nil and #tracks > 0 then
    selectedMarker = 1
  end

  reaper.SetEditCurPos(pos, true, true)
  reaper.OnPlayButton()

  local labelText
  if selectedMarker == "ALBUM" then
    labelText = "@ ALBUM"
  elseif selectedMarker == "INDEX0" then
    labelText = "! INDEX 0"
  else
    labelText = string.format("#%02d", trackMarkerNumber(selectedMarker))
  end
  statusIsWarning = false
  statusMessage = string.format("Playing from %s [%s]", labelText, formatCDTime(pos))
end

-- Helper: Create a blank track object with defaults from Album
local function newTrackObject(pos, title)
  return {
    pos = pos,
    pregap = 2.0,
    ISRC = "",
    EAN = "",
    TITLE = title or ("Track " .. (#tracks + 1)),
    PERFORMER = albumData.PERFORMER,
    SONGWRITER = albumData.SONGWRITER,
    COMPOSER = albumData.COMPOSER,
    ARRANGER = albumData.ARRANGER,
    MESSAGE = "",
    IDENTIFICATION = "",
    GENRE = "",
    LANGUAGE = albumData.LANGUAGE,
    writtenToTimeline = false -- false until written to timeline
  }
end

-- Helper: Parse existing marker string
local function parseMarkerString(rawName)
  local content = rawName:sub(2)
  local data = {
    ISRC = "", EAN = "", TITLE = "", PERFORMER = "",
    SONGWRITER = "", COMPOSER = "", ARRANGER = "",
    MESSAGE = "", IDENTIFICATION = "", GENRE = "", LANGUAGE = ""
  }
  local firstPipe = content:find("|")
  if not firstPipe then
    data.TITLE = content
    return data
  end
  data.TITLE = content:sub(1, firstPipe - 1)
  for pair in content:sub(firstPipe + 1):gmatch("([^|]+)") do
    local key, val = pair:match("^([^=]+)=(.*)$")
    if key and val then data[key:upper()] = val end
  end
  return data
end

-- Build a lightweight fingerprint of all DDP markers (@, #, !) currently on the timeline
local function getTimelineDDPSnapshot()
  local parts = {}
  local numMarkers = reaper.CountProjectMarkers(0) -- total markers + regions (enumeration count)
  for i = 0, numMarkers - 1 do
    local retval, isrgn, pos, _, name, idxNum = reaper.EnumProjectMarkers(i)
    if retval > 0 and not isrgn then
      local prefix = name:sub(1, 1)
      if prefix == "@" or prefix == "#" or prefix == "!" then
        table.insert(parts, string.format("%d|%.5f|%s", idxNum, pos, name))
      end
    end
  end
  return table.concat(parts, ";")
end

-- ===== Direct timeline helpers (used when deleting from the window) =====
-- All DDP markers (@, #, !) currently on the timeline, sorted by position
local function collectTimelineDDPMarkers()
  local list = {}
  local total = reaper.CountProjectMarkers(0)
  for i = 0, total - 1 do
    local retval, isrgn, pos, rgnend, name, num, color = reaper.EnumProjectMarkers3(0, i)
    if retval > 0 and not isrgn then
      local prefix = name:sub(1, 1)
      if prefix == "@" or prefix == "#" or prefix == "!" then
        table.insert(list, { enumIdx = i, prefix = prefix, pos = pos, rgnend = rgnend, name = name, num = num, color = color })
      end
    end
  end
  local order = { ["!"] = 1, ["#"] = 2, ["@"] = 3 }
  table.sort(list, function(a, b)
    if math.abs(a.pos - b.pos) > 0.0001 then return a.pos < b.pos end
    return order[a.prefix] < order[b.prefix]
  end)
  return list
end

-- Re-apply the numbering scheme on the timeline: all DDP markers numbered 1, 2, 3... in ruler order
-- (track 1's Index 0 "!" at 0:00 = 1, songs follow, the @ album at the end is last)
local function renumberTimelineDDPMarkers()
  local list = collectTimelineDDPMarkers()
  for n, m in ipairs(list) do
    if n ~= m.num then
      reaper.SetProjectMarkerByIndex(0, m.enumIdx, false, m.pos, m.rgnend, n, m.name, m.color)
    end
  end
end

local function deleteTimelineMarkersByEnumIndex(indices, undoLabel)
  isWritingMarkers = true
  reaper.Undo_BeginBlock()
  table.sort(indices, function(a, b) return a > b end)
  for _, idx in ipairs(indices) do
    reaper.DeleteProjectMarkerByIndex(0, idx)
  end
  renumberTimelineDDPMarkers()
  reaper.Undo_EndBlock(undoLabel, -1)
  reaper.UpdateTimeline()
  lastDDPSnapshot = getTimelineDDPSnapshot()
  lastProjectChangeCount = reaper.GetProjectStateChangeCount(0)
  isWritingMarkers = false
end

-- Remove a track's # marker (and the ! marker right before it) from the timeline now
local function removeTrackMarkersFromTimeline(t)
  local list = collectTimelineDDPMarkers()
  local toDelete = {}
  for j, m in ipairs(list) do
    if m.prefix == "#" and math.abs(m.pos - t.pos) < 0.002 then
      table.insert(toDelete, m.enumIdx)
      local prev = list[j - 1]
      if prev and prev.prefix == "!" then table.insert(toDelete, prev.enumIdx) end
      break
    end
  end
  if #toDelete == 0 then return false end
  deleteTimelineMarkersByEnumIndex(toDelete, "Remove DDP track marker")
  return true
end

-- Remove the @ album marker from the timeline now
local function removeAlbumMarkerFromTimeline()
  local toDelete = {}
  for _, m in ipairs(collectTimelineDDPMarkers()) do
    if m.prefix == "@" then table.insert(toDelete, m.enumIdx) end
  end
  if #toDelete == 0 then return false end
  deleteTimelineMarkersByEnumIndex(toDelete, "Remove DDP album marker")
  return true
end

-- After an in-window Undo/Redo: flag items as "on timeline" only if their marker really exists there
reconcileWrittenFlags = function()
  local list = collectTimelineDDPMarkers()
  local hasAlbum = false
  for _, m in ipairs(list) do
    if m.prefix == "@" then hasAlbum = true end
  end
  albumData.written = hasAlbum
  for _, t in ipairs(tracks) do
    if t.writtenToTimeline then
      local found = false
      for _, m in ipairs(list) do
        if m.prefix == "#" and math.abs(m.pos - t.pos) < 0.002 then found = true break end
      end
      t.writtenToTimeline = found
    end
  end
end

-- Load existing DDP markers from project (if any)
local function loadFromProject(isAutoSync)
  if not isAutoSync and (#tracks > 0 or #undoStack > 0) then
    pushUndoState("Reload from Project")
  end

  local prevSelected = selectedMarker
  local rawMarkers = {}
  local hasAlbumMarkerOnTimeline = false
  local numMarkers = reaper.CountProjectMarkers(0) -- total markers + regions (enumeration count)
  
  for i = 0, numMarkers - 1 do
    local retval, isrgn, pos, _, name, _ = reaper.EnumProjectMarkers(i)
    if retval > 0 and not isrgn then
      local prefix = name:sub(1, 1)
      if prefix == "@" then
        hasAlbumMarkerOnTimeline = true
        local parsed = parseMarkerString(name)
        for k, v in pairs(parsed) do albumData[k] = v end
        albumData.pos = snapToCDFrame(pos)
      elseif prefix == "#" or prefix == "!" then
        table.insert(rawMarkers, { prefix = prefix, pos = pos, name = name })
      end
    end
  end

  if hasAlbumMarkerOnTimeline then
    albumData.enabled = true
    albumData.written = true
  else
    albumData.pos = nil
    if isAutoSync then
      -- The @ marker was on the timeline and has been deleted/undone there -> drop it from the window too
      if albumData.written then
        albumData.enabled = false
        albumData.written = false
      end
    else
      -- Manual reload: a project with no DDP markers at all starts with a fresh @ row; otherwise follow the timeline
      albumData.enabled = (#rawMarkers == 0)
      albumData.written = false
    end
  end

  table.sort(rawMarkers, function(a, b) return a.pos < b.pos end)

  -- On (re)load follow the project: pre-gap (!) markers present -> keep writing them, otherwise stay off
  if not isAutoSync then
    local bangCount = 0
    for _, m in ipairs(rawMarkers) do
      if m.prefix == "!" then bangCount = bangCount + 1 end
    end
    writePregapMarkers = (bangCount > 1) -- the first '!' is track 1's mandatory one
  end

  local timelineTracks = {}
  local pendingIndex0Pos = nil
  for _, m in ipairs(rawMarkers) do
    if m.prefix == "!" then
      pendingIndex0Pos = m.pos
    elseif m.prefix == "#" then
      local parsed = parseMarkerString(m.name)
      parsed.pos = m.pos
      parsed.writtenToTimeline = true
      if pendingIndex0Pos and pendingIndex0Pos < m.pos then
        parsed.pregap = math.floor((m.pos - pendingIndex0Pos) * 10 + 0.5) / 10
      else
        parsed.pregap = (#timelineTracks == 0) and MIN_FIRST_PREGAP or 0.0
      end
      pendingIndex0Pos = nil
      table.insert(timelineTracks, parsed)
    end
  end

  if isAutoSync then
    -- Preserve any newly added local draft tracks that haven't been written to timeline yet
    local merged = {}
    for _, t in ipairs(timelineTracks) do
      table.insert(merged, t)
    end
    for _, t in ipairs(tracks) do
      if not t.writtenToTimeline then
        table.insert(merged, t)
      end
    end
    table.sort(merged, function(a, b) return a.pos < b.pos end)
    tracks = merged
  else
    tracks = timelineTracks
  end

  -- Keep selection valid after reload/deletion
  if #tracks == 0 then
    selectedMarker = albumData.enabled and "ALBUM" or nil
  elseif type(prevSelected) == "number" then
    selectedMarker = math.min(prevSelected, #tracks)
  elseif prevSelected == nil then
    selectedMarker = 1
  end

  lastDDPSnapshot = getTimelineDDPSnapshot()
  lastProjectChangeCount = reaper.GetProjectStateChangeCount(0)

  if isAutoSync then
    statusIsWarning = true
    statusMessage = string.format("Timeline updated: Synced %d Track(s) from project.", #timelineTracks)
  else
    statusIsWarning = false
    statusMessage = string.format("Loaded Album (@) + %d Tracks (#) from project.", #tracks)
  end
end

-- Check if REAPER's timeline markers changed externally (e.g. user deleted/moved/undid a marker on the ruler)
local function checkTimelineSync()
  if isWritingMarkers then return end
  local changeCount = reaper.GetProjectStateChangeCount(0)
  if changeCount == lastProjectChangeCount then return end

  lastProjectChangeCount = changeCount
  local currentSnapshot = getTimelineDDPSnapshot()
  if currentSnapshot ~= lastDDPSnapshot then
    loadFromProject(true)
  end
end

-- Build REAPER marker string from table
local function buildMarkerString(prefix, data, keysOrder)
  local titleVal = data.TITLE ~= "" and data.TITLE or "Untitled"
  if autoSanitizeCDText then titleVal = sanitizeCDText(titleVal) end

  local parts = { prefix .. titleVal }
  for _, key in ipairs(keysOrder) do
    local val = data[key]
    if val and val ~= "" then
      if autoSanitizeCDText then val = sanitizeCDText(val) end
      table.insert(parts, key .. "=" .. val)
    end
  end
  return table.concat(parts, "|")
end

-- Validate & Write DDP Markers with Red Book Rule Enforcement
local function writeMarkersToTimeline()
  if #tracks == 0 then
    statusIsWarning = true
    statusMessage = "Error: Add at least 1 track before writing markers!"
    return
  end

  -- Check CD-Text Byte Ceiling
  local estPackBytes, _ = estimateCDTextBytes()
  if estPackBytes > CD_TEXT_HARD_LIMIT then
    statusIsWarning = true
    statusMessage = string.format("CD-Text Overflow (%d / %d bytes)! Shorten titles/credits.", estPackBytes, CD_TEXT_HARD_LIMIT)
    return
  end

  -- Sort tracks chronologically
  table.sort(tracks, function(a, b) return a.pos < b.pos end)

  -- Enforce Track 1 Red Book rules: its pre-gap (!) marker always sits at 0:00 and Index 1 starts at >= 2 s
  tracks[1].pos = snapToCDFrame(tracks[1].pos)
  if tracks[1].pos < MIN_FIRST_PREGAP then
    tracks[1].pos = MIN_FIRST_PREGAP
  end
  tracks[1].pregap = tracks[1].pos

  -- Check minimum 4-second track length between consecutive tracks
  for i = 2, #tracks do
    tracks[i].pos = snapToCDFrame(tracks[i].pos)
    if (tracks[i].pos - tracks[i - 1].pos) < MIN_TRACK_SECONDS then
      statusIsWarning = true
      statusMessage = string.format("Red Book Error: Track %02d is shorter than 4.0 seconds!", i - 1)
      return
    end
  end

  isWritingMarkers = true
  reaper.Undo_BeginBlock()

  -- 1. Delete existing DDP markers (@, #, !) in reverse order
  -- (deleted by enumeration index so other, non-DDP markers that share a number are never touched)
  local numMarkers = reaper.CountProjectMarkers(0)
  for i = numMarkers - 1, 0, -1 do
    local retval, isrgn, _, _, name, _ = reaper.EnumProjectMarkers(i)
    if retval > 0 and not isrgn then
      local prefix = name:sub(1, 1)
      if prefix == "@" or prefix == "#" or prefix == "!" then
        reaper.DeleteProjectMarkerByIndex(0, i)
      end
    end
  end

  -- 2. Insert Tracks (#) and Pre-gap (!) markers
  local trackKeys = {
    "ISRC", "PERFORMER", "SONGWRITER", "COMPOSER", "ARRANGER",
    "MESSAGE", "IDENTIFICATION", "GENRE", "LANGUAGE"
  }
  local warnings = {}
  -- Explicit marker numbers in ruler order: Index 0 (!) of track 1 = 1, then the songs (#) (plus the optional
  -- (!) of tracks 2+), and the Album (@) as the very last marker
  local markerNum = 0
  local function nextNum()
    markerNum = markerNum + 1
    return markerNum
  end

  for idx, t in ipairs(tracks) do
    local index1Pos = snapToCDFrame(t.pos)

    if idx == 1 then
      -- Track 1: mandatory Index 0 / pre-gap (!) marker at the very beginning of the project
      reaper.AddProjectMarker2(0, false, 0.0, 0, "!", nextNum(), 0)
    elseif writePregapMarkers then
      if t.pregap and t.pregap > 0 then
        local pregapPos = snapToCDFrame(index1Pos - t.pregap)
        if pregapPos >= index1Pos then
          pregapPos = index1Pos - (1.0 / 75.0)
        end
        if pregapPos > tracks[idx - 1].pos then
          reaper.AddProjectMarker2(0, false, pregapPos, 0, "!", nextNum(), 0)
        else
          table.insert(warnings, string.format("Trk %02d pre-gap clamped (overlapped Trk %02d)", idx, idx - 1))
        end
      end
    end

    local trkStr = buildMarkerString("#", t, trackKeys)
    reaper.AddProjectMarker2(0, false, index1Pos, 0, trkStr, nextNum(), 0)
    t.writtenToTimeline = true
  end

  -- 3. Insert Album (@) marker at effective end position
  if albumData.enabled then
  local albumPos = getEffectiveAlbumPos()
  albumData.pos = albumPos
  
  local albumKeys = {
    "EAN", "PERFORMER", "SONGWRITER", "COMPOSER", "ARRANGER",
    "MESSAGE", "IDENTIFICATION", "GENRE", "LANGUAGE"
  }
  local albumStr = buildMarkerString("@", albumData, albumKeys)
  reaper.AddProjectMarker2(0, false, albumPos, 0, albumStr, nextNum(), 0)
  albumData.written = true
  else
    albumData.pos = nil
    albumData.written = false
  end

  reaper.Undo_EndBlock("Write DDP Markers", -1)
  reaper.UpdateTimeline()

  -- Update snapshot right after writing so auto-sync knows this state came from us
  lastDDPSnapshot = getTimelineDDPSnapshot()
  lastProjectChangeCount = reaper.GetProjectStateChangeCount(0)
  isWritingMarkers = false

  if #warnings > 0 then
    statusIsWarning = true
    statusMessage = "Written with note: " .. table.concat(warnings, "; ")
  else
    statusIsWarning = false
    statusMessage = string.format("Success: Wrote Red Book compliant %s%d Tracks (#)!",
      albumData.enabled and "Album (@) + " or "", #tracks)
  end
end

-- Auto-populate tracks from selected media items
local function addTracksFromSelectedItems()
  local count = reaper.CountSelectedMediaItems(0)
  if count == 0 then
    statusIsWarning = true
    statusMessage = "No media items selected!"
    return
  end

  pushUndoState("Import from Selected Items")

  for i = 0, count - 1 do
    local item = reaper.GetSelectedMediaItem(0, i)
    local pos = snapToCDFrame(reaper.GetMediaItemInfo_Value(item, "D_POSITION"))
    local isFirstTrack = (#tracks == 0 and i == 0)
    if isFirstTrack and pos < MIN_FIRST_PREGAP then
      pos = MIN_FIRST_PREGAP
    end

    local take = reaper.GetActiveTake(item)
    local itemName = take and reaper.GetTakeName(take) or ("Track " .. (#tracks + 1))
    itemName = itemName:gsub("%.[^%.]+$", "")

    table.insert(tracks, newTrackObject(pos, itemName))
  end
  table.sort(tracks, function(a, b) return a.pos < b.pos end)
  albumData.pos = nil
  if not selectedMarker and #tracks > 0 then selectedMarker = 1 end
  statusIsWarning = false
  statusMessage = string.format("Added %d tracks from selected items.", count)
end

-- Helper: Render Reusable Genre Combo + Input (supports dynamic cell width when inputWidth < 0)
local function renderGenreWidget(idSuffix, currentVal, inputWidth, label)
  local availW = reaper.ImGui_GetContentRegionAvail(ctx)
  local arrowW = 24
  local boxW = (inputWidth < 0) and math.max(40, availW - arrowW - 2) or inputWidth

  reaper.ImGui_SetNextItemWidth(ctx, boxW)
  local changed, newVal = reaper.ImGui_InputText(ctx, "##GenreIn_" .. idSuffix, currentVal)
  if changed then currentVal = newVal end

  reaper.ImGui_SameLine(ctx, 0, 2)
  if reaper.ImGui_BeginCombo(ctx, label .. "##GenreCombo_" .. idSuffix, "", reaper.ImGui_ComboFlags_NoPreview()) then
    for idx, g in ipairs(GENRE_LIST) do
      if idx == 1 then
        reaper.ImGui_SeparatorText(ctx, "Official Red Book CD-Text Codes")
      elseif idx == 30 then
        reaper.ImGui_SeparatorText(ctx, "Extended Subgenres (Custom Text)")
      end
      local isSelected = (currentVal == g)
      if reaper.ImGui_Selectable(ctx, g, isSelected) then
        currentVal = g
      end
      if isSelected then
        reaper.ImGui_SetItemDefaultFocus(ctx)
      end
    end
    reaper.ImGui_EndCombo(ctx)
  end
  return currentVal
end

-- Helper: Render Reusable Language Combo + Input (supports dynamic cell width when inputWidth < 0)
local function renderLanguageWidget(idSuffix, currentVal, inputWidth, label)
  local availW = reaper.ImGui_GetContentRegionAvail(ctx)
  local arrowW = 24
  local boxW = (inputWidth < 0) and math.max(40, availW - arrowW - 2) or inputWidth

  reaper.ImGui_SetNextItemWidth(ctx, boxW)
  local changed, newVal = reaper.ImGui_InputText(ctx, "##LangIn_" .. idSuffix, currentVal)
  if changed then currentVal = newVal end

  reaper.ImGui_SameLine(ctx, 0, 2)
  if reaper.ImGui_BeginCombo(ctx, label .. "##LangCombo_" .. idSuffix, "", reaper.ImGui_ComboFlags_NoPreview()) then
    for _, lang in ipairs(CD_TEXT_LANGUAGES) do
      local isSelected = (currentVal == lang)
      if reaper.ImGui_Selectable(ctx, lang, isSelected) then
        currentVal = lang
      end
      if isSelected then
        reaper.ImGui_SetItemDefaultFocus(ctx)
      end
    end
    reaper.ImGui_EndCombo(ctx)
  end
  return currentVal
end

-- Initialize on startup
loadFromProject(false)
if tbStartupNote then statusMessage = tbStartupNote; statusIsWarning = tbStartupWarn end

-- Main GUI Loop
local function loop()
  -- Automatically detect if user deleted, moved, or edited DDP markers directly on REAPER's timeline
  checkTimelineSync()

  -- The @ row may be gone (removed here or on the timeline): never keep it selected
  if selectedMarker == "ALBUM" and not albumData.enabled then
    selectedMarker = (#tracks > 0) and 1 or nil
  end

  -- Widescreen 1760x700 default size matching full 14-column spread
  reaper.ImGui_SetNextWindowSize(ctx, 1760, 700, reaper.ImGui_Cond_FirstUseEver())
  
  -- Apply slightly rounded corners to all buttons & frames
  reaper.ImGui_PushStyleVar(ctx, reaper.ImGui_StyleVar_FrameRounding(), 5.0)

  local visible, open = reaper.ImGui_Begin(ctx, 'DDP Master Generator by Tormy Van Cool - v1.8', true)

  if visible then
    -- Handle CTRL+Z (Undo) and CTRL+Y / CTRL+SHIFT+Z (Redo) when window is focused and not typing inside a text box
    if reaper.ImGui_IsWindowFocused(ctx, reaper.ImGui_FocusedFlags_RootAndChildWindows()) and not reaper.ImGui_IsAnyItemActive(ctx) then
      local ctrlDown = reaper.ImGui_IsKeyDown(ctx, reaper.ImGui_Mod_Ctrl())
      local shiftDown = reaper.ImGui_IsKeyDown(ctx, reaper.ImGui_Mod_Shift())
      if ctrlDown and reaper.ImGui_IsKeyPressed(ctx, reaper.ImGui_Key_Z(), false) then
        if shiftDown then
          performRedo()
        else
          performUndo()
        end
      elseif ctrlDown and reaper.ImGui_IsKeyPressed(ctx, reaper.ImGui_Key_Y(), false) then
        performRedo()
      end
    end

    -- Draw Custom Background Panel behind all UI widgets
    if bgImg then
      local drawList = reaper.ImGui_GetWindowDrawList(ctx)
      local winX, winY = reaper.ImGui_GetWindowPos(ctx)
      local winW, winH = reaper.ImGui_GetWindowSize(ctx)
      reaper.ImGui_DrawList_AddImage(drawList, bgImg, winX, winY, winX + winW, winY + winH, 0, 0, 1, 1, 0xFFFFFFA0)
    end

    -- Draw Brand Text Block (DDP / Master Generator / by Tormy Van Cool) on top of the background
    drawBrandText()

    -- ALBUM SECTION (@)
    reaper.ImGui_SeparatorText(ctx, "Album Metadata (@ Marker — Also Shown in Table Below)")

    -- Left Group: Album Input Fields
    reaper.ImGui_BeginGroup(ctx)
    local changed
    reaper.ImGui_PushItemWidth(ctx, 230)

    -- Row 1: Album Title, Performer, Songwriter, Composer
    changed, albumData.TITLE = reaper.ImGui_InputText(ctx, "Album Title", albumData.TITLE)
    reaper.ImGui_SameLine(ctx)
    changed, albumData.PERFORMER = reaper.ImGui_InputText(ctx, "Performer ", albumData.PERFORMER)
    reaper.ImGui_SameLine(ctx)
    changed, albumData.SONGWRITER = reaper.ImGui_InputText(ctx, "Songwriter", albumData.SONGWRITER)
    reaper.ImGui_SameLine(ctx)
    changed, albumData.COMPOSER = reaper.ImGui_InputText(ctx, "Composer", albumData.COMPOSER)

    -- Row 2: Arranger, UPC/EAN, Identification, Message
    changed, albumData.ARRANGER = reaper.ImGui_InputText(ctx, "Arranger   ", albumData.ARRANGER)
    reaper.ImGui_SameLine(ctx)
    changed, albumData.EAN = reaper.ImGui_InputText(ctx, "UPC / EAN ", albumData.EAN)
    reaper.ImGui_SameLine(ctx)
    changed, albumData.IDENTIFICATION = reaper.ImGui_InputText(ctx, "Ident. ID ", albumData.IDENTIFICATION)
    reaper.ImGui_SameLine(ctx)
    changed, albumData.MESSAGE = reaper.ImGui_InputText(ctx, "Message ", albumData.MESSAGE)

    -- Row 3: Genre, Language, Sanitize Checkbox
    albumData.GENRE = renderGenreWidget("AlbumHeader", albumData.GENRE, 204, "Genre      ")
    reaper.ImGui_SameLine(ctx)
    albumData.LANGUAGE = renderLanguageWidget("AlbumHeader", albumData.LANGUAGE, 204, "Language  ")
    reaper.ImGui_SameLine(ctx)
    _, autoSanitizeCDText = reaper.ImGui_Checkbox(ctx, "CD-Text ASCII Safe Filter", autoSanitizeCDText)
    reaper.ImGui_SameLine(ctx)
    _, writePregapMarkers = reaper.ImGui_Checkbox(ctx, "Pre-gap (!) for tracks 2+", writePregapMarkers)

    reaper.ImGui_PopItemWidth(ctx)
    reaper.ImGui_EndGroup(ctx)

    -- Right Top Corner: Custom Brand Logo anchored at a fixed 16px margin from the right window edge
    if logoImg then
      local origW, origH = reaper.ImGui_Image_GetSize(logoImg)
      if origW > 0 and origH > 0 then
        local rightMargin = 16
        local targetH = 74
        local targetW = origW * (targetH / origH)
        reaper.ImGui_SameLine(ctx, 0, 16)
        local availW = reaper.ImGui_GetContentRegionAvail(ctx)
        if availW > (targetW + rightMargin) then
          reaper.ImGui_Dummy(ctx, availW - targetW - rightMargin, 1)
          reaper.ImGui_SameLine(ctx, 0, 0)
        end
        reaper.ImGui_Image(ctx, logoImg, targetW, targetH)
      end
    end

    reaper.ImGui_Spacing(ctx)

    -- ACTION BUTTONS
    if reaper.ImGui_Button(ctx, "+ Add Track at Edit Cursor") then
      pushUndoState("Add Track")
      local cursorPos = snapToCDFrame(reaper.GetCursorPosition())
      if #tracks == 0 and cursorPos < MIN_FIRST_PREGAP then
        cursorPos = MIN_FIRST_PREGAP
        statusIsWarning = true
        statusMessage = "Track 01 start enforced at 00:02:00 (Red Book min 2s pre-gap)."
      else
        statusIsWarning = false
        statusMessage = "Added track at " .. formatCDTime(cursorPos)
      end

      table.insert(tracks, newTrackObject(cursorPos))
      table.sort(tracks, function(a, b) return a.pos < b.pos end)
      albumData.pos = nil
      if not selectedMarker then selectedMarker = 1 end
    end

    reaper.ImGui_SameLine(ctx)
    if reaper.ImGui_Button(ctx, "+ Import from Selected Items") then
      addTracksFromSelectedItems()
    end

    reaper.ImGui_SameLine(ctx)
    if reaper.ImGui_Button(ctx, "Set @ End at Edit Cursor") then
      pushUndoState("Set @ End Position")
      albumData.enabled = true
      local cursorPos = snapToCDFrame(reaper.GetCursorPosition())
      local minPos = (#tracks > 0) and (tracks[#tracks].pos + MIN_TRACK_SECONDS) or MIN_TRACK_SECONDS
      if cursorPos < minPos then
        albumData.pos = minPos
        statusIsWarning = true
        statusMessage = "Album (@) end clamped to " .. formatCDTime(minPos) .. " (min 4s after last track)."
      else
        albumData.pos = cursorPos
        statusIsWarning = false
        statusMessage = "Album (@) end marker set to " .. formatCDTime(cursorPos)
      end
    end

    reaper.ImGui_SameLine(ctx)
    if reaper.ImGui_Button(ctx, "Copy Album Metadata to All Tracks") then
      pushUndoState("Copy Album Metadata")
      for _, t in ipairs(tracks) do
        if albumData.PERFORMER ~= "" then t.PERFORMER = albumData.PERFORMER end
        if albumData.SONGWRITER ~= "" then t.SONGWRITER = albumData.SONGWRITER end
        if albumData.COMPOSER ~= "" then t.COMPOSER = albumData.COMPOSER end
        if albumData.ARRANGER ~= "" then t.ARRANGER = albumData.ARRANGER end
        if albumData.IDENTIFICATION ~= "" then t.IDENTIFICATION = albumData.IDENTIFICATION end
        if albumData.GENRE ~= "" then t.GENRE = albumData.GENRE end
        if albumData.LANGUAGE ~= "" then t.LANGUAGE = albumData.LANGUAGE end
      end
      statusIsWarning = false
      statusMessage = "Copied Album credits, ID, Genre & Language to all tracks."
    end

    reaper.ImGui_SameLine(ctx)
    if reaper.ImGui_Button(ctx, "Reload from Project") then
      loadFromProject(false)
    end

    reaper.ImGui_SameLine(ctx)
    if reaper.ImGui_Button(ctx, "Toolbar Setup") then
      statusMessage, statusIsWarning = tbManualSetup()
    end

    -- Undo Button (convenient also via CTRL+Z)
    if #undoStack > 0 then
      reaper.ImGui_SameLine(ctx)
      if reaper.ImGui_Button(ctx, string.format("Undo (%d)", #undoStack)) then
        performUndo()
      end
    end

    reaper.ImGui_Spacing(ctx)

    -- COMPLETE MARKER TABLE (# Tracks + @ Album Marker Row)
    reaper.ImGui_SeparatorText(ctx, "All DDP Markers (! Index 0, # Tracks & @ Album End — Click Any Marker to Locate)")

    -- Dynamic height leaving 54px at bottom for the PLAY/STOP + Seek Play + WRITE button bar + trademark line
    local _, availH = reaper.ImGui_GetContentRegionAvail(ctx)
    local tableHeight = math.max(180, availH - 54)

    local tableFlags = reaper.ImGui_TableFlags_Borders()
                     | reaper.ImGui_TableFlags_RowBg()
                     | reaper.ImGui_TableFlags_ScrollY()
                     | reaper.ImGui_TableFlags_ScrollX()
                     | reaper.ImGui_TableFlags_Resizable()
                     | reaper.ImGui_TableFlags_SizingStretchProp()

    if reaper.ImGui_BeginTable(ctx, "TracksTable", 14, tableFlags, 0, tableHeight) then
      reaper.ImGui_TableSetupScrollFreeze(ctx, 3, 1)

      -- Fixed utility columns + proportional stretch columns so the full window width is always filled cleanly
      reaper.ImGui_TableSetupColumn(ctx, "Marker",         reaper.ImGui_TableColumnFlags_WidthFixed(),   68)
      reaper.ImGui_TableSetupColumn(ctx, "Start (CD)",     reaper.ImGui_TableColumnFlags_WidthFixed(),   74)
      reaper.ImGui_TableSetupColumn(ctx, "Pre-gap",        reaper.ImGui_TableColumnFlags_WidthFixed(),   58)
      reaper.ImGui_TableSetupColumn(ctx, "ISRC",           reaper.ImGui_TableColumnFlags_WidthStretch(), 0.90)
      reaper.ImGui_TableSetupColumn(ctx, "Title",          reaper.ImGui_TableColumnFlags_WidthStretch(), 1.35)
      reaper.ImGui_TableSetupColumn(ctx, "Performer",      reaper.ImGui_TableColumnFlags_WidthStretch(), 1.15)
      reaper.ImGui_TableSetupColumn(ctx, "Songwriter",     reaper.ImGui_TableColumnFlags_WidthStretch(), 1.05)
      reaper.ImGui_TableSetupColumn(ctx, "Composer",       reaper.ImGui_TableColumnFlags_WidthStretch(), 1.05)
      reaper.ImGui_TableSetupColumn(ctx, "Arranger",       reaper.ImGui_TableColumnFlags_WidthStretch(), 1.05)
      reaper.ImGui_TableSetupColumn(ctx, "Message",        reaper.ImGui_TableColumnFlags_WidthStretch(), 1.15)
      reaper.ImGui_TableSetupColumn(ctx, "Identification", reaper.ImGui_TableColumnFlags_WidthStretch(), 0.95)
      reaper.ImGui_TableSetupColumn(ctx, "Genre",          reaper.ImGui_TableColumnFlags_WidthStretch(), 1.15)
      reaper.ImGui_TableSetupColumn(ctx, "Language",       reaper.ImGui_TableColumnFlags_WidthStretch(), 0.90)
      reaper.ImGui_TableSetupColumn(ctx, "Del",            reaper.ImGui_TableColumnFlags_WidthFixed(),   30)
      reaper.ImGui_TableHeadersRow(ctx)

      local trackToRemove = nil

      -- INDEX 0 ROW (!): track 1's mandatory pre-gap marker - always marker 1, always at 0:00
      do
        local isIdx0Selected = (selectedMarker == "INDEX0")
        reaper.ImGui_TableNextRow(ctx)
        reaper.ImGui_TableSetBgColor(ctx, reaper.ImGui_TableBgTarget_RowBg0(), isIdx0Selected and 0x4D3A26FF or 0x3A2E22FF)
        reaper.ImGui_PushID(ctx, "INDEX0_ROW")

        -- 0: Marker (!) - clickable to select & locate to the very beginning
        reaper.ImGui_TableSetColumnIndex(ctx, 0)
        reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Text(), 0xFF9A4DFF)
        local idx0Label = isIdx0Selected and "> !01" or "!01"
        if reaper.ImGui_Selectable(ctx, idx0Label .. "##sel_i0_m", isIdx0Selected) then
          selectMarkerAndLocate("INDEX0", 0.0, "! INDEX 0")
        end

        -- 1: Start (CD) - always 00:00:00
        reaper.ImGui_TableSetColumnIndex(ctx, 1)
        if reaper.ImGui_Selectable(ctx, formatCDTime(0.0) .. "##sel_i0_t", isIdx0Selected) then
          selectMarkerAndLocate("INDEX0", 0.0, "! INDEX 0")
        end
        reaper.ImGui_PopStyleColor(ctx)

        -- 2..3: not applicable
        reaper.ImGui_TableSetColumnIndex(ctx, 2)
        reaper.ImGui_TextDisabled(ctx, "—")
        reaper.ImGui_TableSetColumnIndex(ctx, 3)
        reaper.ImGui_TextDisabled(ctx, "—")

        -- 4: Description
        reaper.ImGui_TableSetColumnIndex(ctx, 4)
        reaper.ImGui_TextDisabled(ctx, "INDEX 0 (pre-gap of Track 01)")

        -- 13: Locked (written automatically with the first track)
        reaper.ImGui_TableSetColumnIndex(ctx, 13)
        reaper.ImGui_TextDisabled(ctx, "•")

        reaper.ImGui_PopID(ctx)
      end

      -- TRACK ROWS (#01 .. #N)
      for i, t in ipairs(tracks) do
        local isSelected = (selectedMarker == i)
        reaper.ImGui_TableNextRow(ctx)
        if isSelected then
          reaper.ImGui_TableSetBgColor(ctx, reaper.ImGui_TableBgTarget_RowBg0(), 0x2E4A36FF)
        end
        reaper.ImGui_PushID(ctx, i)

        -- 0: Marker (#) — Clickable to select marker & locate
        reaper.ImGui_TableSetColumnIndex(ctx, 0)
        local markerLabel = isSelected and string.format("> #%02d", trackMarkerNumber(i)) or string.format("#%02d", trackMarkerNumber(i))
        if reaper.ImGui_Selectable(ctx, markerLabel .. "##sel_m", isSelected) then
          selectMarkerAndLocate(i, t.pos, string.format("#%02d", trackMarkerNumber(i)))
        end

        -- 1: Start (CD) — Also clickable to locate
        reaper.ImGui_TableSetColumnIndex(ctx, 1)
        if reaper.ImGui_Selectable(ctx, formatCDTime(t.pos) .. "##sel_t", isSelected) then
          selectMarkerAndLocate(i, t.pos, string.format("#%02d", trackMarkerNumber(i)))
        end

        -- 2: Pre-gap (!)
        reaper.ImGui_TableSetColumnIndex(ctx, 2)
        reaper.ImGui_SetNextItemWidth(ctx, -1)
        local pgLocked = (i == 1) or not writePregapMarkers
        if i == 1 then t.pregap = t.pos end -- Track 1: its (!) sits at 0:00, so the pre-gap equals its start time
        if pgLocked then reaper.ImGui_BeginDisabled(ctx) end
        local pgChanged, newPregap = reaper.ImGui_InputDouble(ctx, "##pregap", t.pregap, 0, 0, "%.1f")
        if pgLocked then reaper.ImGui_EndDisabled(ctx) end
        if reaper.ImGui_IsItemClicked(ctx) then
          selectMarkerAndLocate(i, t.pos, string.format("#%02d", trackMarkerNumber(i)))
        end
        if pgChanged then
          if i == 1 then
            t.pregap = math.max(MIN_FIRST_PREGAP, newPregap)
            if t.pos < t.pregap then
              t.pos = snapToCDFrame(t.pregap)
            end
          else
            t.pregap = math.max(0.0, newPregap)
          end
        end

        -- 3: ISRC
        reaper.ImGui_TableSetColumnIndex(ctx, 3)
        reaper.ImGui_SetNextItemWidth(ctx, -1)
        _, t.ISRC = reaper.ImGui_InputText(ctx, "##isrc", t.ISRC)
        if reaper.ImGui_IsItemClicked(ctx) then selectMarkerAndLocate(i, t.pos, string.format("#%02d", trackMarkerNumber(i))) end

        -- 4: Track Title
        reaper.ImGui_TableSetColumnIndex(ctx, 4)
        reaper.ImGui_SetNextItemWidth(ctx, -1)
        _, t.TITLE = reaper.ImGui_InputText(ctx, "##title", t.TITLE)
        if reaper.ImGui_IsItemClicked(ctx) then selectMarkerAndLocate(i, t.pos, string.format("#%02d", trackMarkerNumber(i))) end

        -- 5: Performer
        reaper.ImGui_TableSetColumnIndex(ctx, 5)
        reaper.ImGui_SetNextItemWidth(ctx, -1)
        _, t.PERFORMER = reaper.ImGui_InputText(ctx, "##perf", t.PERFORMER)
        if reaper.ImGui_IsItemClicked(ctx) then selectMarkerAndLocate(i, t.pos, string.format("#%02d", trackMarkerNumber(i))) end

        -- 6: Songwriter
        reaper.ImGui_TableSetColumnIndex(ctx, 6)
        reaper.ImGui_SetNextItemWidth(ctx, -1)
        _, t.SONGWRITER = reaper.ImGui_InputText(ctx, "##songw", t.SONGWRITER)
        if reaper.ImGui_IsItemClicked(ctx) then selectMarkerAndLocate(i, t.pos, string.format("#%02d", trackMarkerNumber(i))) end

        -- 7: Composer
        reaper.ImGui_TableSetColumnIndex(ctx, 7)
        reaper.ImGui_SetNextItemWidth(ctx, -1)
        _, t.COMPOSER = reaper.ImGui_InputText(ctx, "##comp", t.COMPOSER)
        if reaper.ImGui_IsItemClicked(ctx) then selectMarkerAndLocate(i, t.pos, string.format("#%02d", trackMarkerNumber(i))) end

        -- 8: Arranger
        reaper.ImGui_TableSetColumnIndex(ctx, 8)
        reaper.ImGui_SetNextItemWidth(ctx, -1)
        _, t.ARRANGER = reaper.ImGui_InputText(ctx, "##arr", t.ARRANGER)
        if reaper.ImGui_IsItemClicked(ctx) then selectMarkerAndLocate(i, t.pos, string.format("#%02d", trackMarkerNumber(i))) end

        -- 9: Message
        reaper.ImGui_TableSetColumnIndex(ctx, 9)
        reaper.ImGui_SetNextItemWidth(ctx, -1)
        _, t.MESSAGE = reaper.ImGui_InputText(ctx, "##msg", t.MESSAGE)
        if reaper.ImGui_IsItemClicked(ctx) then selectMarkerAndLocate(i, t.pos, string.format("#%02d", trackMarkerNumber(i))) end

        -- 10: Identification
        reaper.ImGui_TableSetColumnIndex(ctx, 10)
        reaper.ImGui_SetNextItemWidth(ctx, -1)
        _, t.IDENTIFICATION = reaper.ImGui_InputText(ctx, "##ident", t.IDENTIFICATION)
        if reaper.ImGui_IsItemClicked(ctx) then selectMarkerAndLocate(i, t.pos, string.format("#%02d", trackMarkerNumber(i))) end

        -- 11: Genre (dynamic fill inside column)
        reaper.ImGui_TableSetColumnIndex(ctx, 11)
        t.GENRE = renderGenreWidget("Trk_" .. i, t.GENRE, -1, "")

        -- 12: Language (dynamic fill inside column)
        reaper.ImGui_TableSetColumnIndex(ctx, 12)
        t.LANGUAGE = renderLanguageWidget("Trk_" .. i, t.LANGUAGE, -1, "")

        -- 13: Delete button
        reaper.ImGui_TableSetColumnIndex(ctx, 13)
        if reaper.ImGui_Button(ctx, "X") then
          trackToRemove = i
        end

        reaper.ImGui_PopID(ctx)
      end

      -- DEDICATED ALBUM MARKER ROW (@) AT THE BOTTOM OF THE LIST (hidden when the @ marker is removed)
      if albumData.enabled then
      local isAlbumSelected = (selectedMarker == "ALBUM")
      reaper.ImGui_TableNextRow(ctx)
      reaper.ImGui_TableSetBgColor(ctx, reaper.ImGui_TableBgTarget_RowBg0(), isAlbumSelected and 0x2E4A5EFF or 0x263849FF)
      reaper.ImGui_PushID(ctx, "ALBUM_ROW")

      local effectiveAlbumPos = getEffectiveAlbumPos()

      -- 0: Marker (@) — Clickable to select @ ALBUM & locate
      reaper.ImGui_TableSetColumnIndex(ctx, 0)
      reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Text(), 0x66CCFFFF)
      local albLabel = isAlbumSelected and "> @ ALBUM" or "@ ALBUM"
      if reaper.ImGui_Selectable(ctx, albLabel .. "##sel_alb_m", isAlbumSelected) then
        selectMarkerAndLocate("ALBUM", effectiveAlbumPos, "@ ALBUM")
      end

      -- 1: End Position (CD) — Clickable to locate
      reaper.ImGui_TableSetColumnIndex(ctx, 1)
      if reaper.ImGui_Selectable(ctx, formatCDTime(effectiveAlbumPos) .. "##sel_alb_t", isAlbumSelected) then
        selectMarkerAndLocate("ALBUM", effectiveAlbumPos, "@ ALBUM")
      end
      reaper.ImGui_PopStyleColor(ctx)

      -- 2: Pre-gap (N/A for @)
      reaper.ImGui_TableSetColumnIndex(ctx, 2)
      reaper.ImGui_TextDisabled(ctx, "—")

      -- 3: ISRC (N/A for @)
      reaper.ImGui_TableSetColumnIndex(ctx, 3)
      reaper.ImGui_TextDisabled(ctx, "—")

      -- 4: Album Title
      reaper.ImGui_TableSetColumnIndex(ctx, 4)
      reaper.ImGui_SetNextItemWidth(ctx, -1)
      _, albumData.TITLE = reaper.ImGui_InputText(ctx, "##alb_title", albumData.TITLE)
      if reaper.ImGui_IsItemClicked(ctx) then selectMarkerAndLocate("ALBUM", effectiveAlbumPos, "@ ALBUM") end

      -- 5: Performer
      reaper.ImGui_TableSetColumnIndex(ctx, 5)
      reaper.ImGui_SetNextItemWidth(ctx, -1)
      _, albumData.PERFORMER = reaper.ImGui_InputText(ctx, "##alb_perf", albumData.PERFORMER)
      if reaper.ImGui_IsItemClicked(ctx) then selectMarkerAndLocate("ALBUM", effectiveAlbumPos, "@ ALBUM") end

      -- 6: Songwriter
      reaper.ImGui_TableSetColumnIndex(ctx, 6)
      reaper.ImGui_SetNextItemWidth(ctx, -1)
      _, albumData.SONGWRITER = reaper.ImGui_InputText(ctx, "##alb_songw", albumData.SONGWRITER)
      if reaper.ImGui_IsItemClicked(ctx) then selectMarkerAndLocate("ALBUM", effectiveAlbumPos, "@ ALBUM") end

      -- 7: Composer
      reaper.ImGui_TableSetColumnIndex(ctx, 7)
      reaper.ImGui_SetNextItemWidth(ctx, -1)
      _, albumData.COMPOSER = reaper.ImGui_InputText(ctx, "##alb_comp", albumData.COMPOSER)
      if reaper.ImGui_IsItemClicked(ctx) then selectMarkerAndLocate("ALBUM", effectiveAlbumPos, "@ ALBUM") end

      -- 8: Arranger
      reaper.ImGui_TableSetColumnIndex(ctx, 8)
      reaper.ImGui_SetNextItemWidth(ctx, -1)
      _, albumData.ARRANGER = reaper.ImGui_InputText(ctx, "##alb_arr", albumData.ARRANGER)
      if reaper.ImGui_IsItemClicked(ctx) then selectMarkerAndLocate("ALBUM", effectiveAlbumPos, "@ ALBUM") end

      -- 9: Message
      reaper.ImGui_TableSetColumnIndex(ctx, 9)
      reaper.ImGui_SetNextItemWidth(ctx, -1)
      _, albumData.MESSAGE = reaper.ImGui_InputText(ctx, "##alb_msg", albumData.MESSAGE)
      if reaper.ImGui_IsItemClicked(ctx) then selectMarkerAndLocate("ALBUM", effectiveAlbumPos, "@ ALBUM") end

      -- 10: Identification
      reaper.ImGui_TableSetColumnIndex(ctx, 10)
      reaper.ImGui_SetNextItemWidth(ctx, -1)
      _, albumData.IDENTIFICATION = reaper.ImGui_InputText(ctx, "##alb_ident", albumData.IDENTIFICATION)
      if reaper.ImGui_IsItemClicked(ctx) then selectMarkerAndLocate("ALBUM", effectiveAlbumPos, "@ ALBUM") end

      -- 11: Genre (dynamic fill inside column)
      reaper.ImGui_TableSetColumnIndex(ctx, 11)
      albumData.GENRE = renderGenreWidget("AlbumRow", albumData.GENRE, -1, "")

      -- 12: Language (dynamic fill inside column)
      reaper.ImGui_TableSetColumnIndex(ctx, 12)
      albumData.LANGUAGE = renderLanguageWidget("AlbumRow", albumData.LANGUAGE, -1, "")

      -- 13: Delete the @ marker (applied on the timeline with WRITE; CTRL+Z restores)
      reaper.ImGui_TableSetColumnIndex(ctx, 13)
      if reaper.ImGui_Button(ctx, "X") then
        pushUndoState("Remove @ ALBUM marker")
        local albumRemovedOnTimeline = albumData.written and removeAlbumMarkerFromTimeline()
        albumData.enabled = false
        albumData.written = false
        albumData.pos = nil
        if selectedMarker == "ALBUM" then
          selectedMarker = (#tracks > 0) and #tracks or nil
        end
        statusIsWarning = false
        statusMessage = "Album (@) marker removed" .. (albumRemovedOnTimeline and " from the timeline" or "") .. ". CTRL+Z restores it in the window (then WRITE to put it back)."
      end

      reaper.ImGui_PopID(ctx)
      else
        -- Placeholder row while no @ marker exists: lets the user add it back
        reaper.ImGui_TableNextRow(ctx)
        reaper.ImGui_PushID(ctx, "ALBUM_ROW_OFF")
        reaper.ImGui_TableSetColumnIndex(ctx, 0)
        reaper.ImGui_TextDisabled(ctx, "@ ALBUM")
        reaper.ImGui_TableSetColumnIndex(ctx, 1)
        reaper.ImGui_TextDisabled(ctx, "none")
        reaper.ImGui_TableSetColumnIndex(ctx, 4)
        if reaper.ImGui_Button(ctx, "+ Add @ ALBUM marker") then
          pushUndoState("Add @ ALBUM marker")
          albumData.enabled = true
          albumData.pos = nil
          selectedMarker = "ALBUM"
          statusIsWarning = false
          statusMessage = "Album (@) marker added. Press WRITE to put it on the timeline."
        end
        reaper.ImGui_PopID(ctx)
      end

      if trackToRemove then
        local removedTrack = tracks[trackToRemove]
        local removedTitle = removedTrack.TITLE
        pushUndoState(string.format("Remove #%02d (%s)", trackToRemove, removedTitle))
        local removedOnTimeline = removedTrack.writtenToTimeline and removeTrackMarkersFromTimeline(removedTrack)
        table.remove(tracks, trackToRemove)
        albumData.pos = nil
        if type(selectedMarker) == "number" then
          if #tracks == 0 then
            selectedMarker = "ALBUM"
          elseif selectedMarker > #tracks then
            selectedMarker = #tracks
          end
        end
        statusIsWarning = false
        statusMessage = string.format("Removed track (%s)%s. CTRL+Z restores it in the window (then WRITE to put it back).",
          removedTitle, removedOnTimeline and " and its marker(s) from the timeline" or "")
      end

      reaper.ImGui_EndTable(ctx)
    end

    reaper.ImGui_Spacing(ctx)

    -- PLAY/STOP TOGGLE BUTTON, SEEK PLAY TOGGLE BUTTON, WRITE BUTTON & STATUS BAR
    local isPlaying = (reaper.GetPlayState() & 1) ~= 0
    if isPlaying then
      reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Button(), 0x7A2B2BFF)
      reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_ButtonHovered(), 0x993838FF)
      reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_ButtonActive(), 0x612222FF)
    else
      reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Button(), 0x265C38FF)
      reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_ButtonHovered(), 0x327A4BFF)
      reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_ButtonActive(), 0x1E4A2DFF)
    end
    local transportLabel = isPlaying and "STOP" or "PLAY"
    if reaper.ImGui_Button(ctx, transportLabel, 76, 38) then
      togglePlayStopFromSelectedMarker()
    end
    reaper.ImGui_PopStyleColor(ctx, 3)

    -- Seek Play Toggle Button right next to PLAY/STOP
    reaper.ImGui_SameLine(ctx)
    if seekPlayEnabled then
      reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Button(), 0x2B587AFF)
      reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_ButtonHovered(), 0x38729EFF)
      reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_ButtonActive(), 0x224661FF)
    else
      reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Button(), 0x3A3A3AFF)
      reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_ButtonHovered(), 0x4D4D4DFF)
      reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_ButtonActive(), 0x2E2E2EFF)
    end
    local seekLabel = seekPlayEnabled and "Seek Play: ON" or "Seek Play: OFF"
    if reaper.ImGui_Button(ctx, seekLabel, 114, 38) then
      seekPlayEnabled = not seekPlayEnabled
      statusIsWarning = false
      statusMessage = seekPlayEnabled
        and "Seek Play ON: Clicking a marker while playing jumps playback immediately."
        or  "Seek Play OFF: Clicking a marker moves Edit Cursor without interrupting playback."
    end
    reaper.ImGui_PopStyleColor(ctx, 3)

    -- Write Markers Button
    reaper.ImGui_SameLine(ctx)
    if reaper.ImGui_Button(ctx, "WRITE MARKERS TO TIMELINE", 240, 38) then
      writeMarkersToTimeline()
    end

    reaper.ImGui_SameLine(ctx)
    reaper.ImGui_BeginGroup(ctx)
    local estBytes, rawChars = estimateCDTextBytes()
    local byteText = string.format("CD-Text Size: %d / %d bytes (%d chars)", estBytes, CD_TEXT_HARD_LIMIT, rawChars)
    if estBytes > CD_TEXT_HARD_LIMIT then
      reaper.ImGui_TextColored(ctx, 0xFF4444FF, byteText .. " [OVER LIMIT]")
    elseif estBytes > CD_TEXT_SAFE_LIMIT then
      reaper.ImGui_TextColored(ctx, 0xFFAA00FF, byteText .. " [NEAR LIMIT]")
    else
      reaper.ImGui_TextColored(ctx, 0x66CC66FF, byteText)
    end

    reaper.ImGui_SameLine(ctx)
    reaper.ImGui_Text(ctx, "|")
    reaper.ImGui_SameLine(ctx)

    if statusIsWarning then
      reaper.ImGui_TextColored(ctx, 0xFFAA00FF, statusMessage)
    else
      reaper.ImGui_TextDisabled(ctx, statusMessage)
    end

    -- Second line directly underneath "CD-Text Size:" in the same disabled text color
    reaper.ImGui_TextDisabled(ctx, "DDP® is a registered trademark of Doug Carson & Associates, Inc.")
    reaper.ImGui_EndGroup(ctx)

    reaper.ImGui_End(ctx)
  end

  reaper.ImGui_PopStyleVar(ctx)

  if open then
    reaper.defer(loop)
  end
end

reaper.defer(loop)
