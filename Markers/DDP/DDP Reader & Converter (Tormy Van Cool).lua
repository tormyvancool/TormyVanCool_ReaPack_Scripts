-- DDP Reader & Converter (Tormy Van Cool).lua
-- Standalone ReaImGui DDP Verifier, PQ Sheet (HTML) Generator & WAV/CUE Converter for REAPER
-- Features:
--   1. Full-size Brand Logo (84px height, right-anchored) + Styled Arial Title Block ("DDP / Reader & Converter / by Tormy Van Cool")
--   2. Automatic DDP Audio File Discovery via DDPMS DSI field, RENDER_TARGETS (wildcards resolved), or any .dat/.bin audio stream
--   3. Reads DDPMS, PQDESCR, CDTEXT.BIN and CHECKSUM.MD5 directly from any DDP folder
--   4. Verify MD5 Checksum against CHECKSUM.MD5 using native OS tools (zero external .exe required)
--   5. Print PQ Sheet (HTML) with modern studio styling + embedded Base64 Brand Logo + auto-open in browser
--   6. Convert DDP Audio Stream to:
--        - Cue / Wav (Single 16-bit 44.1kHz PCM WAV + Red Book .cue sheet with CD-Text & ISRC)
--        - Separate Tracks (no pause / Index 01 to next Index 00)
--        - Separate Tracks (with pause / includes pre-gap)

