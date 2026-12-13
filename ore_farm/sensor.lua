local component = require("component")
local computer = require("computer")
local event = require("event")
local farm = dofile("/home/ore_farm/common.lua")
local config = farm.config
local mode, sideArg, redstoneArg = ...
mode = mode or "serve"
local route, cells = config.route, config.cells
local mapFile = config.mapFile

local function connected()
  local addresses = {}
  for address in component.list("tecrop", true) do addresses[address] = true end
  return addresses
end

local function save(addresses)
  -- Последняя полная строка переживает прерванную запись следующей привязки.
  local file = assert(io.open(mapFile, "a"))
  local entries = {}
  for _, cell in ipairs(route) do
    entries[#entries + 1] = cell .. "=" .. addresses[cell]
  end
  assert(file:write("\n", table.concat(entries, " "), " .\n"))
  assert(file:flush())
  file:close()
end

local function loadMap()
  local file = io.open(mapFile, "r")
  if not file then return end
  local last
  for line in file:lines() do
    local record = line:match("^(.*) %.$")
    if record then
      local addresses, used, count, valid = {}, {}, 0, true
      for entry in record:gmatch("%S+") do
        local cell, address = entry:match("^(%d+)=([%x%-]+)$")
        cell = tonumber(cell)
        if not cells[cell] or addresses[cell] or used[address] then
          valid = false
          break
        end
        addresses[cell], used[address], count = address, true, count + 1
      end
      if valid and count == #route then last = addresses end
    end
  end
  file:close()
  return last
end

if mode == "bind" then
  local live, addresses, used = connected(), {}, {}
  local count = 0
  for _ in pairs(live) do count = count + 1 end
  assert(count == #route, ("В сети %d tecrop, по схеме нужно %d"):format(count, #route))
  for cell = 1, #cells do
    if cell ~= config.center then
      local row, col = farm.position(cell)
      if cell == 4 then print("Вынь МФУ из общего адаптера и считай адрес tecrop клетки 4.") end
      while not addresses[cell] do
        io.write(("Клетка %d (ряд %d, колонка %d), адрес tecrop: "):format(cell, row, col))
        local input = io.read("*l")
        if not input then return end
        local prefix = input:match("^%s*([%x%-]+)%s*$")
        if prefix then
          for address in pairs(live) do
            if address:sub(1, #prefix) == prefix:lower() then
              if addresses[cell] then
                addresses[cell] = nil
                break
              end
              addresses[cell] = address
            end
          end
        end
        if not addresses[cell] or used[addresses[cell]] then
          addresses[cell] = nil
          print("Нужен уникальный адрес компонента для этой клетки")
        else
          used[addresses[cell]] = true
        end
      end
      if cell == 4 then print("Верни МФУ на место. Клетка 5 получит оставшийся адрес.") end
    end
  end
  local current = connected()
  for address in pairs(live) do assert(current[address], "Сеть изменилась во время привязки") end
  for address in pairs(current) do assert(live[address], "Сеть изменилась во время привязки") end
  for address in pairs(current) do
    if not used[address] then addresses[config.center] = address end
  end
  save(addresses)
  print("Клетки привязаны")
  return
end

if mode == "import" then
  local file = assert(io.open("/home/.stickyreed-beds", "r"), "Нет привязки от stickyreed.lua")
  local last, live = nil, connected()
  for line in file:lines() do
    local found, seen = {}, {}
    local record = line:match("^(.*) %.$")
    if record then
      for address in record:gmatch("%S+") do
        if not live[address] or seen[address] then break end
        found[#found + 1], seen[address] = address, true
      end
      if #found == #cells and table.concat(found, " ") == record then last = found end
    end
  end
  file:close()
  assert(last, "Адреса старой привязки изменились. Запусти sensor.lua bind")
  save(last)
  print("Импортирована привязка всех клеток из stickyreed.lua")
  return
end

assert(mode == "list" or mode == "serve" or mode == "feed" or mode == "pulse",
  "Режимы: bind, import, list, serve|feed|pulse [СТОРОНА [АДРЕС_REDSTONE]]")
local addresses = (mode == "list" or mode == "serve") and assert(loadMap(), "Сначала запусти sensor.lua bind") or nil

local function repairAddress(live)
  local assigned, missing = {}, nil
  for cell, address in pairs(addresses) do
    assigned[address] = true
    if not live[address] then
      if missing then return end
      missing = cell
    end
  end
  if not missing then return end
  local replacement
  for address in pairs(live) do
    if not assigned[address] then
      if replacement then return end
      replacement = address
    end
  end
  if replacement then
    addresses[missing] = replacement
    save(addresses)
    print(("Клетка %d получила адрес %s"):format(missing, replacement))
  end
end

local function sample(address)
  local ok, id, gr, ga, re, size, weedEx = pcall(function()
    local crop = component.proxy(address)
    local exOk, ex = pcall(function() return crop.getWeedExStorage() end)
    return crop.getID(), crop.getGrowth(), crop.getGain(), crop.getResistance(), crop.getSize(), exOk and ex or nil
  end)
  if not ok then return "unreadable" end
  if id == nil and size == 0 then id = "" end
  if type(id) ~= "string" or type(gr) ~= "number" or type(ga) ~= "number"
    or type(re) ~= "number" or type(size) ~= "number" then return "unreadable" end
  return "ok", id, gr, ga, re, size, weedEx
end

local function read(cell)
  local okType, kind = pcall(component.type, addresses[cell])
  if not okType or kind ~= "tecrop" then
    local live = connected()
    repairAddress(live)
    if not live[addresses[cell]] then return "missing" end
  end
  return sample(addresses[cell])
end

if mode == "list" then
  for cell = 1, #cells do
    if cells[cell] then print(cell, addresses[cell], read(cell)) end
  end
  return
end

local modem, redstone, redstoneSide
if mode == "serve" then
  modem = component.modem
  modem.open(config.port)
  print("Адрес модема для роботов: " .. modem.address)
end
local sideName = sideArg and sideArg:lower() or "back"
assert(sideName ~= "off" or mode == "serve", "Выключение выхода через off доступно в режиме serve")
if sideName ~= "off" then
  redstoneSide = require("sides")[sideName]
  assert(type(redstoneSide) == "number", "Укажи сторону выхода Weed-EX, например back")
  local address
  if redstoneArg then
    address = assert(component.get(redstoneArg, "redstone"))
  else
    local outputs = component.list("redstone", true)
    address = outputs()
    if outputs() then
      if sideArg or mode ~= "serve" then error("Укажи адрес нужного компонента redstone", 0) end
      print("Weed-EX: найдено несколько компонентов redstone. Запусти serve СТОРОНА АДРЕС.")
      address = nil
    elseif not address then
      assert(not sideArg and mode == "serve", "Для подачи Weed-EX нужен компонент redstone")
      print("Weed-EX: ПК не видит компонент redstone.")
    end
  end
  if address then
    redstone = component.proxy(address)
    redstone.setOutput(redstoneSide, 0)
    print(("Weed-EX: выход %s, компонент %s"):format(sideName, address))
  end
end

if mode == "pulse" then
  print(("Проверка сигнала: %s = 15 на три секунды"):format(sideName))
  redstone.setOutput(redstoneSide, 15)
  local ok, reason = pcall(os.sleep, 3)
  redstone.setOutput(redstoneSide, 0)
  if not ok then error(reason, 0) end
  return
end

local output = 0
local function weedEx()
  local needed = false
  for address in pairs(connected()) do
    local ok, id, gr = pcall(function()
      local crop = component.proxy(address)
      return crop.getID(), crop.getGrowth()
    end)
    if ok and type(id) == "string" and id ~= "" and farm.cropName(id) ~= "weed"
      and type(gr) == "number" and gr >= 21 then
      needed = true
      break
    end
  end
  local target = needed and 15 or 0
  if redstone.getOutput(redstoneSide) ~= target then redstone.setOutput(redstoneSide, target) end
  if target ~= output then
    output = target
    print(needed and "Подача Weed-EX включена" or "Подача Weed-EX выключена")
  end
end

local approvals = {}
local function serve()
 local nextDose = 0
 while true do
  local timeout
  if redstone then
    if computer.uptime() >= nextDose then
      weedEx()
      nextDose = computer.uptime() + 1
    end
    timeout = math.max(0.1, nextDose - computer.uptime())
  end
  local signal, dst, src, port, _, tag, token, cell, action, expectedId, expectedGenes = event.pull(timeout)
  if signal == "interrupted" then return end
  if modem and signal == "modem_message" and dst == modem.address and port == config.port
    and tag == config.protocol and type(token) == "string" and #token <= 80 then
   if action == "discover" and cell == 0 then
    modem.send(src, port, config.protocol, token, cell, "ready")
   elseif type(cell) == "number" and cells[cell] then
    local status, id, gr, ga, re, size, ex = read(cell)
    local name = status == "ok" and farm.cropName(id)
    local approved = approvals[cell]
    local now = computer.uptime()
    if approved and (status ~= "ok" or approved.address ~= addresses[cell]
      or approved.id ~= name or approved.gr ~= gr or approved.ga ~= ga or approved.re ~= re
      or size < approved.size or now >= approved.expires) then
      approved, approvals[cell] = nil, nil
    end
    if action == "revoke" then
      approved, approvals[cell] = nil, nil
    elseif action == "approve" then
      local expectedGr, expectedGa, expectedRe, expectedSize = farm.unpackGenes(expectedGenes)
      local target = name and config.targets[name]
      if target and target.blocks and name == expectedId and gr == expectedGr
        and ga == expectedGa and re == expectedRe and type(expectedSize) == "number"
        and expectedSize >= 1 and size >= expectedSize and farm.goodGenes(gr, ga, re) then
        approved = {address = addresses[cell], id = name, gr = gr, ga = ga, re = re, size = size,
          expires = now + config.approvalLifetime}
        approvals[cell] = approved
      end
    end
    if approved then approved.size = size end
    if status == "ok" then
      modem.send(src, port, config.protocol, token, cell, status, id,
        farm.packGenes(gr, ga, re, size), approved ~= nil, ex)
    else
      modem.send(src, port, config.protocol, token, cell, status)
    end
   end
  end
 end
end

local ok, failure = pcall(serve)
if redstone then redstone.setOutput(redstoneSide, 0) end
if not ok then error(failure, 0) end
