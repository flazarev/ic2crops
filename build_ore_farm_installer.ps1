$ErrorActionPreference = 'Stop'
$encoding = [Text.UTF8Encoding]::new($false)
$sourceDir = Join-Path $PSScriptRoot 'ore_farm'
$destination = Join-Path $PSScriptRoot 'ore_farm_install.lua'
$names = @('config.lua', 'common.lua', 'sensor.lua', 'upper.lua', 'buffer.lua', 'lower.lua')
$output = [Text.StringBuilder]::new()

[void]$output.Append("local files = {`n")
foreach ($name in $names) {
    $source = [IO.File]::ReadAllText((Join-Path $sourceDir $name), $encoding).Replace("`r`n", "`n")
    $delimiter = '='
    while ($source.Contains("]$delimiter]")) {
        $delimiter += '='
    }
    [void]$output.Append("  [`"$name`"] = [$delimiter[`n$source]$delimiter],`n")
}
[void]$output.Append("}`n`n")
[void]$output.Append(@'
local fs = require("filesystem")
local roles = {
  pc = {"config.lua", "common.lua", "sensor.lua"},
  upper = {"config.lua", "common.lua", "buffer.lua", "upper.lua"},
  lower = {"config.lua", "common.lua", "lower.lua"},
}
local role = ...
if not role then
  print("pc: sensor computer | upper: upper robot | lower: lower robot")
  io.write("Device (pc / upper / lower): ")
  local input = io.read("*l")
  role = input and input:match("^%s*(%a+)%s*$")
end
local selected = assert(role and roles[role:lower()], "Choose pc, upper or lower.")
local root = "/home/ore_farm"
if not fs.exists(root) then assert(fs.makeDirectory(root)) end
assert(fs.isDirectory(root), root .. " is not a directory")

local stamp = 1
local staging = root .. "/.install-" .. stamp
while fs.exists(staging) do
  stamp = stamp + 1
  staging = root .. "/.install-" .. stamp
end
assert(fs.makeDirectory(staging))

local installed, backedUp = {}, {}
local ok, failure = pcall(function()
  for _, name in ipairs(selected) do
    local file = assert(io.open(staging .. "/" .. name, "wb"))
    local saved, reason = file:write(files[name])
    if saved then saved, reason = file:flush() end
    file:close()
    assert(saved, "Cannot stage " .. name .. ": " .. tostring(reason))
  end
  for _, name in ipairs(selected) do
    local destination = root .. "/" .. name
    if fs.exists(destination) then
      assert(not fs.isDirectory(destination), destination .. " is a directory")
      assert(fs.rename(destination, staging .. "/" .. name .. ".old"))
      backedUp[#backedUp + 1] = name
    end
    assert(fs.rename(staging .. "/" .. name, destination))
    installed[#installed + 1] = name
  end
end)

if not ok then
  for _, name in ipairs(installed) do
    assert(fs.remove(root .. "/" .. name), "Rollback failed. Backups: " .. staging)
  end
  for _, name in ipairs(backedUp) do
    assert(fs.rename(staging .. "/" .. name .. ".old", root .. "/" .. name),
      "Rollback failed. Backups: " .. staging)
  end
end
for _, name in ipairs(selected) do
  local path = staging .. "/" .. name .. (ok and ".old" or "")
  if fs.exists(path) then fs.remove(path) end
end
fs.remove(staging)
assert(ok, failure)
print("Installed " .. role:lower() .. " in " .. root)
'@)
[void]$output.Append("`n")
[IO.File]::WriteAllText($destination, $output.ToString(), $encoding)
Write-Output $destination