-- Dependency Check: ReaImGui
if not reaper.ImGui_CreateContext then
  local res = reaper.ShowMessageBox(
    "This script requires 'ReaImGui' (ReaScript binding for Dear ImGui).\n\nWould you like to open ReaPack to install it now?",
    "Missing Dependency: ReaImGui",
    4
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

local ctx = reaper.ImGui_CreateContext('DDP Reader & Converter by Tormy Van Cool - v1.7')

-- Safe Visual Asset Loader
local function loadImageSafe(filePath)
  if not filePath or filePath == "" then return nil, nil end
  local f = io.open(filePath, "rb")
  if not f then return nil, nil end
  f:close()
  local ok, img = pcall(reaper.ImGui_CreateImage, filePath)
  if ok and img then
    reaper.ImGui_Attach(ctx, img)
    return img, filePath
  end
  return nil, nil
end

local scriptPath = ({reaper.get_action_context()})[2]:match("^(.*[/\\])") or ""
local bgImg, bgFilePath     = loadImageSafe(scriptPath .. "DDP Reader Assets/Black_BG_Panel_2.png")
if not bgImg then
  bgImg, bgFilePath         = loadImageSafe(scriptPath .. "DDP Marker Editor Assets/Black_BG_Panel_2.png")
end

local logoImg, logoFilePath = loadImageSafe(scriptPath .. "DDP Reader Assets/TVC_logo_emb.png")
if not logoImg then
  logoImg, logoFilePath     = loadImageSafe(scriptPath .. "DDP Marker Editor Assets/TVC_logo_emb.png")
end

-- Custom Arial Fonts (ReaImGui 0.9+ API: ImGui_CreateFont(family, flags) + PushFont(ctx, font, size))
local fontDDP      = nil
local fontSubtitle = nil
local fontAuthor   = nil

if reaper.ImGui_CreateFont then
  local flagsBoldItalic = (reaper.ImGui_FontFlags_Bold and reaper.ImGui_FontFlags_Italic)
    and (reaper.ImGui_FontFlags_Bold() | reaper.ImGui_FontFlags_Italic()) or 0
  local flagsNone = reaper.ImGui_FontFlags_None and reaper.ImGui_FontFlags_None() or 0

  -- Try 2-arg ReaImGui 0.9+ signature first: CreateFont(family, flags)
  local ok1, f1 = pcall(reaper.ImGui_CreateFont, "Arial", flagsBoldItalic)
  if not ok1 then ok1, f1 = pcall(reaper.ImGui_CreateFont, "Arial", 40) end
  if ok1 and f1 then reaper.ImGui_Attach(ctx, f1); fontDDP = f1 end

  local ok2, f2 = pcall(reaper.ImGui_CreateFont, "Arial", flagsBoldItalic)
  if not ok2 then ok2, f2 = pcall(reaper.ImGui_CreateFont, "Arial", 14) end
  if ok2 and f2 then reaper.ImGui_Attach(ctx, f2); fontSubtitle = f2 end

  local ok3, f3 = pcall(reaper.ImGui_CreateFont, "Arial", flagsNone)
  if not ok3 then ok3, f3 = pcall(reaper.ImGui_CreateFont, "Arial", 11) end
  if ok3 and f3 then reaper.ImGui_Attach(ctx, f3); fontAuthor = f3 end
end

local function pushFontSafe(fontObj, pxSize)
  if not fontObj then return false end
  -- ReaImGui 0.9+ takes 3 args: PushFont(ctx, font, size); older takes 2 args: PushFont(ctx, font)
  local ok = pcall(reaper.ImGui_PushFont, ctx, fontObj, pxSize)
  if not ok then
    ok = pcall(reaper.ImGui_PushFont, ctx, fontObj)
  end
  return ok
end

-- Pure Lua Base64 Encoder (embeds logo PNG directly into HTML)
local B64_CHARS = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
local function encodeBase64(data)
  if not data or data == "" then return "" end
  return ((data:gsub('.', function(x)
    local r, b = '', x:byte()
    for i = 8, 1, -1 do r = r .. (b % 2^i - b % 2^(i-1) > 0 and '1' or '0') end
    return r
  end) .. '0000'):gsub('%d%d%d?%d?%d?%d?', function(x)
    if (#x < 6) then return '' end
    local c = 0
    for i = 1, 6 do c = c + (x:sub(i,i) == '1' and 2^(6-i) or 0) end
    return B64_CHARS:sub(c+1, c+1)
  end) .. ({ '', '==', '=' })[#data % 3 + 1])
end

local function getLogoDataURI()
  if not logoFilePath then return nil end
  local f = io.open(logoFilePath, "rb")
  if not f then return nil end
  local bin = f:read("*all")
  f:close()
  if not bin or #bin == 0 then return nil end
  return "data:image/png;base64," .. encodeBase64(bin)
end

-- Cross-platform path helpers
local sep = package.config:sub(1, 1)

local function joinPath(dir, file)
  if not dir or dir == "" then return file end
  if dir:sub(-1) == "/" or dir:sub(-1) == "\\" then
    return dir .. file
  end
  return dir .. sep .. file
end

local function fileExists(path)
  if not path or path == "" then return false end
  local f = io.open(path, "rb")
  if f then f:close() return true end
  return false
end

local function getFileSize(path)
  if not path or path == "" then return 0 end
  local f = io.open(path, "rb")
  if not f then return 0 end
  local sz = f:seek("end") or 0
  f:close()
  return sz
end

local function findFileCaseInsensitive(dir, targetName)
  if not dir or dir == "" or not targetName or targetName == "" then return nil end
  local exact = joinPath(dir, targetName)
  if fileExists(exact) then return exact end

  local i = 0
  while true do
    local fname = reaper.EnumerateFiles(dir, i)
    if not fname then break end
    if fname:lower() == targetName:lower() then
      return joinPath(dir, fname)
    end
    i = i + 1
  end
  return nil
end

-- Parse DDPMS to extract exact filenames (DSI) and stream types
local function parseDDPMS(ddpmsPath)
  local records = {}
  local audioFileName = nil
  local cdTextFileName = nil
  if not ddpmsPath then return records, nil, nil end

  local f = io.open(ddpmsPath, "rb")
  if not f then return records, nil, nil end
  local content = f:read("*all")
  f:close()

  local p = 1
  while p + 127 <= #content do
    local rec = content:sub(p, p + 127)
    local mpv = rec:sub(1, 4)
    if mpv == "VVVM" then
      local dst = rec:sub(5, 6)
      local dsp = rec:sub(7, 12):gsub("%s+", "")
      local dsl = tonumber(rec:sub(13, 21)) or 0
      local dss = tonumber(rec:sub(22, 30)) or 0
      local sub = rec:sub(39, 40):gsub("%s+", "")
      local dsi = rec:sub(41, 57):gsub("%s+$", "")

      if dsi ~= "" then
        records[dsi:upper()] = {
          name = dsi,
          dst = dst,
          dsp = dsp,
          sub = sub,
          startByte = dss,
          lenBytes = dsl
        }
        if dst == "D0" and not audioFileName then
          audioFileName = dsi
        elseif dst == "S0" and dsi:upper() ~= "PQDESCR" and not cdTextFileName then
          cdTextFileName = dsi
        end
      end
    end
    p = p + 128
  end

  return records, audioFileName, cdTextFileName
end

-- Resolve actual DDP Audio Stream file
local function resolveDDPAudioFile(dir, ddpmsAudioName)
  if ddpmsAudioName and ddpmsAudioName ~= "" then
    local p = findFileCaseInsensitive(dir, ddpmsAudioName)
    if p then return p end
  end

  local _, renderTargets = reaper.GetSetProjectInfo_String(0, "RENDER_TARGETS", "", false)
  if renderTargets and renderTargets ~= "" then
    for target in renderTargets:gmatch("([^;]+)") do
      local baseName = target:match("([^/\\]+)$")
      if baseName and baseName ~= "" then
        local stem = baseName:gsub("%.[^%.]+$", "")
        for _, candName in ipairs({ baseName, stem .. ".dat", stem .. ".bin", stem }) do
          local p = findFileCaseInsensitive(dir, candName)
          if p then
            local low = candName:lower()
            if low ~= "pqdescr" and low ~= "ddpms" and low ~= "ddpid" and low ~= "checksum.md5" and low ~= "cdtext.bin" then
              return p
            end
          end
        end
      end
    end
  end

  local std = findFileCaseInsensitive(dir, "IMAGE.DAT") or findFileCaseInsensitive(dir, "IMAGE.BIN")
  if std then return std end

  local bestPath = nil
  local bestSize = 0
  local idx = 0
  while true do
    local fname = reaper.EnumerateFiles(dir, idx)
    if not fname then break end
    local low = fname:lower()
    if low ~= "pqdescr" and low ~= "ddpms" and low ~= "ddpid"
       and low ~= "checksum.md5" and low ~= "cdtext.bin"
       and not low:match("%.html$") and not low:match("%.cue$") and not low:match("%.wav$") then
      local full = joinPath(dir, fname)
      local sz = getFileSize(full)
      if sz > bestSize then
        bestSize = sz
        bestPath = full
      end
    end
    idx = idx + 1
  end

  return bestPath
end

local function isValidDDPFolder(dir)
  if not dir or dir == "" then return false end
  local pqPath = findFileCaseInsensitive(dir, "PQDESCR")
  if not pqPath then return false end
  local ddpmsPath = findFileCaseInsensitive(dir, "DDPMS")
  local _, ddpmsAudio = parseDDPMS(ddpmsPath)
  local audioPath = resolveDDPAudioFile(dir, ddpmsAudio)
  return audioPath ~= nil
end

-- Query REAPER's Render Settings, Project Path & Global Default Render Path
local function detectReaperDDPFolder()
  local candidates = {}

  local _, renderTarget = reaper.GetSetProjectInfo_String(0, "RENDER_TARGETS", "", false)
  if renderTarget and renderTarget ~= "" then
    for target in renderTarget:gmatch("([^;]+)") do
      local cleanTarget = target:gsub("[/\\]+$", "")
      table.insert(candidates, cleanTarget)
      local parentDir = cleanTarget:match("^(.*)[/\\][^/\\]+$")
      if parentDir then
        table.insert(candidates, parentDir)
      end
    end
  end

  local _, projRenderPath = reaper.GetSetProjectInfo_String(0, "RENDER_FILE", "", false)
  local projDir = reaper.GetProjectPath()
  if projDir and projDir ~= "" then
    local projRoot = projDir:match("^(.*)[/\\][^/\\]+$") or projDir
    if projRenderPath and projRenderPath ~= "" then
      if projRenderPath:match("^[/\\]") or projRenderPath:match("^%a:[/\\]") then
        table.insert(candidates, projRenderPath)
      else
        table.insert(candidates, joinPath(projRoot, projRenderPath))
        table.insert(candidates, joinPath(projDir, projRenderPath))
      end
    end
    table.insert(candidates, projRoot)
    table.insert(candidates, projDir)
  end

  local okIni, defRenderPath = reaper.get_config_var_string("defrenderpath")
  if okIni and defRenderPath and defRenderPath ~= "" then
    table.insert(candidates, defRenderPath)
  end

  local bestFallbackDir = ""
  for _, dir in ipairs(candidates) do
    if dir and dir ~= "" then
      if bestFallbackDir == "" then
        bestFallbackDir = dir
      end
      if isValidDDPFolder(dir) then
        return dir, true
      end
      local subIdx = 0
      while true do
        local subName = reaper.EnumerateSubdirectories(dir, subIdx)
        if not subName then break end
        local subFull = joinPath(dir, subName)
        if isValidDDPFolder(subFull) then
          return subFull, true
        end
        subIdx = subIdx + 1
      end
    end
  end

  return bestFallbackDir, false
end

-- State
local ddpFolder = ""
local ddpData = nil
local includeExtendedCDText = false
local logLines = {}

local function appendLog(msg)
  table.insert(logLines, msg)
end

local function clearLog()
  logLines = {}
end

local function sanitizeFilename(name)
  local clean = name:gsub('[\\/:*?"<>|]', "_")
  clean = clean:gsub("^%s+", ""):gsub("%s+$", "")
  return (clean ~= "") and clean or "Untitled"
end

-- CD Frame Time Helpers (75 fps Red Book)
local function mmssffToFrames(mmssff)
  local m = tonumber(mmssff:sub(1, 2)) or 0
  local s = tonumber(mmssff:sub(3, 4)) or 0
  local f = tonumber(mmssff:sub(5, 6)) or 0
  return (m * 60 + s) * 75 + f
end

local function framesToMMSSFF(totalFrames)
  totalFrames = math.max(0, math.floor(totalFrames + 0.5))
  local f = totalFrames % 75
  local totalSec = math.floor(totalFrames / 75)
  local s = totalSec % 60
  local m = math.floor(totalSec / 60)
  return string.format("%02d:%02d:%02d", m, s, f)
end

-- Parse CDTEXT.BIN (Sony Red Book R-W 18-byte packs)
local function parseCDTextBin(binPath)
  local info = {
    album = {
      TITLE = "", PERFORMER = "", SONGWRITER = "", COMPOSER = "",
      ARRANGER = "", MESSAGE = "", IDENTIFICATION = "", GENRE = "", LANGUAGE = ""
    },
    tracks = {}
  }
  if not binPath then return info end

  local f = io.open(binPath, "rb")
  if not f then return info end
  local raw = f:read("*all")
  f:close()

  -- Official Sony Red Book Genre Codes (Pack 0x87 first 2 bytes)
  local RED_BOOK_GENRES = {
    [0x0000] = "Not Used",
    [0x0001] = "Not Defined",
    [0x0002] = "Adult Contemporary",
    [0x0003] = "Alternative Rock",
    [0x0004] = "Childrens Music",
    [0x0005] = "Classical",
    [0x0006] = "Contemporary Christian",
    [0x0007] = "Country",
    [0x0008] = "Dance",
    [0x0009] = "Easy Listening",
    [0x000A] = "Erotic",
    [0x000B] = "Folk",
    [0x000C] = "Gospel",
    [0x000D] = "Hip Hop",
    [0x000E] = "Jazz",
    [0x000F] = "Latin",
    [0x0010] = "Musical",
    [0x0011] = "New Age",
    [0x0012] = "Opera",
    [0x0013] = "Operetta",
    [0x0014] = "Pop Music",
    [0x0015] = "RAP",
    [0x0016] = "Reggae",
    [0x0017] = "Rock Music",
    [0x0018] = "Rhythm & Blues",
    [0x0019] = "Sound Effects",
    [0x001A] = "Sound Track",
    [0x001B] = "Spoken Word",
    [0x001C] = "World Music"
  }

  -- Official Sony CD-Text Language Codes (Pack 0x8F)
  local RED_BOOK_LANGUAGES = {
    [0x00] = "Unknown",
    [0x08] = "German",
    [0x09] = "English",
    [0x0A] = "Spanish",
    [0x0F] = "French",
    [0x15] = "Italian",
    [0x1D] = "Dutch",
    [0x21] = "Portuguese",
    [0x26] = "Swedish",
    [0x1E] = "Norwegian",
    [0x07] = "Danish",
    [0x27] = "Finnish",
    [0x56] = "Russian",
    [0x5B] = "Polish",
    [0x5E] = "Czech",
    [0x5A] = "Hungarian",
    [0x70] = "Greek",
    [0x62] = "Turkish",
    [0x69] = "Japanese",
    [0x65] = "Korean",
    [0x75] = "Chinese"
  }

  local packTypeMap = {
    [0x80] = "TITLE",
    [0x81] = "PERFORMER",
    [0x82] = "SONGWRITER",
    [0x83] = "COMPOSER",
    [0x84] = "ARRANGER",
    [0x85] = "MESSAGE",
    [0x86] = "IDENTIFICATION",
    [0x87] = "GENRE"
  }

  local buffers = {}
  local trackIdxMap = {}
  local genreRawBytes = {}

  local pos = 1
  while pos + 17 <= #raw do
    local id1 = raw:byte(pos)
    local id2 = raw:byte(pos + 1)
    local id4 = raw:byte(pos + 3)

    local block = math.floor((id4 % 128) / 16)
    local field = packTypeMap[id1]

    if id1 == 0x8F and block == 0 then
      -- Size Information Block: when id2 == 2, byte 4 of payload (pos + 8) holds the Language Code for Block 0
      if (id2 % 128) == 2 then
        local langCode = raw:byte(pos + 8)
        if langCode and RED_BOOK_LANGUAGES[langCode] and langCode ~= 0x00 then
          info.album.LANGUAGE = RED_BOOK_LANGUAGES[langCode]
        end
      end
    elseif id1 == 0x87 and block == 0 then
      -- Genre Pack: collect raw payload bytes for Album genre
      for b = 0, 11 do
        table.insert(genreRawBytes, raw:byte(pos + 4 + b))
      end
    elseif field and block == 0 then
      local trk = id2 % 128
      if not buffers[field] then
        buffers[field] = ""
        trackIdxMap[field] = trk
      end

      for b = 0, 11 do
        local byteVal = raw:byte(pos + 4 + b)
        if byteVal == 0 then
          local curTrk = trackIdxMap[field]
          local textStr = buffers[field]
          if curTrk == 0 then
            info.album[field] = textStr
          else
            info.tracks[curTrk] = info.tracks[curTrk] or {}
            info.tracks[curTrk][field] = textStr
          end
          buffers[field] = ""
          trackIdxMap[field] = curTrk + 1
        elseif byteVal >= 32 and byteVal <= 126 then
          buffers[field] = buffers[field] .. string.char(byteVal)
        end
      end
    end
    pos = pos + 18
  end

  -- Decode Pack 0x87 cleanly for Album (2-byte numeric code + optional custom text) without bleeding into Track 1
  if #genreRawBytes >= 2 then
    local hi = genreRawBytes[1]
    local lo = genreRawBytes[2]
    local customText = ""
    for gIdx = 3, #genreRawBytes do
      local bv = genreRawBytes[gIdx]
      if bv == 0 then break end
      if bv >= 32 and bv <= 126 then
        customText = customText .. string.char(bv)
      end
    end

    local code = (hi * 256) + lo
    if customText ~= "" then
      info.album.GENRE = customText
    elseif RED_BOOK_GENRES[code] and code > 0x0001 then
      info.album.GENRE = RED_BOOK_GENRES[code]
    end
  end

  return info
end


-- Parse DDP Folder
local function loadDDPFolder(dir)
  clearLog()
  ddpData = nil

  local ddpmsPath = findFileCaseInsensitive(dir, "DDPMS")
  local pqPath    = findFileCaseInsensitive(dir, "PQDESCR")
  local subFiles, ddpmsAudioName, ddpmsCDTextName = parseDDPMS(ddpmsPath)

  local imgPath   = resolveDDPAudioFile(dir, ddpmsAudioName)
  local cdtxtPath = (ddpmsCDTextName and findFileCaseInsensitive(dir, ddpmsCDTextName))
                 or findFileCaseInsensitive(dir, "CDTEXT.BIN")
  local md5Path   = findFileCaseInsensitive(dir, "CHECKSUM.MD5")

  if not pqPath or not imgPath then
    appendLog("ERROR: Selected folder does not contain valid DDP files (PQDESCR or DDP audio stream missing).")
    return
  end

  local f = io.open(pqPath, "rb")
  if not f then
    appendLog("ERROR: Cannot open PQDESCR.")
    return
  end
  local pqRaw = f:read("*all")
  f:close()

  local entries = {}
  local upcEan = ""
  local leadOutFrames = 0

  local cleaned = pqRaw:gsub("\r", ""):gsub("\n", "")
  local idx = 1
  while idx + 63 <= #cleaned do
    local rec = cleaned:sub(idx, idx + 63)
    local trkStr = rec:sub(5, 6)
    local idxStr = rec:sub(7, 8)
    local timeStr = rec:sub(11, 16)
    local isrcStr = rec:sub(21, 32):gsub("%s+", "") -- col 21..32 = full 12-char ISRC (e.g. BECD8260008)
    local upcStr  = rec:sub(33, 45):gsub("%s+", "")

    if trkStr == "00" then
      -- Lead-in record: extract UPC/EAN if present, never treat as an audio track
      if upcStr ~= "" then upcEan = upcStr end
    elseif trkStr == "AA" then
      leadOutFrames = mmssffToFrames(timeStr)
      if upcEan == "" and upcStr ~= "" then upcEan = upcStr end
    else
      local trkNum = tonumber(trkStr)
      if trkNum and trkNum >= 1 then
        table.insert(entries, {
          trk = trkNum,
          trkStr = trkStr,
          idx = idxStr,
          timeStr = timeStr,
          frames = mmssffToFrames(timeStr),
          isrc = isrcStr
        })
      end
    end
    idx = idx + 64
  end

  local cdText = parseCDTextBin(cdtxtPath)

  local tracksMap = {}
  local trackList = {}

  for _, e in ipairs(entries) do
    if not tracksMap[e.trk] then
      local ctTrk = cdText.tracks[e.trk] or {}
      tracksMap[e.trk] = {
        trk = e.trk,
        trkStr = e.trkStr,
        index0Frames = nil,
        index1Frames = nil,
        isrc = "",
        TITLE = ctTrk.TITLE or ("Track " .. e.trk),
        PERFORMER = ctTrk.PERFORMER or cdText.album.PERFORMER or "",
        SONGWRITER = ctTrk.SONGWRITER or "",
        COMPOSER = ctTrk.COMPOSER or "",
        ARRANGER = ctTrk.ARRANGER or "",
        MESSAGE = ctTrk.MESSAGE or "",
        IDENTIFICATION = ctTrk.IDENTIFICATION or "",
        GENRE = ctTrk.GENRE or "",
        LANGUAGE = ctTrk.LANGUAGE or cdText.album.LANGUAGE or ""
      }
      table.insert(trackList, tracksMap[e.trk])
    end

    local tObj = tracksMap[e.trk]
    if e.idx == "00" then
      tObj.index0Frames = e.frames
    elseif e.idx == "01" then
      tObj.index1Frames = e.frames
    end
    if e.isrc ~= "" then
      tObj.isrc = e.isrc
    end
  end

  table.sort(trackList, function(a, b) return a.trk < b.trk end)

  for i, t in ipairs(trackList) do
    local startF = t.index1Frames or t.index0Frames or 0
    local endF = leadOutFrames
    if i < #trackList then
      local nextT = trackList[i + 1]
      endF = nextT.index0Frames or nextT.index1Frames or leadOutFrames
    end
    t.durationFrames = math.max(0, endF - startF)
  end

  local audioFileShortName = imgPath:match("([^/\\]+)$") or "IMAGE.DAT"

  ddpData = {
    folder = dir,
    imagePath = imgPath,
    imageFileName = audioFileShortName,
    cdTextPath = cdtxtPath,
    md5Path = md5Path,
    pqPath = pqPath,
    ddpmsPath = ddpmsPath,
    subFiles = subFiles,
    album = cdText.album,
    upcEan = upcEan,
    leadOutFrames = leadOutFrames,
    totalFrames = leadOutFrames,
    entries = entries,
    tracks = trackList
  }

  appendLog("Loaded DDP Package: " .. dir)
  appendLog("Audio Stream Detected: " .. audioFileShortName)
  appendLog(string.format("Disc Title: %s | Performer: %s | UPC/EAN: %s",
    (ddpData.album.TITLE ~= "" and ddpData.album.TITLE or "Untitled"),
    (ddpData.album.PERFORMER ~= "" and ddpData.album.PERFORMER or "N/A"),
    (ddpData.upcEan ~= "" and ddpData.upcEan or "N/A")))
  appendLog(string.format("Tracks detected: %d | Total CD Time: %s | CD-Text: %s",
    #trackList, framesToMMSSFF(leadOutFrames), cdtxtPath and "Found" or "Not present"))
end


-- Native OS MD5 Computation
local function computeFileMD5(filePath)
  local osName = reaper.GetOS()
  local cmd
  if osName:match("Win") then
    cmd = string.format('certutil -hashfile "%s" MD5', filePath)
  elseif osName:match("OSX") or osName:match("macOS") then
    cmd = string.format('md5 -q "%s"', filePath)
  else
    cmd = string.format('md5sum "%s"', filePath)
  end

  local out = reaper.ExecProcess(cmd, 15000)
  if not out then return nil end

  for line in out:gmatch("[^\r\n]+") do
    local clean = line:gsub("%s+", "")
    if #clean == 32 and clean:match("^[0-9a-fA-F]+$") then
      return clean:lower()
    end
    local hashPrefix = line:match("^([0-9a-fA-F]{32})%s+")
    if hashPrefix then
      return hashPrefix:lower()
    end
  end
  return nil
end

-- Button 1: Verify MD5 Checksum
local function verifyMD5Checksums()
  if not ddpData then
    appendLog("Please select a DDP folder first.")
    return
  end
  clearLog()
  appendLog("=== MD5 CHECKSUM VERIFICATION ===")

  if not ddpData.md5Path then
    appendLog("WARNING: CHECKSUM.MD5 not found in DDP folder. Computing standalone hashes:")
    local checkList = { "DDPID", "DDPMS", "PQDESCR", ddpData.imageFileName, "CDTEXT.BIN" }
    for _, fname in ipairs(checkList) do
      local fpath = findFileCaseInsensitive(ddpData.folder, fname)
      if fpath then
        local actual = computeFileMD5(fpath)
        appendLog(string.format("  %-18s -> %s", fname, actual or "ERROR"))
      end
    end
    return
  end

  local f = io.open(ddpData.md5Path, "r")
  if not f then
    appendLog("ERROR: Could not read CHECKSUM.MD5.")
    return
  end
  local md5Content = f:read("*all")
  f:close()

  local totalChecked = 0
  local allOk = true

  for line in md5Content:gmatch("[^\r\n]+") do
    local expectedHash, relFile = line:match("^([0-9a-fA-F]+)%s+%*?(.+)$")
    if expectedHash and relFile then
      expectedHash = expectedHash:lower()
      relFile = relFile:gsub("^%s+", ""):gsub("%s+$", "")
      local targetPath = findFileCaseInsensitive(ddpData.folder, relFile)
      totalChecked = totalChecked + 1

      if not targetPath then
        allOk = false
        appendLog(string.format("[MISSING] %-18s (Expected: %s)", relFile, expectedHash))
      else
        local actualHash = computeFileMD5(targetPath)
        if actualHash == expectedHash then
          appendLog(string.format("[OK]      %-18s (%s)", relFile, actualHash))
        else
          allOk = false
          appendLog(string.format("[FAIL]    %-18s Expected: %s | Actual: %s", relFile, expectedHash, tostring(actualHash)))
        end
      end
    end
  end

  appendLog("--------------------------------------------------")
  if totalChecked == 0 then
    appendLog("No valid MD5 entries parsed in CHECKSUM.MD5.")
  elseif allOk then
    appendLog(string.format("VERIFICATION PASSED: All %d DDP files match their MD5 checksums!", totalChecked))
  else
    appendLog("VERIFICATION FAILED: One or more DDP files are corrupted or missing!")
  end
end

-- HTML Escape Helper
local function htmlEscape(str)
  if not str then return "" end
  return tostring(str)
    :gsub("&", "&amp;")
    :gsub("<", "&lt;")
    :gsub(">", "&gt;")
    :gsub('"', "&quot;")
end

-- Button 2: Print PQ Sheet (HTML) — Studio Pro Styling + Embedded Brand Logo
local function generateAndOpenPQHTML()
  if not ddpData then
    appendLog("Please select a DDP folder first.")
    return
  end

  local discTitle = (ddpData.album.TITLE ~= "" and ddpData.album.TITLE) or "Untitled"
  local discPerf  = (ddpData.album.PERFORMER ~= "" and ddpData.album.PERFORMER) or "—"
  local upcEan    = (ddpData.upcEan ~= "" and ddpData.upcEan) or "—"
  local generatedDate = os.date("%Y-%m-%d %H:%M")

  local logoURI = getLogoDataURI()
  local logoHtmlBlock = ""
  if logoURI then
    logoHtmlBlock = string.format([[
      <div class="brand-box">
        <img src="%s" alt="Tormy Van Cool Logo" />
        <div class="brand-caption">Mastered &amp; Verified with Tormy Van Cool DDP Suite</div>
      </div>]], logoURI)
  else
    logoHtmlBlock = [[
      <div class="brand-box">
        <div class="brand-text">TORMY VAN COOL</div>
        <div class="brand-caption">DDP Reader &amp; Master Verification</div>
      </div>]]
  end

  local rowsHtml = {}
  for _, t in ipairs(ddpData.tracks) do
    local hasPreGap = (t.index0Frames ~= nil and t.index1Frames ~= nil and t.index0Frames ~= t.index1Frames)
    if hasPreGap then
      table.insert(rowsHtml, string.format([[
      <tr class="pregap-row">
        <td class="mono trk-num">%s</td>
        <td class="mono idx-badge idx-00">00</td>
        <td class="mono">%s</td>
        <td class="mono muted">—</td>
        <td class="mono muted">PRE-GAP</td>
        <td class="muted italic">Pause / Pre-gap Index 00</td>
      </tr>]], t.trkStr, framesToMMSSFF(t.index0Frames)))

      local extraInfo = ""
      if includeExtendedCDText then
        local details = {}
        if t.PERFORMER ~= "" and t.PERFORMER ~= ddpData.album.PERFORMER then table.insert(details, "<strong>Performer:</strong> " .. htmlEscape(t.PERFORMER)) end
        if t.COMPOSER ~= "" then table.insert(details, "<strong>Composer:</strong> " .. htmlEscape(t.COMPOSER)) end
        if t.SONGWRITER ~= "" then table.insert(details, "<strong>Songwriter:</strong> " .. htmlEscape(t.SONGWRITER)) end
        if t.ARRANGER ~= "" then table.insert(details, "<strong>Arranger:</strong> " .. htmlEscape(t.ARRANGER)) end
        if t.GENRE ~= "" then table.insert(details, "<strong>Genre:</strong> " .. htmlEscape(t.GENRE)) end
        if #details > 0 then
          extraInfo = "<div class='sub-credits'>" .. table.concat(details, " &bull; ") .. "</div>"
        end
      end

      table.insert(rowsHtml, string.format([[
      <tr class="track-row">
        <td class="mono trk-num"></td>
        <td class="mono idx-badge idx-01">01</td>
        <td class="mono">%s</td>
        <td class="mono bold">%s</td>
        <td class="mono isrc-cell">%s</td>
        <td class="title-cell">%s%s</td>
      </tr>]],
        framesToMMSSFF(t.index1Frames),
        framesToMMSSFF(t.durationFrames),
        htmlEscape(t.isrc ~= "" and t.isrc or "—"),
        htmlEscape(t.TITLE),
        extraInfo
      ))
    else
      local startF = t.index1Frames or t.index0Frames or 0
      local extraInfo = ""
      if includeExtendedCDText then
        local details = {}
        if t.PERFORMER ~= "" and t.PERFORMER ~= ddpData.album.PERFORMER then table.insert(details, "<strong>Performer:</strong> " .. htmlEscape(t.PERFORMER)) end
        if t.COMPOSER ~= "" then table.insert(details, "<strong>Composer:</strong> " .. htmlEscape(t.COMPOSER)) end
        if t.SONGWRITER ~= "" then table.insert(details, "<strong>Songwriter:</strong> " .. htmlEscape(t.SONGWRITER)) end
        if t.ARRANGER ~= "" then table.insert(details, "<strong>Arranger:</strong> " .. htmlEscape(t.ARRANGER)) end
        if t.GENRE ~= "" then table.insert(details, "<strong>Genre:</strong> " .. htmlEscape(t.GENRE)) end
        if #details > 0 then
          extraInfo = "<div class='sub-credits'>" .. table.concat(details, " &bull; ") .. "</div>"
        end
      end

      table.insert(rowsHtml, string.format([[
      <tr class="track-row">
        <td class="mono trk-num">%s</td>
        <td class="mono idx-badge idx-01">01</td>
        <td class="mono">%s</td>
        <td class="mono bold">%s</td>
        <td class="mono isrc-cell">%s</td>
        <td class="title-cell">%s%s</td>
      </tr>]],
        t.trkStr,
        framesToMMSSFF(startF),
        framesToMMSSFF(t.durationFrames),
        htmlEscape(t.isrc ~= "" and t.isrc or "—"),
        htmlEscape(t.TITLE),
        extraInfo
      ))
    end
  end

  local albumExtraHtml = ""
  if includeExtendedCDText then
    local aFields = {
      { "Songwriter", ddpData.album.SONGWRITER },
      { "Composer",   ddpData.album.COMPOSER },
      { "Arranger",   ddpData.album.ARRANGER },
      { "Genre",      ddpData.album.GENRE },
      { "Message",    ddpData.album.MESSAGE }
    }
    for _, pair in ipairs(aFields) do
      if pair[2] and pair[2] ~= "" then
        albumExtraHtml = albumExtraHtml .. string.format(
          "<div class='meta-item'><span class='meta-lbl'>%s</span><span class='meta-val'>%s</span></div>\n",
          pair[1], htmlEscape(pair[2]))
      end
    end
  end

  local html = string.format([[<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="UTF-8">
<title>Red Book PQ Sheet — %s</title>
<style>
  :root {
    --accent: #ff4c0f;
    --accent-blue: #08a0ff;
    --dark: #141820;
    --panel: #1c222d;
    --border: #dfe4ec;
    --text: #1a202c;
    --muted: #64748b;
  }
  * { box-sizing: border-box; }
  body {
    font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, Arial, sans-serif;
    color: var(--text);
    background-color: #f1f5f9;
    margin: 0;
    padding: 32px 20px;
    font-size: 14px;
    line-height: 1.45;
  }
  .sheet {
    max-width: 960px;
    margin: 0 auto;
    background: #ffffff;
    border-radius: 10px;
    box-shadow: 0 10px 30px rgba(15, 23, 42, 0.10);
    overflow: hidden;
    border: 1px solid #e2e8f0;
  }
  .header-banner {
    background: linear-gradient(135deg, #11151c 0%%, #1e2634 100%%);
    color: #ffffff;
    padding: 26px 34px;
    display: flex;
    justify-content: space-between;
    align-items: center;
    border-bottom: 4px solid var(--accent);
  }
  .header-title-block h1 {
    margin: 0;
    font-size: 28px;
    font-weight: 800;
    letter-spacing: 0.5px;
    text-transform: uppercase;
  }
  .header-title-block .subtitle {
    margin-top: 4px;
    font-size: 13px;
    color: #94a3b8;
    letter-spacing: 0.4px;
  }
  .header-title-block .badge {
    display: inline-block;
    background: rgba(255, 76, 15, 0.18);
    color: #ff7847;
    border: 1px solid rgba(255, 76, 15, 0.45);
    padding: 2px 9px;
    border-radius: 4px;
    font-size: 11px;
    font-weight: 700;
    margin-right: 8px;
    text-transform: uppercase;
  }
  .brand-box {
    text-align: right;
  }
  .brand-box img {
    max-height: 76px;
    width: auto;
    display: block;
    margin-left: auto;
  }
  .brand-text {
    font-size: 18px;
    font-weight: 800;
    color: var(--accent-blue);
  }
  .brand-caption {
    margin-top: 5px;
    font-size: 10.5px;
    color: #94a3b8;
  }
  .meta-grid {
    display: grid;
    grid-template-columns: repeat(auto-fit, minmax(210px, 1fr));
    gap: 14px 24px;
    padding: 22px 34px;
    background: #f8fafc;
    border-bottom: 1px solid var(--border);
  }
  .meta-item {
    display: flex;
    flex-direction: column;
  }
  .meta-lbl {
    font-size: 11px;
    font-weight: 700;
    text-transform: uppercase;
    letter-spacing: 0.6px;
    color: var(--muted);
    margin-bottom: 2px;
  }
  .meta-val {
    font-size: 15px;
    font-weight: 600;
    color: #0f172a;
  }
  .table-wrap {
    padding: 24px 34px 12px 34px;
  }
  table.pq {
    width: 100%%;
    border-collapse: collapse;
  }
  table.pq th {
    text-align: left;
    font-size: 11.5px;
    font-weight: 700;
    text-transform: uppercase;
    letter-spacing: 0.6px;
    color: #475569;
    padding: 10px 12px;
    background: #f1f5f9;
    border-top: 1px solid var(--border);
    border-bottom: 2px solid #cbd5e1;
  }
  table.pq td {
    padding: 9px 12px;
    border-bottom: 1px solid #eef2f6;
    vertical-align: middle;
  }
  table.pq tr.track-row:hover {
    background-color: #f8fafc;
  }
  table.pq tr.pregap-row {
    background-color: #fafafa;
    font-size: 12.5px;
  }
  .mono {
    font-family: "SFMono-Regular", Consolas, "Liberation Mono", Menlo, monospace;
  }
  .trk-num {
    font-weight: 700;
    color: #0f172a;
    width: 48px;
  }
  .idx-badge {
    font-size: 12px;
    font-weight: 700;
    width: 54px;
  }
  .idx-01 { color: #0284c7; }
  .idx-00 { color: #94a3b8; }
  .bold { font-weight: 600; }
  .muted { color: #94a3b8; }
  .italic { font-style: italic; }
  .isrc-cell {
    color: #334155;
    font-size: 13px;
  }
  .title-cell {
    font-weight: 600;
    color: #0f172a;
  }
  .sub-credits {
    margin-top: 3px;
    font-size: 11.5px;
    font-weight: 400;
    color: #64748b;
  }
  table.pq tr.total-row td {
    border-top: 2px solid #1e293b;
    border-bottom: none;
    background: #f8fafc;
    padding: 13px 12px;
    font-weight: 700;
    font-size: 14.5px;
    color: #0f172a;
  }
  .footer-bar {
    padding: 16px 34px 22px 34px;
    display: flex;
    justify-content: space-between;
    align-items: center;
    font-size: 11.5px;
    color: #64748b;
    border-top: 1px solid #eef2f6;
  }
  .print-btn {
    background: var(--accent);
    color: #ffffff;
    border: none;
    padding: 7px 14px;
    border-radius: 5px;
    font-size: 12px;
    font-weight: 600;
    cursor: pointer;
  }
  .print-btn:hover { background: #e03e06; }
  @media print {
    body { background: #ffffff; padding: 0; }
    .sheet { box-shadow: none; border: none; max-width: 100%%; }
    .print-btn { display: none; }
    .header-banner { -webkit-print-color-adjust: exact; print-color-adjust: exact; }
  }
</style>
</head>
<body>
  <div class="sheet">
    <div class="header-banner">
      <div class="header-title-block">
        <h1>PQ Listing</h1>
        <div class="subtitle"><span class="badge">Red Book CD-DA</span> Master Verification &amp; Track Timing Sheet</div>
      </div>
      %s
    </div>

    <div class="meta-grid">
      <div class="meta-item"><span class="meta-lbl">Disc Title</span><span class="meta-val">%s</span></div>
      <div class="meta-item"><span class="meta-lbl">Disc Performer</span><span class="meta-val">%s</span></div>
      <div class="meta-item"><span class="meta-lbl">UPC / EAN</span><span class="meta-val mono">%s</span></div>
      <div class="meta-item"><span class="meta-lbl">Total Tracks</span><span class="meta-val mono">%02d</span></div>
      %s
    </div>

    <div class="table-wrap">
      <table class="pq">
        <thead>
          <tr>
            <th>Trk</th>
            <th>Idx</th>
            <th>Start</th>
            <th>Duration</th>
            <th>ISRC</th>
            <th>Title</th>
          </tr>
        </thead>
        <tbody>
%s
          <tr class="total-row">
            <td colspan="2">Total Disc Time (Lead-Out):</td>
            <td class="mono">%s</td>
            <td colspan="3" class="muted" style="font-weight:400; font-size:12px;">75 fps Red Book CD Frames &bull; Stream: %s</td>
          </tr>
        </tbody>
      </table>
    </div>

    <div class="footer-bar">
      <div>Generated on %s &bull; DDP&reg; is a registered trademark of Doug Carson &amp; Associates, Inc.</div>
      <button class="print-btn" onclick="window.print()">Print / Save as PDF</button>
    </div>
  </div>
</body>
</html>
]],
    htmlEscape(discTitle),
    logoHtmlBlock,
    htmlEscape(discTitle),
    htmlEscape(discPerf),
    htmlEscape(upcEan),
    #ddpData.tracks,
    albumExtraHtml,
    table.concat(rowsHtml, "\n"),
    framesToMMSSFF(ddpData.leadOutFrames),
    htmlEscape(ddpData.imageFileName),
    generatedDate
  )

  local htmlPath = joinPath(ddpData.folder, "PQ_Listing.html")
  local outF = io.open(htmlPath, "wb")
  if not outF then
    appendLog("ERROR: Cannot write PQ_Listing.html to " .. htmlPath)
    return
  end
  outF:write(html)
  outF:close()

  appendLog("Generated Styled PQ Sheet HTML: " .. htmlPath)
  if reaper.CF_ShellExecute then
    reaper.CF_ShellExecute(htmlPath)
  else
    local osName = reaper.GetOS()
    if osName:match("Win") then
      os.execute(string.format('start "" "%s"', htmlPath))
    elseif osName:match("OSX") or osName:match("macOS") then
      os.execute(string.format('open "%s"', htmlPath))
    else
      os.execute(string.format('xdg-open "%s" &', htmlPath))
    end
  end
end

-- WAV Header Builder (44-byte RIFF PCM 16-bit Stereo 44100 Hz)
local function makeWavHeader(pcmDataBytes)
  local numChannels = 2
  local sampleRate = 44100
  local bitsPerSample = 16
  local byteRate = sampleRate * numChannels * (bitsPerSample / 8)
  local blockAlign = numChannels * (bitsPerSample / 8)
  local chunkSize = 36 + pcmDataBytes

  return "RIFF"
    .. string.pack("<I4", chunkSize)
    .. "WAVE"
    .. "fmt "
    .. string.pack("<I4I2I2I4I4I2I2", 16, 1, numChannels, sampleRate, byteRate, blockAlign, bitsPerSample)
    .. "data"
    .. string.pack("<I4", pcmDataBytes)
end

-- Copy PCM slice from DDP audio stream into a new WAV file
local function writeWavSlice(imgFile, startByteOffset, numBytes, outWavPath)
  local outF = io.open(outWavPath, "wb")
  if not outF then return false end

  outF:write(makeWavHeader(numBytes))
  imgFile:seek("set", startByteOffset)

  local chunkSize = 1024 * 1024
  local remaining = numBytes
  while remaining > 0 do
    local toRead = math.min(chunkSize, remaining)
    local buf = imgFile:read(toRead)
    if not buf or #buf == 0 then break end
    outF:write(buf)
    remaining = remaining - #buf
  end

  outF:close()
  return true
end

-- Convert Button 1: Cue / Wav
local function convertToCueWav()
  if not ddpData then
    appendLog("Please select a DDP folder first.")
    return
  end

  local imgFile = io.open(ddpData.imagePath, "rb")
  if not imgFile then
    appendLog("ERROR: Cannot open DDP audio file: " .. tostring(ddpData.imageFileName))
    return
  end
  local totalImgBytes = imgFile:seek("end")

  local baseName = sanitizeFilename((ddpData.album.TITLE ~= "" and ddpData.album.TITLE) or "DDP_Image")
  local wavName = baseName .. ".wav"
  local cueName = baseName .. ".cue"
  local wavPath = joinPath(ddpData.folder, wavName)
  local cuePath = joinPath(ddpData.folder, cueName)

  appendLog("Converting " .. ddpData.imageFileName .. " to " .. wavName .. " ...")
  local ok = writeWavSlice(imgFile, 0, totalImgBytes, wavPath)
  imgFile:close()

  if not ok then
    appendLog("ERROR: Failed writing " .. wavPath)
    return
  end

  local cueLines = {}
  -- Standard CUE tags
  if ddpData.upcEan ~= "" then
    table.insert(cueLines, "CATALOG " .. ddpData.upcEan)
  end
  if ddpData.album.TITLE ~= "" then
    table.insert(cueLines, string.format('TITLE "%s"', ddpData.album.TITLE))
  end
  if ddpData.album.PERFORMER ~= "" then
    table.insert(cueLines, string.format('PERFORMER "%s"', ddpData.album.PERFORMER))
  end
  if ddpData.album.SONGWRITER ~= "" then
    table.insert(cueLines, string.format('SONGWRITER "%s"', ddpData.album.SONGWRITER))
  end

  -- Extended CD-Text & Lead-Out tags as standard CUE REM comments (ignored by CD burners, preserved 100% for REAPER)
  local extAlbumKeys = { "COMPOSER", "ARRANGER", "MESSAGE", "IDENTIFICATION", "GENRE", "LANGUAGE" }
  for _, k in ipairs(extAlbumKeys) do
    local val = ddpData.album[k]
    if val and val ~= "" then
      table.insert(cueLines, string.format('REM %s "%s"', k, val))
    end
  end
  if ddpData.totalFrames and ddpData.totalFrames > 0 then
    table.insert(cueLines, "REM LEADOUT " .. framesToMMSSFF(ddpData.totalFrames))
  end

  table.insert(cueLines, string.format('FILE "%s" WAVE', wavName))

  local extTrackKeys = { "COMPOSER", "ARRANGER", "MESSAGE", "IDENTIFICATION", "GENRE", "LANGUAGE" }
  for _, t in ipairs(ddpData.tracks) do
    table.insert(cueLines, string.format("  TRACK %02d AUDIO", t.trk))
    if t.TITLE ~= "" then
      table.insert(cueLines, string.format('    TITLE "%s"', t.TITLE))
    end
    if t.PERFORMER ~= "" then
      table.insert(cueLines, string.format('    PERFORMER "%s"', t.PERFORMER))
    end
    if t.SONGWRITER ~= "" then
      table.insert(cueLines, string.format('    SONGWRITER "%s"', t.SONGWRITER))
    end
    for _, k in ipairs(extTrackKeys) do
      local val = t[k]
      if val and val ~= "" then
        table.insert(cueLines, string.format('    REM %s "%s"', k, val))
      end
    end
    if t.isrc ~= "" then
      table.insert(cueLines, "    ISRC " .. t.isrc)
    end
    if t.index0Frames ~= nil and t.index1Frames ~= nil and t.index0Frames < t.index1Frames then
      table.insert(cueLines, "    INDEX 00 " .. framesToMMSSFF(t.index0Frames))
    end
    if t.index1Frames ~= nil then
      table.insert(cueLines, "    INDEX 01 " .. framesToMMSSFF(t.index1Frames))
    end
  end

  local cueF = io.open(cuePath, "wb")
  if cueF then
    cueF:write(table.concat(cueLines, "\r\n") .. "\r\n")
    cueF:close()
  end

  lastCueCheckTime = 0
  appendLog("Process completed: Created " .. wavName .. " and " .. cueName)
end


-- Convert Button 2 & 3: Separate Tracks (no pause / with pause)
local function convertToSeparateTracks(includePause)
  if not ddpData then
    appendLog("Please select a DDP folder first.")
    return
  end

  local imgFile = io.open(ddpData.imagePath, "rb")
  if not imgFile then
    appendLog("ERROR: Cannot open DDP audio file: " .. tostring(ddpData.imageFileName))
    return
  end
  local totalImgBytes = imgFile:seek("end")
  local bytesPerFrame = 2352

  local subDirName = includePause and "Tracks_With_Pause" or "Tracks_No_Pause"
  local outDir = joinPath(ddpData.folder, subDirName)
  reaper.RecursiveCreateDirectory(outDir, 0)

  appendLog(string.format("Extracting %d separate WAV tracks from %s (%s)...",
    #ddpData.tracks, ddpData.imageFileName, includePause and "with pause" or "no pause"))

  for i, t in ipairs(ddpData.tracks) do
    local startFrame
    if includePause then
      startFrame = t.index0Frames or t.index1Frames or 0
    else
      startFrame = t.index1Frames or t.index0Frames or 0
    end

    local endFrame = ddpData.leadOutFrames
    if i < #ddpData.tracks then
      local nextT = ddpData.tracks[i + 1]
      endFrame = nextT.index0Frames or nextT.index1Frames or ddpData.leadOutFrames
    end

    local startByte = math.min(totalImgBytes, startFrame * bytesPerFrame)
    local endByte   = math.min(totalImgBytes, endFrame * bytesPerFrame)
    local sliceBytes = math.max(0, endByte - startByte)

    local safeTitle = sanitizeFilename(t.TITLE)
    local outFileName = string.format("%02d - %s.wav", t.trk, safeTitle)
    local outPath = joinPath(outDir, outFileName)

    writeWavSlice(imgFile, startByte, sliceBytes, outPath)
    appendLog(string.format("  Exported: %s (%s)", outFileName, framesToMMSSFF(endFrame - startFrame)))
  end

  imgFile:close()
  appendLog("Process completed: All tracks saved to " .. outDir)
end

-- Auto-detect DDP Folder on Startup
do
  local detectedPath, foundDDP = detectReaperDDPFolder()
  ddpFolder = detectedPath or ""
  if foundDDP then
    loadDDPFolder(ddpFolder)
  elseif ddpFolder ~= "" then
    appendLog("Default render path detected: " .. ddpFolder)
    appendLog("No DDP files found directly there yet. Click 'Select DDP Folder...' to pick a DDP subfolder.")
  else
    appendLog("Ready. Click 'Select DDP Folder...' to choose your DDP folder.")
  end
end


local cachedCuePath = nil
local lastCueCheckTime = 0

-- Cerca un file .cue nella cartella DDP attiva (controlla ogni 0.5s per non pesare sulla CPU)
local function findCueFileInFolder(folder)
  if not folder or folder == "" then return nil end
  local now = reaper.time_precise()
  if (now - lastCueCheckTime) < 0.5 then
    return cachedCuePath
  end
  lastCueCheckTime = now

  local sep = package.config:sub(1, 1)
  local cleanDir = folder:gsub("[/\\]+$", "")
  local i = 0
  while true do
    local fname = reaper.EnumerateFiles(cleanDir, i)
    if not fname then break end
    if fname:lower():match("%.cue$") then
      cachedCuePath = cleanDir .. sep .. fname
      return cachedCuePath
    end
    i = i + 1
  end
  cachedCuePath = nil
  return nil
end

-- Converte "MM:SS:FF" (75 fps) in secondi esatti
local function cueTimeToSeconds(mmssff)
  local m, s, f = mmssff:match("^(%d+):(%d+):(%d+)$")
  if not m then return 0.0 end
  return (tonumber(m) * 60.0) + tonumber(s) + (tonumber(f) / 75.0)
end

-- Legge il .cue e inserisce i marcatori RedBook (!, #, @) nella timeline di REAPER
local cachedCuePath = nil
local lastCueCheckTime = 0

local function findCueFileInFolder(folder)
  if not folder or folder == "" then return nil end
  local now = reaper.time_precise()
  if (now - lastCueCheckTime) < 0.5 then
    return cachedCuePath
  end
  lastCueCheckTime = now

  local sep = package.config:sub(1, 1)
  local cleanDir = folder:gsub("[/\\]+$", "")
  local i = 0
  while true do
    local fname = reaper.EnumerateFiles(cleanDir, i)
    if not fname then break end
    if fname:lower():match("%.cue$") then
      cachedCuePath = cleanDir .. sep .. fname
      return cachedCuePath
    end
    i = i + 1
  end
  cachedCuePath = nil
  return nil
end

local function mmssffToFrames(mmssff)
  local m, s, f = mmssff:match("^(%d+):(%d+):(%d+)$")
  if not m then return nil end
  return (tonumber(m) * 60 * 75) + (tonumber(s) * 75) + tonumber(f)
end

local function convertCueToMarkers(cuePath)
  local f = io.open(cuePath, "r")
  if not f then
    appendLog("ERROR: Cannot open CUE file: " .. tostring(cuePath))
    return
  end

  local albumMeta = {
    TITLE = "Untitled Album", PERFORMER = "", SONGWRITER = "",
    COMPOSER = "", ARRANGER = "", MESSAGE = "",
    IDENTIFICATION = "", EAN = "", GENRE = "", LANGUAGE = ""
  }
  local leadoutFrames = nil
  local parsedTracks = {}
  local curTrack = nil

  local function unquote(s)
    return (s:gsub('^"(.*)"$', "%1"))
  end

  for rawLine in f:lines() do
    local line = rawLine:match("^%s*(.-)%s*$")

    if line:match("^CATALOG%s+") then
      albumMeta.EAN = unquote(line:match("^CATALOG%s+(.+)$"))
    elseif line:match("^REM%s+LEADOUT%s+") then
      leadoutFrames = mmssffToFrames(line:match("^REM%s+LEADOUT%s+(%S+)"))
    elseif line:match("^REM%s+([A-Z_]+)%s+") then
      local rKey, rVal = line:match("^REM%s+([A-Z_]+)%s+(.+)$")
      rVal = unquote(rVal)
      if curTrack then
        curTrack[rKey] = rVal
      else
        albumMeta[rKey] = rVal
      end
    elseif line:match("^TRACK%s+(%d+)%s+AUDIO") then
      if curTrack then table.insert(parsedTracks, curTrack) end
      local num = tonumber(line:match("^TRACK%s+(%d+)"))
      curTrack = {
        num = num, TITLE = "Track " .. num, PERFORMER = "", SONGWRITER = "",
        COMPOSER = "", ARRANGER = "", MESSAGE = "",
        IDENTIFICATION = "", GENRE = "", LANGUAGE = "",
        ISRC = "", index0Frames = nil, index1Frames = nil
      }
    elseif line:match("^TITLE%s+") then
      local val = unquote(line:match("^TITLE%s+(.+)$"))
      if curTrack then curTrack.TITLE = val else albumMeta.TITLE = val end
    elseif line:match("^PERFORMER%s+") then
      local val = unquote(line:match("^PERFORMER%s+(.+)$"))
      if curTrack then curTrack.PERFORMER = val else albumMeta.PERFORMER = val end
    elseif line:match("^SONGWRITER%s+") then
      local val = unquote(line:match("^SONGWRITER%s+(.+)$"))
      if curTrack then curTrack.SONGWRITER = val else albumMeta.SONGWRITER = val end
    elseif line:match("^ISRC%s+") and curTrack then
      curTrack.ISRC = unquote(line:match("^ISRC%s+(.+)$"))
    elseif line:match("^INDEX%s+00%s+") and curTrack then
      curTrack.index0Frames = mmssffToFrames(line:match("^INDEX%s+00%s+(%S+)"))
    elseif line:match("^INDEX%s+01%s+") and curTrack then
      curTrack.index1Frames = mmssffToFrames(line:match("^INDEX%s+01%s+(%S+)"))
    end
  end
  if curTrack then table.insert(parsedTracks, curTrack) end
  f:close()

  if #parsedTracks == 0 then
    appendLog("ERROR: No AUDIO tracks found inside CUE sheet.")
    return
  end

  reaper.Undo_BeginBlock()

  -- Remove any existing DDP markers (@, #, !) by enumeration index
  local total = reaper.CountProjectMarkers(0)
  for i = total - 1, 0, -1 do
    local rv, isrgn, _, _, name = reaper.EnumProjectMarkers(i)
    if rv > 0 and not isrgn then
      local p = name:sub(1, 1)
      if p == "@" or p == "#" or p == "!" then
        reaper.DeleteProjectMarkerByIndex(0, i)
      end
    end
  end

  local mNum = 0
  local function nextNum()
    mNum = mNum + 1
    return mNum
  end

  local trackKeys = {
    "ISRC", "PERFORMER", "SONGWRITER", "COMPOSER", "ARRANGER",
    "MESSAGE", "IDENTIFICATION", "GENRE", "LANGUAGE"
  }

  for idx, t in ipairs(parsedTracks) do
    local idx1Frames = t.index1Frames or 150 -- default 00:02:00
    local idx1Pos = idx1Frames / 75.0
    
    if (not t.LANGUAGE or t.LANGUAGE == "") and albumMeta.LANGUAGE and albumMeta.LANGUAGE ~= "" then
      t.LANGUAGE = albumMeta.LANGUAGE
    end

    if idx == 1 then
      -- Track 1 Index 0 (!) always at 00:00:00 (Marker 1)
      local idx0Frames = t.index0Frames or 0
      reaper.AddProjectMarker2(0, false, idx0Frames / 75.0, 0, "!", nextNum(), 0)
    else
      -- Tracks 2+: write '!' ONLY if INDEX 00 exists AND has at least 1 full frame gap before INDEX 01 AND sits strictly after previous track
      local prevIdx1Frames = parsedTracks[idx - 1].index1Frames or 0
      if t.index0Frames ~= nil and (t.index0Frames < idx1Frames) and (t.index0Frames > prevIdx1Frames) then
        reaper.AddProjectMarker2(0, false, t.index0Frames / 75.0, 0, "!", nextNum(), 0)
      end
    end

    local parts = { "#" .. (t.TITLE ~= "" and t.TITLE or ("Track " .. idx)) }
    for _, k in ipairs(trackKeys) do
      if t[k] and t[k] ~= "" then
        table.insert(parts, k .. "=" .. t[k])
      end
    end
    reaper.AddProjectMarker2(0, false, idx1Pos, 0, table.concat(parts, "|"), nextNum(), 0)
  end

  -- Album (@) marker at Lead-Out (from REM LEADOUT, or ddpData.totalFrames, or last track + 4s)
  local lastIdx1Frames = parsedTracks[#parsedTracks].index1Frames or 0
  local endFrames = leadoutFrames or (ddpData and ddpData.totalFrames) or (lastIdx1Frames + 300)
  if endFrames < (lastIdx1Frames + 300) then
    endFrames = lastIdx1Frames + 300
  end

  local albumKeys = {
    "EAN", "PERFORMER", "SONGWRITER", "COMPOSER", "ARRANGER",
    "MESSAGE", "IDENTIFICATION", "GENRE", "LANGUAGE"
  }
  local albParts = { "@" .. (albumMeta.TITLE ~= "" and albumMeta.TITLE or "Untitled Album") }
  for _, k in ipairs(albumKeys) do
    if albumMeta[k] and albumMeta[k] ~= "" then
      table.insert(albParts, k .. "=" .. albumMeta[k])
    end
  end
  reaper.AddProjectMarker2(0, false, endFrames / 75.0, 0, table.concat(albParts, "|"), nextNum(), 0)

  reaper.Undo_EndBlock("Convert CUE to DDP Markers", -1)
  reaper.UpdateTimeline()

  appendLog(string.format("Process completed: Converted %s -> %d markers (1..%d) on timeline.",
    cuePath:match("[^/\\]+$"), mNum, mNum))
end



-- Main GUI Loop
local function loop()
  reaper.ImGui_SetNextWindowSize(ctx, 1100, 660, reaper.ImGui_Cond_FirstUseEver())
  reaper.ImGui_PushStyleVar(ctx, reaper.ImGui_StyleVar_FrameRounding(), 5.0)

  local visible, open = reaper.ImGui_Begin(ctx, 'DDP Reader & Converter by Tormy Van Cool - v1.7', true)

  if visible then
    if bgImg then
      local drawList = reaper.ImGui_GetWindowDrawList(ctx)
      local wx, wy = reaper.ImGui_GetWindowPos(ctx)
      local ww, wh = reaper.ImGui_GetWindowSize(ctx)
      reaper.ImGui_DrawList_AddImage(drawList, bgImg, wx, wy, wx + ww, wy + wh, 0, 0, 1, 1, 0xFFFFFFA0)
    end

    -- TOP HEADER: Left Controls + Styled "DDP / Reader & Converter / by Tormy Van Cool" + Right-Anchored Logo
    reaper.ImGui_SeparatorText(ctx, "DDP Source Folder (Auto-Detected from REAPER Render Path)")

    -- Group 1: Folder Bar
    reaper.ImGui_BeginGroup(ctx)
    if reaper.ImGui_Button(ctx, "Select DDP Folder...", 155, 28) then
      local ok, folder = reaper.JS_Dialog_BrowseForFolder("Select DDP Folder", ddpFolder)
      if ok == 1 and folder ~= "" then
        ddpFolder = folder
        loadDDPFolder(ddpFolder)
      end
    end

    reaper.ImGui_SameLine(ctx)
    reaper.ImGui_SetNextItemWidth(ctx, 410)
    local folderChanged, newFolder = reaper.ImGui_InputText(ctx, "##ddpFolder", ddpFolder)
    if folderChanged then
      ddpFolder = newFolder
    end

    reaper.ImGui_SameLine(ctx)
    if reaper.ImGui_Button(ctx, "Load", 56, 28) and ddpFolder ~= "" then
      loadDDPFolder(ddpFolder)
    end

    reaper.ImGui_SameLine(ctx)
    if reaper.ImGui_Button(ctx, "Auto-Detect", 92, 28) then
      local detPath, found = detectReaperDDPFolder()
      if detPath and detPath ~= "" then
        ddpFolder = detPath
        if found then
          loadDDPFolder(ddpFolder)
        else
          clearLog()
          appendLog("Render path found: " .. ddpFolder .. " (No DDP files inside yet).")
        end
      else
        clearLog()
        appendLog("No render path configured in current REAPER project or global preferences.")
      end
    end

    if ddpData and ddpData.imageFileName then
      reaper.ImGui_TextColored(ctx, 0x66CCFFFF, "Active DDP Audio Stream: " .. ddpData.imageFileName)
    else
      reaper.ImGui_TextDisabled(ctx, "Active DDP Audio Stream: None")
    end
    reaper.ImGui_EndGroup(ctx)

    -- Group 2: Brand Title Block ("DDP" Bold Italic 30pt rgb(255,76,15), "Reader & Converter" Bold Italic 10pt rgb(8,160,255), "by Tormy Van Cool" Regular 7pt rgb(255,255,255))
    reaper.ImGui_SameLine(ctx, 0, 72)
    reaper.ImGui_BeginGroup(ctx)
    local pushed1 = pushFontSafe(fontDDP, 40)
    reaper.ImGui_TextColored(ctx, 0xFF4C0FFF, "DDP")
    if pushed1 then reaper.ImGui_PopFont(ctx) end

    -- Indented Subtitle + Author right beneath "DDP"
    reaper.ImGui_Indent(ctx, 25)
    local pushed2 = pushFontSafe(fontSubtitle, 14)
    reaper.ImGui_TextColored(ctx, 0x08A0FFFF, "Reader & Converter")
    if pushed2 then reaper.ImGui_PopFont(ctx) end

    local pushed3 = pushFontSafe(fontAuthor, 11)
    reaper.ImGui_TextColored(ctx, 0xFFFFFFFF, "by Tormy Van Cool")
    if pushed3 then reaper.ImGui_PopFont(ctx) end
    reaper.ImGui_Unindent(ctx, 22)
    reaper.ImGui_EndGroup(ctx)

    -- Group 3: Right-Anchored Brand Logo (84px height, 20px margin)
    if logoImg then
      reaper.ImGui_SameLine(ctx, 0, 16)
      local availW = reaper.ImGui_GetContentRegionAvail(ctx)
      local origW, origH = reaper.ImGui_Image_GetSize(logoImg)
      local targetH = 84
      local targetW = origW * (targetH / origH)
      if availW > targetW + 20 then
        reaper.ImGui_Dummy(ctx, availW - targetW - 20, 1)
        reaper.ImGui_SameLine(ctx, 0, 0)
      end
      reaper.ImGui_Image(ctx, logoImg, targetW, targetH)
    end

    reaper.ImGui_Spacing(ctx)

    -- SECTION 1: DDP Verify MD5 Checksum / Print PQ Sheet
    reaper.ImGui_SeparatorText(ctx, "DDP Verify MD5 Checksum / Print PQ Sheet")

    if reaper.ImGui_Button(ctx, "Verify MD5", 170, 32) then
      verifyMD5Checksums()
    end

    reaper.ImGui_SameLine(ctx, 0, 14)
    if reaper.ImGui_Button(ctx, "Print PQ Sheet (HTML)", 190, 32) then
      generateAndOpenPQHTML()
    end

    reaper.ImGui_SameLine(ctx, 0, 18)
    _, includeExtendedCDText = reaper.ImGui_Checkbox(ctx, "Include Extended CD-Text Credits in PQ Sheet", includeExtendedCDText)

    reaper.ImGui_Spacing(ctx)

    -- SECTION 2: Convert DDP Files To
    reaper.ImGui_SeparatorText(ctx, "Convert DDP Files To")

    if reaper.ImGui_Button(ctx, "Cue / Wav", 170, 32) then
      convertToCueWav()
    end

    reaper.ImGui_SameLine(ctx, 0, 14)
    if reaper.ImGui_Button(ctx, "Separate Tracks (no pause)", 215, 32) then
      convertToSeparateTracks(false)
    end

    reaper.ImGui_SameLine(ctx, 0, 14)
    if reaper.ImGui_Button(ctx, "Separate Tracks (with pause)", 225, 32) then
      convertToSeparateTracks(true)
    end

    reaper.ImGui_SameLine(ctx, 0, 14)
    local activeFolder = (ddpData and ddpData.folder) or ddpFolder
    local activeCue = findCueFileInFolder(activeFolder)
    local hasCue = (activeCue ~= nil)

    if not hasCue then reaper.ImGui_BeginDisabled(ctx) end
    if reaper.ImGui_Button(ctx, "Convert CUE to Markers", 215, 32) then
      convertCueToMarkers(activeCue)
    end
    if not hasCue then reaper.ImGui_EndDisabled(ctx) end



    reaper.ImGui_Spacing(ctx)

    -- SECTION 3: Process Completed Output Log
    reaper.ImGui_SeparatorText(ctx, "Process Completed")

    local _, availH = reaper.ImGui_GetContentRegionAvail(ctx)
    local logHeight = math.max(160, availH - 28)

    if reaper.ImGui_BeginChild(ctx, "ProcessLogChild", 0, logHeight, reaper.ImGui_ChildFlags_Borders()) then
      for _, line in ipairs(logLines) do
        if line:match("^ERROR") or line:match("%[FAIL%]") or line:match("%[MISSING%]") then
          reaper.ImGui_TextColored(ctx, 0xFF5555FF, line)
        elseif line:match("PASSED") or line:match("^Process completed") or line:match("%[OK%]") then
          reaper.ImGui_TextColored(ctx, 0x66CC66FF, line)
        else
          reaper.ImGui_Text(ctx, line)
        end
      end
      if reaper.ImGui_GetScrollY(ctx) >= reaper.ImGui_GetScrollMaxY(ctx) then
        reaper.ImGui_SetScrollHereY(ctx, 1.0)
      end
      reaper.ImGui_EndChild(ctx)
    end

    reaper.ImGui_TextDisabled(ctx, "DDP® is a registered trademark of Doug Carson & Associates, Inc.")

    reaper.ImGui_End(ctx)
  end

  reaper.ImGui_PopStyleVar(ctx)

  if open then
    reaper.defer(loop)
  end
end

-- Fallback folder browser if js_ReaScriptAPI is not installed
if not reaper.JS_Dialog_BrowseForFolder then
  reaper.JS_Dialog_BrowseForFolder = function(title, initFolder)
    local ok, file = reaper.GetUserFileNameForRead(initFolder, title .. " (Select PQDESCR or any file inside)", "")
    if ok and file ~= "" then
      local folder = file:match("^(.*[/\\])")
      return 1, folder or ""
    end
    return 0, ""
  end
end

reaper.defer(loop)
