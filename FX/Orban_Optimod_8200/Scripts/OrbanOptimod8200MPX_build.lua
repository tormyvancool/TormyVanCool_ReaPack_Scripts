-- Orban8200_MPX_build.lua
-- ORBAN Optimod 8200
-- Builds a 192 kHz REAPER project:
--   Track "8200 PROCESSOR" (stereo, input 1/2 monitored)
--     ReaComp -> ReaXcomp -> JS Pre-Emphasis -> ReaLimit -> JS Clipper+15k FIR -> ReaLimit (safety)
--   Master (4 ch): JS MPX Encoder (CCIR)
--     then JS RDS Encoder (adds 57 kHz RDS, locked to the pilot)
--     HW out 1/2 = de-emphasised stereo, HW out 3 = MPX composite (+RDS)
-- Run from an EMPTY project: Actions > Show action list > New action > Load ReaScript...
-- Keep the three .jsfx files in the same folder as this script.

local r   = reaper
local SEP = package.config:sub(1,1)
local SRC = (debug.getinfo(1,"S").source:match("^@(.*[/\\])")) or ""

---------------------------------------------------------------- Move ReaXcomp presets from Data/ to presets/
local function install_reaxcomp_presets()
  local res     = r.GetResourcePath()
  local src_ini = res..SEP.."Data"..SEP.."vst-reaxcomp.ini"
  local dst_dir = res..SEP.."presets"
  local dst_ini = dst_dir..SEP.."vst-reaxcomp.ini"

  local f_src = io.open(src_ini, "rb")
  if not f_src then return end
  local src_txt = f_src:read("*a")
  f_src:close()

  r.RecursiveCreateDirectory(dst_dir, 0)
  local f_dst = io.open(dst_ini, "rb")
  if not f_dst then
    local out = io.open(dst_ini, "wb")
    if out then out:write(src_txt); out:close() end
    os.remove(src_ini) -- deletes the copy from Data/
    return
  end

  local dst_txt = f_dst:read("*a")
  f_dst:close()

  local count = tonumber(dst_txt:match("NbPresets=(%d+)")) or 0
  local added = 0
  for data, len, name in src_txt:gmatch("%[Preset%d+%]\r?\nData=([^\r\n]+)\r?\nLen=(%d+)\r?\nName=([^\r\n]+)") do
    if not dst_txt:find("Name="..name, 1, true) then
      dst_txt = dst_txt..string.format("\r\n[Preset%d]\r\nData=%s\r\nLen=%s\r\nName=%s\r\n", count + added, data, len, name)
      added = added + 1
    end
  end

  if added > 0 then
    dst_txt = dst_txt:gsub("NbPresets=%d+", "NbPresets="..(count + added), 1)
    local out = io.open(dst_ini, "wb")
    if out then out:write(dst_txt); out:close() end
  end
  os.remove(src_ini) -- deletes the copy from Data/
end
install_reaxcomp_presets()
---------------------------------------------------------------- End move ReaXcomp presets

