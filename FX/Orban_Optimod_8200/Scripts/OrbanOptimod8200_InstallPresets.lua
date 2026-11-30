-- OrbanOptimod8200_InstallPresets.lua
-- One-time preset installer for ORBAN Optimod 8200 (ReaXcomp factory curves)

local r   = reaper
local SEP = package.config:sub(1,1)
local res = r.GetResourcePath()

local src_ini = res..SEP.."Data"..SEP.."vst-reaxcomp.ini"
local dst_dir = res..SEP.."presets"
local dst_ini = dst_dir..SEP.."vst-reaxcomp.ini"

local f_src = io.open(src_ini, "rb")
if not f_src then
  r.ShowMessageBox(
    "No pending Orban 8200 ReaXcomp presets found in Data/vst-reaxcomp.ini.\n\nIf you already ran this script, your presets are already installed!",
    "Orban 8200 Preset Installer",
    0
  )
  return
end

local src_txt = f_src:read("*a")
f_src:close()

r.RecursiveCreateDirectory(dst_dir, 0)
local f_dst = io.open(dst_ini, "rb")

if not f_dst then
  local out = io.open(dst_ini, "wb")
  if out then
    out:write(src_txt)
    out:close()
    os.remove(src_ini)
    r.ShowMessageBox("Orban 8200 ReaXcomp presets installed successfully!", "Orban 8200 Preset Installer", 0)
  end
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

os.remove(src_ini)
r.ShowMessageBox(
  string.format("Orban 8200 ReaXcomp presets installed (%d new presets added)!", added),
  "Orban 8200 Preset Installer",
  0
)