local problems = {}
local function note(s) problems[#problems+1] = s end

if r.CountTracks(0) > 0 then
  r.ShowMessageBox("Please run this in an empty project (File > New project).", "8200 MPX builder", 0)
  return
end

---------------------------------------------------------------- install JSFX
local JSFX = { "OrbanOptimod8200_preemph.jsfx", "OrbanOptimod8200_clipper_lpf.jsfx", "OrbanOptimod8200_mpx_encoder.jsfx", "OrbanOptimod8200_rds.jsfx" }
local EFF  = r.GetResourcePath()..SEP.."Effects"..SEP.."Orban_Optimod_8200"
r.RecursiveCreateDirectory(EFF, 0)
local function readfile(p) local f = io.open(p, "rb"); if not f then return nil end local d = f:read("*a"); f:close(); return d end
for _, n in ipairs(JSFX) do
  local d = readfile(SRC..n)
  if d then
    local f = io.open(EFF..SEP..n, "wb"); f:write(d); f:close()
  elseif not readfile(EFF..SEP..n) then
    note("JSFX file not found next to script or in Effects/Orban_Optimod_8200: "..n)
  end
end

---------------------------------------------------------------- helpers
local function addfx(tr, names)
  for _, n in ipairs(names) do
    local i = r.TrackFX_AddByName(tr, n, false, -1)
    if i and i >= 0 then return i end
  end
  note("Plugin could not be added: "..names[1])
  return nil
end

local function find_param(tr, fx, pats)
  if type(pats) == "string" then pats = { pats } end
  for i = 0, r.TrackFX_GetNumParams(tr, fx) - 1 do
    local _, name = r.TrackFX_GetParamName(tr, fx, i, "")
    local low, ok = name:lower(), true
    for _, p in ipairs(pats) do if not low:find(p) then ok = false break end end
    if ok then return i, name end
  end
end

local function parse_disp(s)
  local num, k = s:lower():match("([-+]?%d*%.?%d+)%s*(k?)")
  num = tonumber(num)
  if not num then return nil end
  if k == "k" then num = num * 1000 end
  return num
end

-- set a parameter so that its DISPLAYED value is closest to `target`
local function set_disp(tr, fx, pats, target)
  if not fx then return end
  local p = find_param(tr, fx, pats)
  if not p then note("Parameter not found: "..(type(pats)=="table" and table.concat(pats," + ") or pats)); return end
  local best, bestd, STEPS = 0, math.huge, 1000
  for i = 0, STEPS do
    local v = i / STEPS
    r.TrackFX_SetParamNormalized(tr, fx, p, v)
    local _, s = r.TrackFX_GetFormattedParamValue(tr, fx, p, "")
    local x = parse_disp(s)
    if x then
      local d = math.abs(x - target)
      if d < bestd then bestd, best = d, v end
    end
  end
  r.TrackFX_SetParamNormalized(tr, fx, p, best)
end

local function set_norm(tr, fx, pats, v)
  if not fx then return end
  local p = find_param(tr, fx, pats)
  if not p then note("Parameter not found: "..(type(pats)=="table" and table.concat(pats," + ") or pats)); return end
  r.TrackFX_SetParamNormalized(tr, fx, p, v)
end

local function dump_params(tr, fx, label, out)
  if not fx then return end
  out[#out+1] = "== "..label
  for i = 0, r.TrackFX_GetNumParams(tr, fx) - 1 do
    local _, name = r.TrackFX_GetParamName(tr, fx, i, "")
    out[#out+1] = string.format("  %2d  %s", i, name)
  end
end

---------------------------------------------------------------- project
r.Undo_BeginBlock()
r.PreventUIRefresh(1)

r.GetSetProjectInfo(0, "PROJECT_SRATE", 192000, true)
r.GetSetProjectInfo(0, "PROJECT_SRATE_USE", 1, true)

r.InsertTrackAtIndex(0, true)
local tr = r.GetTrack(0, 0)
r.GetSetMediaTrackInfo_String(tr, "P_NAME", "8200 PROCESSOR", true)
r.SetMediaTrackInfo_Value(tr, "I_NCHAN", 2)
r.SetMediaTrackInfo_Value(tr, "I_RECINPUT", 1024)   -- stereo input 1/2
r.SetMediaTrackInfo_Value(tr, "I_RECARM", 1)
r.SetMediaTrackInfo_Value(tr, "I_RECMON", 1)        -- monitor input through the chain
r.SetMediaTrackInfo_Value(tr, "B_MAINSEND", 1)

local dump = {}

-- 1) AGC: slow wideband gain riding
local comp = addfx(tr, { "ReaComp (Cockos)", "ReaComp" })
set_disp(tr, comp, "^thresh", -30)
set_disp(tr, comp, "^ratio", 2.5)
set_disp(tr, comp, "^attack", 60)
set_disp(tr, comp, "^release", 800)
set_norm(tr, comp, "auto", 1)
dump_params(tr, comp, "ReaComp", dump)

-- 2) Multiband (4 bands)
local xc = addfx(tr, { "ReaXcomp (Cockos)", "ReaXcomp" })
local splits  = { 150, 1000, 5000 }
local attack  = { 30, 15, 8, 4 }
local release = { 300, 200, 150, 100 }
for b = 1, 4 do
  local band = "%f[%d]"..b.."%f[%D]"
  if splits[b] then set_disp(tr, xc, { "freq", band }, splits[b]) end
  set_disp(tr, xc, { "thresh", band }, -24)
  set_disp(tr, xc, { "ratio", band }, 2.5)
  set_disp(tr, xc, { "attack", band }, attack[b])
  set_disp(tr, xc, { "release", band }, release[b])
end
dump_params(tr, xc, "ReaXcomp", dump)

-- 3) Pre-emphasis (50 us)
local pre = addfx(tr, { "JS: 8200 Pre-Emphasis", "JS:Orban_Optimod_8200/OrbanOptimod8200_preemph.jsfx", "Orban_Optimod_8200/OrbanOptimod8200_preemph.jsfx" })

-- 4) Peak limiter
local lim1 = addfx(tr, { "ReaLimit (Cockos)", "ReaLimit" })
set_disp(tr, lim1, "thresh", -6)
set_disp(tr, lim1, "ceil", -1)
set_disp(tr, lim1, "^rel", 80)
dump_params(tr, lim1, "ReaLimit", dump)

-- 5) Clipper + 15 kHz FIR lowpass
local clip = addfx(tr, { "JS: 8200 Clipper + 15 kHz FIR Lowpass", "JS:Orban_Optimod_8200/OrbanOptimod8200_clipper_lpf.jsfx", "Orban_Optimod_8200/OrbanOptimod8200_clipper_lpf.jsfx" })

-- 6) Safety ceiling (catches filter overshoot)
local lim2 = addfx(tr, { "ReaLimit (Cockos)", "ReaLimit" })
set_disp(tr, lim2, "thresh", 0)
set_disp(tr, lim2, "ceil", -0.3)
set_disp(tr, lim2, "^rel", 40)

---------------------------------------------------------------- master
local master = r.GetMasterTrack(0)
r.SetMediaTrackInfo_Value(master, "I_NCHAN", 4)
local mpx = addfx(master, { "JS: 8200 MPX Encoder (CCIR)", "JS:Orban_Optimod_8200/OrbanOptimod8200_mpx_encoder.jsfx", "Orban_Optimod_8200/OrbanOptimod8200_mpx_encoder.jsfx" })
-- RDS encoder: reads the pilot in the MPX (ch 3), adds the 57 kHz RDS. Must come AFTER the MPX encoder.
local rdsfx = addfx(master, { "JS: 8200 RDS Encoder (IEC 62106 / EN 50067, pilot-locked 57 kHz)", "JS:Orban_Optimod_8200/OrbanOptimod8200_rds.jsfx", "Orban_Optimod_8200/OrbanOptimod8200_rds.jsfx" })

local ok = pcall(function()
  for i = r.GetTrackNumSends(master, 1) - 1, 0, -1 do r.RemoveTrackSend(master, 1, i) end
  local a = r.CreateTrackSend(master, nil)           -- out 1/2 stereo
  r.SetTrackSendInfo_Value(master, 1, a, "I_SRCCHAN", 0)
  r.SetTrackSendInfo_Value(master, 1, a, "I_DSTCHAN", 0)
  local b = r.CreateTrackSend(master, nil)           -- out 3 mono = MPX (master ch 3)
  r.SetTrackSendInfo_Value(master, 1, b, "I_SRCCHAN", 2 | 1024)
  r.SetTrackSendInfo_Value(master, 1, b, "I_DSTCHAN", 2 | 1024)
end)
if not ok then
  note("Master hardware outputs could not be created by script. Set them manually: Master > Routing: ch 1/2 -> out 1/2, ch 3 (mono) -> out 3.")
end

r.PreventUIRefresh(-1)
r.Undo_EndBlock("Build 8200 MPX project", -1)
r.TrackList_AdjustWindows(false)
r.UpdateArrange()

---------------------------------------------------------------- save + report
local path = SRC.."OrbanOptimod8200_MPX.rpp"
if r.Main_SaveProjectEx then r.Main_SaveProjectEx(0, path, 0) else r.Main_SaveProject(0, false) end

local df = io.open(SRC.."OrbanOptimod8200_param_dump.txt", "w")
if df then df:write(table.concat(dump, "\n")); df:close() end

local msg = "Project built and saved:\n"..path.."\n"
if #problems > 0 then
  msg = msg.."\nItems needing attention:\n - "..table.concat(problems, "\n - ")..
        "\n\n(Parameter names of the native plugins are listed in OrbanOptimod8200_param_dump.txt.)"
end
r.ShowMessageBox(msg, "8200 MPX builder", 0)
