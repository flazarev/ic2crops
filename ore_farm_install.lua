local files = {
  ["config.lua"] = [=[
return {
  port = 19733,
  protocol = "ic2-ore-farm-v4",
  approvalLifetime = 90,
  mapFile = "/home/ore_farm/beds.map",
  cells = {"P", "C", "P", "C", "P", "C", "P", "C", "P"},
  route = {7, 8, 9, 6, 5, 4, 1, 2, 3},
  parents = {5, 1, 3, 7, 9},
  children = {2, 4, 6, 8},
  neighbors = {[2] = {1, 3, 5}, [4] = {1, 5, 7}, [6] = {3, 5, 9}, [8] = {5, 7, 9}},
  center = 5,
  pickupDelay = 1,
  sticks = "IC2:blockCrop",
  seed = "IC2:itemCropSeed",
  starter = "stickreed",
  trowel = "IC2:itemWeedingTrowel",
  targets = {
    ferru = {label = "железо", stage = 4, blocks = {{name = "minecraft:iron_ore"}}},
    aurelia = {label = "золото", stage = 5, blocks = {{name = "minecraft:gold_ore"}}},
    cyprium = {label = "медь", stage = 4, blocks = {{name = "IC2:blockOreCopper"}}},
    stagnium = {label = "олово", stage = 4, blocks = {{name = "IC2:blockOreTin"}}},
    plumbiscus = {label = "свинец", stage = 4, blocks = {{name = "IC2:blockOreLead"}}},
    shining = {label = "серебро", stage = 5, blocks = {{name = "ThermalFoundation:Ore", damage = 2}}},
    coffee = {label = "кофе", stage = 5},
    hops = {label = "хмель", stage = 7},
  },
}
]=],
  ["common.lua"] = [=[
local component = require("component")
local computer = require("computer")
local event = require("event")
local config = dofile("/home/ore_farm/config.lua")
local farm = {config = config}

function farm.cropName(id)
  local name = id:match("^%s*(.-)%s*$"):lower():gsub("^ic2:%s*", "")
  return name == "stickyreed" and "stickreed" or name
end

function farm.isHoe(item)
  return item and item.name and item.name:match("^minecraft:%a+_hoe$") ~= nil
end

function farm.goodGenes(gr, ga, re)
  return gr >= 29 and ga >= 29 and re <= 2
end

function farm.packGenes(gr, ga, re, size)
  return ("%d:%d:%d:%d"):format(gr, ga, re, size)
end

function farm.unpackGenes(packet)
  if type(packet) ~= "string" or #packet > 48 then return end
  local gr, ga, re, size = packet:match("^(%-?%d+):(%-?%d+):(%-?%d+):(%-?%d+)$")
  return tonumber(gr), tonumber(ga), tonumber(re), tonumber(size)
end

function farm.position(cell)
  return math.floor((cell - 1) / 3) + 1, (cell - 1) % 3 + 1
end

local chargeDirections = {left = -1, right = 1, ["налево"] = -1, ["направо"] = 1,
  ["влево"] = -1, ["вправо"] = 1}

local function chargerSide(offset)
  return offset > 0 and "направо" or "налево"
end

function farm.chargeSettings(path, edit, allowParking, allowSide)
  local function parse(input)
    if not input then return end
    local digits = input:match("^%s*(%d+)%s*$")
    local direction = -1
    if allowSide and not digits then
      local side
      side, digits = input:match("^%s*(%S+)%s+(%d+)%s*$")
      direction = chargeDirections[side]
    end
    local distance = tonumber(digits)
    if direction and distance and distance < math.huge and (allowParking or distance > 0) then
      return direction * distance
    end
  end
  local message = allowParking and "Введи число блоков налево или 0 для зарядки на парковке"
    or "Введи целое положительное число блоков"
  local prompt = "Расстояние налево от парковки" .. (allowParking and " (0 — зарядка на парковке)" or "")
  if allowSide then
    message = "Укажи сторону и положительное число блоков, например left 3 или right 3"
    prompt = "Сторона и расстояние от парковки (left 3 / right 3)"
  end
  if edit then
    io.write(prompt .. ": ")
    local input = io.read("*l")
    if not input or not input:find("%S") then return end
    local offset = assert(parse(input), message)
    local distance = tostring(math.abs(offset))
    local file = assert(io.open(path, "w"))
    assert(file:write(offset > 0 and "right " .. distance or distance, "\n"))
    assert(file:flush())
    file:close()
    print(offset == 0 and "Зарядка на парковке. Порог — ниже 30%."
      or ("Расстояние %s: %s блоков. Порог — ниже 30%%."):format(chargerSide(offset), distance))
    return
  end
  local file = io.open(path, "r")
  if not file then return allowParking and 0 or nil end
  local offset = parse(file:read("*l"))
  file:close()
  return assert(offset, message .. " (режим charge)")
end

function farm.recharger(machine, offset, logPath)
  if not offset then return function() end end

  local function step(phase, action, ...)
    local ok, err = pcall(action, ...)
    if ok then return end
    local message = ("Зарядка, %s, остаток %.1f%%: %s")
      :format(phase, 100 * computer.energy() / computer.maxEnergy(), tostring(err))
    pcall(function()
      local file = assert(io.open(logPath, "a"))
      assert(file:write(message, "\n"))
      assert(file:flush())
      file:close()
    end)
    error(message, 0)
  end

  local function waitForCharge(capacity)
    local best = computer.energy()
    local progressAt = computer.uptime()
    while computer.energy() < capacity * 0.95 do
      os.sleep(2)
      local energy = computer.energy()
      if energy > best then best, progressAt = energy, computer.uptime() end
      if computer.uptime() - progressAt >= 60 then
        return false
      end
    end
    return true
  end

  return function()
    local capacity = computer.maxEnergy()
    if computer.energy() >= capacity * 0.30 then return end
    print(offset == 0 and "Заряд ниже 30%. Возвращаюсь на парковку для зарядки."
      or ("Заряд ниже 30%%. Еду к заряднику: %s блоков %s от парковки.")
        :format(tostring(math.abs(offset)), chargerSide(offset)))
    step("возврат с грядки на парковку", machine.home, 4)
    if offset ~= 0 then step("путь от парковки до зарядника", machine.toCharger, offset, 4) end
    local charged
    local ok, failure = pcall(step, "ожидание у зарядника", function()
      charged = waitForCharge(capacity)
      if not charged then error("Заряд не растёт. Проверь питание зарядника и расстояние", 0) end
    end)
    if not ok then
      if charged == false then
        print(failure)
        computer.shutdown()
      end
      error(failure, 0)
    end
    step("возврат от зарядника", machine.home, 4)
    print("Робот зарядился и вернулся на парковку")
  end
end

function farm.client(host)
  local modem = component.modem
  modem.open(config.port)
  local session = tostring(computer.uptime()) .. ":" .. tostring(math.random(1, 1000000000))
  if not host or host == "" then
    local addresses, seen = {}, {}
    for attempt = 1, 3 do
      local token = session .. ":discover:" .. attempt
      assert(modem.broadcast(config.port, config.protocol, token, 0, "discover"))
      local deadline = computer.uptime() + 2
      while computer.uptime() < deadline do
        local signal, dst, src, port, _, tag, reply, index, state =
          event.pull(math.max(0, deadline - computer.uptime()))
        if signal == "interrupted" then error("Остановлено", 0) end
        if signal == "modem_message" and dst == modem.address and port == config.port
          and tag == config.protocol and reply == token and index == 0 and state == "ready" and not seen[src] then
          addresses[#addresses + 1], seen[src] = src, true
        end
      end
      if #addresses > 0 then break end
    end
    assert(#addresses > 0, "ПК не найден. Запусти sensor.lua serve и проверь модемы")
    table.sort(addresses)
    if #addresses == 1 then
      host = addresses[1]
    else
      for i, address in ipairs(addresses) do print(i, address) end
      io.write("Номер ПК с адаптерами: ")
      local number = tonumber(io.read("*l"))
      host = assert(number and addresses[number], "Не выбран ПК с адаптерами")
    end
    print("ПК с адаптерами: " .. host)
  end
  local sequence = 0
  return function(cell, action, crop)
    for _ = 1, 3 do
      sequence = sequence + 1
      local token = session .. ":" .. sequence
      if crop then
        assert(modem.send(host, config.port, config.protocol, token, cell,
          action, crop.id, farm.packGenes(crop.gr, crop.ga, crop.re, crop.size)))
      else
        assert(modem.send(host, config.port, config.protocol, token, cell, action or "read"))
      end
      local deadline = computer.uptime() + 3
      while computer.uptime() < deadline do
        local signal, dst, src, port, _, tag, reply, index, state, id, genes, approved, weedEx =
          event.pull(math.max(0, deadline - computer.uptime()))
        if signal == "interrupted" then error("Остановлено", 0) end
        if signal == "modem_message" and dst == modem.address and src == host
          and port == config.port and tag == config.protocol and reply == token and index == cell then
          if state ~= "ok" then return nil, state end
          local gr, ga, re, size = farm.unpackGenes(genes)
          if type(id) == "string" and size ~= nil then
            return {id = farm.cropName(id), gr = gr, ga = ga, re = re, size = size,
              approved = approved == true, weedEx = weedEx}
          end
          return nil, "неполный ответ датчика"
        end
      end
    end
    return nil, "нет ответа от ПК"
  end
end

function farm.robot()
  local robot = require("robot")
  local sides = require("sides")
  local geolyzer = component.geolyzer
  local inventory = component.inventory_controller
  local row, col, facing = 4, 2, 0
  local machine = {robot = robot, sides = sides, inventory = inventory}

  local function moveStep(action, instruction, attempts)
    attempts = attempts or 1
    local reason
    for attempt = 1, attempts do
      local ok
      ok, reason = action()
      if ok then return end
      if reason == "not enough energy" then break end
      if attempt < attempts then os.sleep(0.75) end
    end
    error(("%s: ряд %d, колонка %d, направление %d (%s)")
      :format(instruction, row, col, facing, tostring(reason)), 0)
  end

  -- Как в stickyreed.lua: с парковки направление 0 смотрит на клетку 8.
  local function face(direction, attempts)
    local turns = (direction - facing) % 4
    if turns == 3 then
      moveStep(robot.turnLeft, "Поворот налево", attempts)
      facing = (facing + 3) % 4
    else
      for _ = 1, turns do
        moveStep(robot.turnRight, "Поворот направо", attempts)
        facing = (facing + 1) % 4
      end
    end
  end

  local function go(targetRow, targetCol, attempts)
    if row ~= targetRow then
      local step = row < targetRow and 1 or -1
      face(step == 1 and 2 or 0, attempts)
      while row ~= targetRow do
        moveStep(robot.forward, "Шаг вперёд", attempts)
        row = row + step
      end
    end
    if col ~= targetCol then
      local step = col < targetCol and 1 or -1
      face(step == 1 and 1 or 3, attempts)
      while col ~= targetCol do
        moveStep(robot.forward, "Шаг вперёд", attempts)
        col = col + step
      end
    end
  end

  function machine.go(cell)
    go(farm.position(cell))
  end

  function machine.home(attempts)
    go(row, 2, attempts)
    go(4, 2, attempts)
    face(0, attempts)
  end

  function machine.toCharger(offset, attempts)
    assert(row == 4 and col == 2 and facing == 0, "Робот должен быть на парковке лицом к клетке 8")
    go(4, 2 + offset, attempts)
  end

  function machine.atParkingSide(direction, action)
    face(direction)
    local ok, result = pcall(action, sides.front)
    face(0)
    if not ok then error(result, 0) end
    return result
  end

  function machine.block(side)
    local block, reason = geolyzer.analyze(side)
    assert(block and type(block.name) == "string", reason or "Геолайзер не вернул ID блока")
    return block.name, block.metadata
  end

  function machine.selectItem(name, minimum, damage)
    for slot = 1, robot.inventorySize() do
      local stack = inventory.getStackInInternalSlot(slot)
      if stack and stack.name == name and stack.size >= (minimum or 1)
        and (damage == nil or stack.damage == damage) then
        robot.select(slot)
        return slot
      end
    end
  end

  return machine
end

return farm
]=],
  ["sensor.lua"] = [=[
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
]=],
  ["upper.lua"] = [=[
local farm = dofile("/home/ore_farm/common.lua")
local config = farm.config
local mode, host, stageArg = ...
local stage = stageArg and tonumber(stageArg)
local chargePath = "/home/ore_farm/upper-charge-distance"
mode = mode or "select"
if mode == "charge" then
  farm.chargeSettings(chargePath, true, true)
  return
end
assert(mode == "select" or mode == "starter" or mode == "check" or mode == "observe" or mode == "once" or mode == "run",
  "Режимы: select | starter [ID] | charge | check|observe АДРЕС_ПК | once|run АДРЕС_ПК [СТАДИЯ_СБОРА]")

local machine = farm.robot()
local robot, sides, inventory = machine.robot, machine.sides, machine.inventory
local down = sides.down
local air, farmland, tallGrass = "minecraft:air", "minecraft:farmland", "minecraft:tallgrass"
local working = mode == "run" or mode == "once" or mode == "observe"
local distance = working and farm.chargeSettings(chargePath, false, true) or nil
local rechargeIfLow = farm.recharger(machine, distance, "/home/ore_farm/upper-charge.log")
local storage = dofile("/home/ore_farm/buffer.lua")(machine, config, farm.isHoe)
local state = storage.state
local starter = state.starter or config.starter

if mode == "starter" then
  if host then
    starter = farm.cropName(host)
    assert(starter == config.starter or config.targets[starter], "Укажи ID исходной культуры, например ferru или stickreed")
    state.starter = starter
    storage.save()
  end
  print("Исходный родитель: " .. starter)
  return
end

local function strong(crop)
  return farm.goodGenes(crop.gr, crop.ga, crop.re)
end

local function rejection(crop, cell)
  if crop.id == starter and config.cells[cell] == "C" then return "исходный родитель (ID: " .. crop.id .. ")" end
  if not config.targets[crop.id] then return "вида нет в общем списке (ID: " .. crop.id .. ")" end
  if not strong(crop) then return "гены вне порога 29/29/2" end
end

local function better(a, b)
  if not b then return true end
  local aScore, bScore = a.gr + a.ga - a.re, b.gr + b.ga - b.re
  if aScore ~= bScore then return aScore > bScore end
  local aFloor, bFloor = math.min(a.gr, a.ga, 31 - a.re), math.min(b.gr, b.ga, 31 - b.re)
  if aFloor ~= bFloor then return aFloor > bFloor end
  if a.re ~= b.re then return a.re < b.re end
  return a.order < b.order
end

if mode ~= "observe" and mode ~= "check" then
  if state.queue then
    state.target = state.queue[1]
    state.started = state.target and state.active == state.target.id and state.started or false
    state.queue, state.active = nil, nil
  end
  state.nextJob = state.nextJob or 0
  if mode ~= "select" and state.target then
    assert(state.target.id ~= starter, "Выбери культуру для селекции, отличную от исходного родителя (upper.lua select)")
  end
  if state.target then rechargeIfLow() end
  storage.check()
end

if mode == "select" then
  local entries, available = {}, {}
  for _, packet in pairs(state.packets) do
    if not packet.result and strong(packet) and better(packet, available[packet.id]) then
      available[packet.id] = packet
    end
  end
  for id in pairs(config.targets) do
    if id ~= starter then entries[#entries + 1] = id end
  end
  table.sort(entries)
  for i, id in ipairs(entries) do
    local crop = available[id]
    local name = config.targets[id].label .. " / " .. id
    if crop then
      print(("%d. %s (лучший сейчас GR=%d GA=%d RE=%d)"):format(i, name, crop.gr, crop.ga, crop.re))
    else
      print(("%d. %s (ждём подходящее семя)"):format(i, name))
    end
  end
  if state.target then print("Текущая культура: " .. state.target.id) end
  io.write("Имя или номер одной культуры. Пустая строка сохраняет текущий выбор: ")
  local input = io.read("*l")
  if not input or not input:find("%S") then return end
  local name = input:match("^%s*(%S+)%s*$")
  assert(name, "Укажи одну культуру из списка")
  local id = name:match("^%d+$") and entries[tonumber(name)] or farm.cropName(name)
  if not config.targets[id] then
    for candidate, crop in pairs(config.targets) do
      if crop.label == name then id = candidate; break end
    end
  end
  assert(id and config.targets[id] and id ~= starter, "Укажи имя или номер из списка")
  if not state.target or state.target.id ~= id then
    state.nextJob = state.nextJob + 1
    state.target, state.started = {id = id, job = state.nextJob}, false
  end
  storage.save()
  print("Выбрано: " .. id)
  return
end

local scan = farm.client(host)
if mode == "observe" or mode == "check" then
  for _, cell in ipairs(config.route) do
    if mode == "observe" then
      rechargeIfLow()
      machine.go(cell)
    end
    local crop, reason = scan(cell)
    local block = mode == "observe" and machine.block(down)
    if crop then
      local decision = crop.id == "weed" and "сорняк" or crop.id == "" and "пусто"
        or config.cells[cell] == "P" and "родитель" or rejection(crop, cell) or "оставить до зрелости"
      print(cell, block or "", crop.id, crop.size, crop.gr, crop.ga, crop.re, crop.weedEx or "?", decision)
    else print(cell, tostring(reason)) end
  end
  if mode == "observe" then machine.home() end
  return
end

local function description(crop)
  return ("%s стадия=%d GR=%d GA=%d RE=%d")
    :format(crop.id == "" and "пусто" or crop.id, crop.size, crop.gr, crop.ga, crop.re)
end

local function same(a, b)
  return a.id == b.id and a.gr == b.gr and a.ga == b.ga and a.re == b.re
end

local function isResult(crop)
  return crop.gr == 31 and crop.ga == 31 and (crop.re == 0 or crop.re == 1)
end

local function improves(seed, plant)
  return seed.gr >= plant.gr and seed.ga >= plant.ga and seed.re <= plant.re and not same(seed, plant)
end

local function equipSlot(slot)
  robot.select(slot)
  assert(inventory.equip(), "Не удалось сменить инструмент")
end

local function use(slot)
  equipSlot(slot)
  local ok, used, reason = pcall(robot.useDown, down, false)
  equipSlot(slot)
  if not ok then error(used, 0) end
  return used, reason
end

local function sticks(minimum, cell)
  local slot = machine.selectItem(config.sticks, minimum)
  if slot then return slot end
  storage.compact()
  slot = machine.selectItem(config.sticks, minimum)
  if slot then return slot end
  storage.refillSticks()
  if cell then machine.go(cell) end
  return assert(machine.selectItem(config.sticks, minimum), "Пополните запас жёрдочек в МЭ-интерфейсе")
end

local function findHoe()
  for slot = 1, robot.inventorySize() do
    if farm.isHoe(inventory.getStackInInternalSlot(slot)) then return slot end
  end
end

local function equipTrowel()
  local trowel = machine.selectItem(config.trowel)
  if trowel then
    equipSlot(trowel)
    return
  end
  for slot = 1, robot.inventorySize() do
    if robot.count(slot) == 0 then
      equipSlot(slot)
      local item = inventory.getStackInInternalSlot(slot)
      equipSlot(slot)
      assert(item and item.name == config.trowel, "Положи лопатку IC2 в слот инструмента или инвентарь")
      return
    end
  end
  error("Не удалось проверить лопатку IC2: освободи один слот инвентаря", 0)
end

local pendingRepair, pendingSecond = {}, {}
local function restore(cell, stickSlot)
  local block = machine.block(down)
  local rebuilt = block ~= config.sticks
  if block == tallGrass then
    robot.swingDown(down)
    block = machine.block(down)
  end
  if block == air or block == farmland then
    robot.select(stickSlot)
    robot.placeDown(down)
    if machine.block(down) == air then
      local hoe = findHoe()
      if not hoe then return nil, "нужна обычная мотыга во внутреннем инвентаре" end
      -- При пустой клетке удар мотыгой достаёт до земли под жёрдочкой.
      use(hoe)
      robot.select(stickSlot)
      robot.placeDown(down)
    end
  end
  if machine.block(down) ~= config.sticks then
    return nil, "не удалось восстановить пашню или поставить первую жёрдочку"
  end
  if config.cells[cell] == "C" then
    if rebuilt then pendingSecond[cell] = true end
    if pendingSecond[cell] then
      -- Вторая жёрдочка ставится сразу, даже пока адаптер перепривязывает первую.
      local count = robot.count(stickSlot)
      local _, failure = use(stickSlot)
      if robot.count(stickSlot) == count then
        local crop = scan(cell)
        if crop and crop.id ~= "" and crop.id ~= "weed" then
          pendingSecond[cell] = nil
          return true
        end
        return nil, "вторая жёрдочка не поставлена: " .. tostring(failure)
      end
      pendingSecond[cell] = nil
    end
  end
  return true
end

local function repair(cell, stickSlot)
  local reason
  for _ = 1, 3 do
    local slot = stickSlot and robot.count(stickSlot) >= 2 and stickSlot or sticks(2, cell)
    local ok
    ok, reason = restore(cell, slot)
    if ok then
      pendingRepair[cell] = nil
      return true
    end
    os.sleep(0.35)
  end
  if pendingRepair[cell] ~= reason then print(("Клетка %d: отложил восстановление (%s)"):format(cell, tostring(reason))) end
  pendingRepair[cell] = reason
  return false
end

local function record(cell, crop, action)
  local line = ("%d %s %s"):format(cell, action, description(crop))
  local file = assert(io.open("/home/ore_farm/harvest.log", "a"))
  assert(file:write(line, "\n"))
  assert(file:flush())
  file:close()
  print(line)
end

local vacuumDirty, looseSeedRisk = false, true

local function protectedCrop(crop, cell)
  return rejection(crop, cell) == nil
end

local function harvestStage(id)
  if id == state.target.id and stage then return stage end
  local target = config.targets[id]
  return target and target.stage
end

local function clearWeed(cell)
  rechargeIfLow()
  local stickSlot = sticks(2, cell)
  machine.go(cell)
  for _ = 1, 3 do
    local crop = scan(cell)
    if not crop or crop.id ~= "weed" then return repair(cell, stickSlot) end
    if machine.block(down) ~= config.sticks then return repair(cell, stickSlot) end
    local revoked = scan(cell, "revoke")
    if not revoked or revoked.id ~= "weed" then return false end
    pcall(robot.useDown, down, false)
    vacuumDirty = true
    local current = scan(cell)
    if not current or current.id ~= "weed" then
      if config.cells[cell] == "C" then pendingSecond[cell] = true end
      return repair(cell, stickSlot)
    end
    os.sleep(0.35)
  end
  if not pendingRepair[cell] then print(("Сорняк в клетке %d остался. Повторю прополку в следующем проходе."):format(cell)) end
  pendingRepair[cell] = "сорняк"
  return false
end

local function cut(cell, expected, keep, result, discardReason)
  if expected.id == "weed" then return clearWeed(cell) and 0 or nil end
  rechargeIfLow()
  if not storage.harvestSpace() then storage.flush() end
  assert(storage.harvestSpace(), "Для снятия растения нужны два свободных слота робота")
  if keep and looseSeedRisk then
    storage.collect()
    vacuumDirty, looseSeedRisk = false, false
  end
  local stickSlot = sticks(3, cell)
  machine.go(cell)
  local crop = scan(cell)
  if machine.block(down) ~= config.sticks then
    repair(cell, stickSlot)
    return
  end
  if not crop or not same(crop, expected) or crop.size < expected.size then return end
  if protectedCrop(crop, cell) and crop.size < harvestStage(crop.id) then
    print(("Клетка %d: оставляю подходящий росток %s до зрелости"):format(cell, crop.id))
    return
  end
  local revoked = scan(cell, "revoke")
  if not revoked or not same(revoked, crop) or revoked.size < expected.size then return end
  if discardReason and not rejection(revoked, cell) then return end
  if not robot.swingDown(down) then return end
  vacuumDirty = true
  if config.cells[cell] == "C" then pendingSecond[cell] = true end
  local restored = repair(cell, stickSlot)
  local after = scan(cell)
  if restored and keep and not after then
    for _ = 1, 3 do
      os.sleep(0.35)
      after = scan(cell)
      if after then break end
    end
  end
  local verified = restored and after and (not same(after, crop) or after.size < crop.size)
  local collected = 0
  if verified and keep then
    rechargeIfLow()
    collected = storage.collect(crop, result)
    vacuumDirty, looseSeedRisk = false, false
  else
    looseSeedRisk = true
  end
  local action = not verified and "сбор не подтверждён"
    or not keep and ("отбраковка: " .. (discardReason or "замена родителя"))
    or result and "результат" or "буфер"
  record(cell, crop, action .. (keep and " семян=" .. collected or ""))
  return collected
end

local function snapshot()
  local beds = {}
  for cell = 1, #config.cells do
    beds[cell] = scan(cell)
  end
  return beds
end

local warnedMissing
local function maintainBeds()
  rechargeIfLow()
  local beds = snapshot()
  local missing = 0
  for cell = 1, #config.cells do
    if not beds[cell] then missing = missing + 1 end
  end
  if missing > 1 then
    if not warnedMissing then print("Не видны несколько жёрдочек. Проверь адаптеры и привязку через sensor.lua list.") end
    warnedMissing = true
    return
  end
  warnedMissing = false
  for _, cell in ipairs(config.route) do
    if not beds[cell] or pendingRepair[cell] then
      machine.go(cell)
      local block = machine.block(down)
      if beds[cell] and beds[cell].id == "weed" then
        if clearWeed(cell) then beds[cell] = scan(cell) end
      elseif (pendingRepair[cell] or block == air or block == tallGrass or block == farmland)
        and repair(cell) then beds[cell] = scan(cell) end
      if not beds[cell] then return end
    end
  end
  return beds
end

local function choose(accept)
  local slot, packet, held
  for index, candidate in pairs(storage.pendingSeeds()) do
    if not candidate.job and robot.count(index) > 0 and strong(candidate)
      and accept(candidate) and better(candidate, packet) then
      slot, packet, held = index, candidate, true
    end
  end
  for index, candidate in pairs(state.packets) do
    if not candidate.result and strong(candidate) and accept(candidate) and better(candidate, packet)
      and (not held or not same(candidate, packet)) then
      slot, packet, held = index, candidate, false
    end
  end
  return slot, packet, held
end

local function plant(cell, previous, slot, packet, held)
  local suitableParent = protectedCrop(previous, cell)
  if suitableParent and previous.size < harvestStage(previous.id) then return false end
  rechargeIfLow()
  local changed = false
  if previous.id ~= "" then
    if cut(cell, previous, suitableParent) == nil then return false end
    changed = true
  end
  if held and storage.pendingSeeds()[slot] ~= packet then
    -- Сбор старого родителя мог выгрузить рабочий пакет в сундук, освобождая инвентарь.
    local original = packet
    slot, packet, held = choose(function(seed) return same(seed, original) end)
    if not slot then
      print(("Клетка %d: не удалось найти рабочий пакет после выгрузки"):format(cell))
      return false, changed
    end
  end
  local itemSlot = held and slot or storage.take(slot, packet)
  machine.go(cell)
  for _ = 1, 4 do
    local current = scan(cell)
    if machine.block(down) ~= config.sticks then
      if not repair(cell) then break end
    elseif not current then
      -- Новый адрес tecrop может появиться с задержкой после восстановления жёрдочки.
    elseif changed and same(current, previous) then
      -- Адаптер может ещё отдавать предыдущего родителя, пока жёрдочка обновляется.
    elseif current.id ~= "" and current.id ~= "weed" then
      break
    elseif current.id == "weed" then
      if not clearWeed(cell) then break end
    else
      local before = robot.count(itemSlot)
      use(itemSlot)
      if robot.count(itemSlot) == before - 1 then
        current = scan(cell)
        for _ = 1, 3 do
          if current and same(current, packet) then break end
          os.sleep(0.35)
          current = scan(cell)
        end
        if not current or not same(current, packet) then
          if held then storage.quarantine(itemSlot) else storage.discardPacket(packet) end
          print(("Клетка %d: посаженное семя не подтверждено, остаток пакета отправлен в МЭ"):format(cell))
          return false, true
        end
        if held then storage.usedSeed(itemSlot) end
        record(cell, current, "посадка")
        return true, true
      end
    end
    os.sleep(0.35)
  end
  if not held then storage.returnSeed(itemSlot, packet) end
  print(("Клетка %d: посадка отложена"):format(cell))
  return false, changed
end

if not state.target then
  print("Сначала выбери культуру через upper.lua select")
  return
end
equipTrowel()
storage.compact()
storage.refillSticks()
sticks(3)

print("Рабочая культура: " .. state.target.id .. ". Исходный родитель: " .. starter .. ".")
assert(not stageArg or (stage and stage % 1 == 0 and stage >= 2
  and stage <= config.targets[state.target.id].stage), "Недопустимая стадия сбора для выбранной культуры")
assert(not stage or not config.targets[state.target.id].blocks
  or stage == config.targets[state.target.id].stage, "Культура с рудой должна дойти до полной зрелости")

local function finishCulture(result)
  local id = state.target.id
  state.target, state.started = nil, false
  storage.save()
  print(("Готово: %s %d/%d/%d. Следующий вид можно выбрать через upper.lua select.")
    :format(id, result.gr, result.ga, result.re))
end

local waiting
local function startCulture(beds)
  local id = state.target.id
  local center = beds[config.center]
  if center.id == id and center.size >= 1 and strong(center) then
    if not state.started then
      state.started = true
      storage.save()
      print("Подходящий росток уже в центре: " .. id)
    end
    return
  end

  local slot, first, held = choose(function(seed) return seed.id == id end)
  if slot and plant(config.center, center, slot, first, held) then
    if not state.started then print("Выбранная культура посажена в центре: " .. id) end
    state.started = true
    storage.save()
    waiting = false
    return true
  end
  if not waiting then
    print("Ждём подходящее семя: " .. id)
    waiting = true
  end
end

local cornerWaiting
local function replaceCorner(beds)
  local center = beds[config.center]
  if center.id ~= state.target.id or center.size < 1 or not strong(center) then return false end
  local _, available = choose(function(seed) return seed.id == state.target.id end)
  if not available then
    cornerWaiting = nil
    return false
  end
  local blocked
  for priority = 1, 3 do
    for _, cell in ipairs(config.parents) do
      local parent = beds[cell]
      local rank = (parent.id == "" or parent.id == "weed") and 1 or parent.id ~= state.target.id and 2 or 3
      if cell ~= config.center and rank == priority then
        local slot, packet, held = choose(function(seed)
          return seed.id == state.target.id and (rank < 3 or improves(seed, parent))
        end)
        if slot then
          if pendingRepair[cell] then
            blocked = blocked or ("жду восстановления клетки " .. cell)
          elseif protectedCrop(parent, cell) and parent.size < harvestStage(parent.id) then
            blocked = blocked or ("родитель в клетке " .. cell .. " ещё дозревает")
          else
            print(("Замена родителя в клетке %d: %s %d/%d/%d")
              :format(cell, packet.id, packet.gr, packet.ga, packet.re))
            local planted, changed = plant(cell, parent, slot, packet, held)
            cornerWaiting = nil
            if planted or changed then return true end
            blocked = blocked or ("не удалось подтвердить замену в клетке " .. cell)
          end
        end
      end
    end
  end
  local reason = blocked or "у угловых родителей уже не хуже гены"
  if reason ~= cornerWaiting then
    print("Семя остаётся в буфере: " .. reason)
    cornerWaiting = reason
  end
  return false
end

local warnedParents
local function pass()
  for _, packet in pairs(state.packets) do
    if packet.result and packet.job == state.target.job then
      finishCulture(packet)
      return
    end
  end
  for _, packet in pairs(state.packets) do
    if not packet.result and packet.id == state.target.id and isResult(packet) then
      packet.result, packet.job = true, state.target.job
      finishCulture(packet)
      return
    end
  end
  local beds = maintainBeds()
  if not beds then return end
  if startCulture(beds) then
    beds = maintainBeds()
    if not beds then return end
  end
  local replaced = state.started and replaceCorner(beds)
  if replaced then
    beds = maintainBeds()
    if not beds then return end
  end

  local ready
  for _, neighbors in pairs(config.neighbors) do
    local count = 0
    for _, cell in ipairs(neighbors) do
      local crop = beds[cell]
      if crop.id ~= "" and crop.id ~= "weed" and crop.size >= 3 then count = count + 1 end
    end
    if count >= 2 then ready = true; break end
  end
  if not ready and not warnedParents then
    print("Пока не видно пары подросших родителей. Продолжаю прополку и восстановление.")
  end
  warnedParents = not ready

  for _, cell in ipairs(config.route) do
    local crop = beds[cell]
    local target = config.targets[crop.id]
    if protectedCrop(crop, cell) and crop.size >= 1
      and target.blocks and (config.cells[cell] == "P" or crop.size < harvestStage(crop.id)) then
      scan(cell, "approve", crop)
    end
  end

  for cell = 1, #config.cells do
    local crop = beds[cell]
    if crop.id == "weed" then
      clearWeed(cell)
    end
  end

  for _, cell in ipairs(config.children) do
    local crop = scan(cell)
    if crop and crop.id ~= "" and crop.id ~= "weed" and not pendingRepair[cell] then
      local active = state.target.id == crop.id
      local reason = rejection(crop, cell)
      if reason or crop.size >= harvestStage(crop.id) then
        local result = active and isResult(crop) and state.target.job or nil
        local collected = cut(cell, crop, not reason, result, reason)
        if result and collected and collected > 0 and storage.flush() > 0 then
          finishCulture(crop)
          return
        end
      end
    end
  end

  beds = maintainBeds()
  if not beds then return end
  if not state.started then startCulture(beds) end
  if state.started and not replaced then
    replaceCorner(beds)
  end
end

repeat
  pass()
  rechargeIfLow()
  if vacuumDirty then
    storage.collect()
    vacuumDirty, looseSeedRisk = false, false
  end
  storage.flush()
  if state.target and not machine.selectItem(config.sticks, 8) then
    storage.compact()
    if not machine.selectItem(config.sticks, 8) then storage.refillSticks() end
  end
  if mode == "run" and state.target then os.sleep(3) end
until mode ~= "run" or not state.target
machine.home()
]=],
  ["buffer.lua"] = [=[
local serialization = require("serialization")
local statePath = "/home/ore_farm/breeding.state"

return function(machine, config, isHoe)
  local robot, inv, sides = machine.robot, machine.inventory, machine.sides
  local storage = {}
  local pending, rejected = {}, {}
  local state = {packets = {}, order = 0}
  local input = io.open(statePath, "r")
  if input then
    for line in input:lines() do
      local serialized = line:match("^(.*) %.$")
      if serialized then
        local ok, saved = pcall(serialization.unserialize, serialized)
        if ok and type(saved) == "table" and saved.packets and saved.order then state = saved end
      end
    end
    input:close()
  end
  storage.state = state

  function storage.save()
    local file = assert(io.open(statePath, "a"))
    assert(file:write("\n", serialization.serialize(state), " .\n"))
    assert(file:flush())
    file:close()
  end

  local function atChest(direction, name, action)
    machine.home()
    return machine.atParkingSide(direction, function(side)
      local size = assert(inv.getInventorySize(side), name)
      return action(side, size)
    end)
  end

  local function atBuffer(action)
    return atChest(2, "Нужен промежуточный сундук за верхней парковкой", action)
  end

  local function atWaste(action)
    return atChest(1, "Нужен принимающий МЭ-интерфейс справа от верхней парковки", action)
  end

  local function deposit(side, size, itemSlot)
    robot.select(itemSlot)
    for attempt = 1, 3 do
      for slot = 1, size do
        if robot.count(itemSlot) == 0 then return end
        inv.dropIntoSlot(side, slot)
      end
      if robot.count(itemSlot) == 0 then return end
      if attempt < 3 then os.sleep(0.4) end
    end
    assert(robot.count(itemSlot) == 0, "МЭ-интерфейс справа не принимает предметы")
  end

  local function loose()
    local slots = {}
    for slot = 1, robot.inventorySize() do
      local stack = inv.getStackInInternalSlot(slot)
      if stack and not pending[slot] and stack.name ~= config.sticks
        and stack.name ~= config.trowel and not isHoe(stack) then
        slots[#slots + 1] = {slot = slot, name = stack.name}
      end
    end
    return slots
  end

  local function vacant()
    for slot = 1, robot.inventorySize() do
      if robot.count(slot) == 0 then
        pending[slot], rejected[slot] = nil, nil
        return slot
      end
    end
  end

  local function suck(side, source, count)
    local slot = assert(vacant(), "Нужен свободный слот в роботе для сбора дропа")
    robot.select(slot)
    assert(inv.suckFromSlot(side, source, count), "Не удалось забрать предмет из слота " .. source)
    assert(robot.count(slot) == count, "Предмет не попал в выбранный слот робота")
    return slot
  end

  function storage.refillSticks()
    return atWaste(function(side, size)
      local targets, empty, full = {}, {}, 0
      for slot = 1, robot.inventorySize() do
        local item = inv.getStackInInternalSlot(slot)
        if not item then
          empty[#empty + 1] = slot
        elseif item.name == config.sticks then
          if item.size == 64 then full = full + 1
          else targets[#targets + 1] = slot end
        end
      end
      for index = 1, #empty - 3 do targets[#targets + 1] = empty[index] end
      local loaded = 0
      for index = 1, math.min(3 - full, #targets) do
        local target = targets[index]
        robot.select(target)
        for attempt = 1, 3 do
          for source = 1, size do
            local count = robot.count(target)
            if count == 64 then break end
            local item = inv.getStackInSlot(side, source)
            if item and item.name == config.sticks and inv.suckFromSlot(side, source, 64 - count) then
              local received = inv.getStackInInternalSlot(target)
              assert(received and received.name == config.sticks and received.size > count,
                "МЭ-интерфейс выдал предмет не в выбранный слот жёрдочек")
              loaded = loaded + received.size - count
            end
          end
          if robot.count(target) == 64 then break end
          if attempt < 3 then os.sleep(0.4) end
        end
        if robot.count(target) < 64 then break end
      end
      if loaded > 0 then print(("Жёрдочки из МЭ: +%d"):format(loaded)) end
      return loaded
    end)
  end

  function storage.compact()
    local partial = {}
    for slot = 1, robot.inventorySize() do
      local item = inv.getStackInInternalSlot(slot)
      if item and item.name ~= config.seed and item.size + robot.space(slot) > 1 then
        local candidates = partial[item.name] or {}
        robot.select(slot)
        for _, destination in ipairs(candidates) do
          if robot.count(slot) == 0 then break end
          if robot.space(destination) > 0 and robot.compareTo(destination, true) then
            robot.transferTo(destination)
          end
        end
        if robot.count(slot) > 0 and robot.space(slot) > 0 then
          candidates[#candidates + 1] = slot
          partial[item.name] = candidates
        end
      end
    end
  end

  function storage.harvestSpace()
    storage.compact()
    local free = 0
    for slot = 1, robot.inventorySize() do
      if robot.count(slot) == 0 then free = free + 1 end
    end
    return free >= 2
  end

  function storage.check()
    atBuffer(function(side, size)
      for slot, packet in pairs(state.packets) do
        local stack = slot <= size and inv.getStackInSlot(side, slot)
        if not stack then
          state.packets[slot] = nil
        else
          assert(stack.name == config.seed, "Содержимое занятого слота буфера изменено: " .. slot)
        end
      end
    end)
  end

  function storage.take(slot, packet)
    return atBuffer(function(side)
      local stack = inv.getStackInSlot(side, slot)
      assert(stack and stack.name == config.seed and state.packets[slot] == packet and not packet.result,
        "Пакет в буфере изменился: " .. slot)
      local itemSlot = suck(side, slot, 1)
      if not inv.getStackInSlot(side, slot) then state.packets[slot] = nil end
      storage.save()
      return itemSlot
    end)
  end

  local function unload(slots)
    if #slots == 0 then return end
    atWaste(function(side, size)
      for _, slot in ipairs(slots) do
        deposit(side, size, slot)
        rejected[slot] = nil
      end
    end)
  end

  function storage.discardPacket(packet)
    local discarded = atBuffer(function(side)
      for slot, stored in pairs(state.packets) do
        if stored == packet then
          local item = inv.getStackInSlot(side, slot)
          if item then
            assert(item.name == config.seed, "В слоте буфера оказался другой предмет")
            local itemSlot = suck(side, slot, item.size)
            state.packets[slot] = nil
            storage.save()
            return itemSlot
          end
        end
      end
    end)
    if discarded then unload({discarded}) end
  end

  local function drainVacuum(keepSeeds)
    machine.go(config.center)
    local size = assert(inv.getInventorySize(sides.up), "Нужен вакуумный сундук над роботом в клетке 5")
    local complete = true
    for pass = 1, 2 do
      for slot = 1, size do
        local item = inv.getStackInSlot(sides.up, slot)
        if item and not vacant() then
          local waste = {}
          for _, entry in ipairs(loose()) do
            if not keepSeeds or entry.name ~= config.seed then waste[#waste + 1] = entry.slot end
          end
          if #waste == 0 then
            complete, keepSeeds = false, false
            for _, entry in ipairs(loose()) do waste[#waste + 1] = entry.slot end
          end
          assert(#waste > 0, "Освободи слоты для вакуумного сбора")
          unload(waste)
          machine.go(config.center)
          item = inv.getStackInSlot(sides.up, slot)
        end
        if item then suck(sides.up, slot, item.size) end
      end
      if pass == 1 then os.sleep(0.35) end
    end
    return complete
  end

  local function storeSeeds(seedSlots, crop, completedJob)
    return atBuffer(function(side, size)
      local count = 0
      for _, itemSlot in ipairs(seedSlots) do
        robot.select(itemSlot)
        for slot = 1, size do
          if robot.count(itemSlot) == 0 then break end
          local packet = state.packets[slot]
          local same = packet and packet.id == crop.id and packet.gr == crop.gr
            and packet.ga == crop.ga and packet.re == crop.re and packet.job == completedJob
            and (not not packet.result) == (completedJob ~= nil)
          if same or not inv.getStackInSlot(side, slot) then
            if not same then
              state.order = state.order + 1
              state.packets[slot] = {id = crop.id, gr = crop.gr, ga = crop.ga, re = crop.re,
                result = completedJob ~= nil, job = completedJob, order = state.order}
              storage.save()
            end
            local before = robot.count(itemSlot)
            inv.dropIntoSlot(side, slot)
            count = count + before - robot.count(itemSlot)
          end
        end
        assert(robot.count(itemSlot) == 0, "Промежуточный сундук заполнен. Семена остались в роботе")
      end
      return count
    end)
  end

  function storage.returnSeed(itemSlot, packet)
    if robot.count(itemSlot) > 0 then storeSeeds({itemSlot}, packet, nil) end
  end

  function storage.pendingSeeds()
    return pending
  end

  function storage.usedSeed(slot)
    if robot.count(slot) == 0 then pending[slot] = nil end
  end

  function storage.quarantine(slot)
    pending[slot], rejected[slot] = nil, true
  end

  function storage.flush()
    local batches, byBatch = {}, {}
    for slot, batch in pairs(pending) do
      if robot.count(slot) > 0 then
        local slots = byBatch[batch]
        if not slots then
          slots = {}
          byBatch[batch] = slots
          batches[#batches + 1] = batch
        end
        slots[#slots + 1] = slot
      end
    end
    local resultCount = 0
    for _, batch in ipairs(batches) do
      local slots = byBatch[batch]
      local count = storeSeeds(slots, batch, batch.job)
      for _, slot in ipairs(slots) do pending[slot] = nil end
      if batch.job then resultCount = resultCount + count end
    end
    local waste = {}
    for _, item in ipairs(loose()) do waste[#waste + 1] = item.slot end
    unload(waste)
    return resultCount
  end

  function storage.collect(crop, completedJob)
    -- Сбор одной операции завершается до следующего удара по культуре.
    os.sleep(config.pickupDelay)
    if not drainVacuum(crop ~= nil) then
      print("Сбор не поместился в инвентарь, пакет отправлен в МЭ")
      crop = nil
    end
    local seedSlots = {}
    for _, item in ipairs(loose()) do
      if crop and item.name == config.seed and not rejected[item.slot] then
        seedSlots[#seedSlots + 1] = item.slot
      else
        rejected[item.slot] = true
      end
    end
    if #seedSlots > 1 then
      robot.select(seedSlots[1])
      for index = 2, #seedSlots do
        if not robot.compareTo(seedSlots[index], true) then
          print("Смешанный пакет из вакуумного сундука отправлен в МЭ")
          for _, slot in ipairs(seedSlots) do rejected[slot] = true end
          seedSlots = {}
          break
        end
      end
    end
    if #seedSlots == 0 then return 0 end
    local batch = {id = crop.id, gr = crop.gr, ga = crop.ga, re = crop.re, job = completedJob, order = state.order + 1}
    local count = 0
    for _, slot in ipairs(seedSlots) do
      pending[slot] = batch
      count = count + robot.count(slot)
    end
    return count
  end

  return storage
end
]=],
  ["lower.lua"] = [=[
local farm = dofile("/home/ore_farm/common.lua")
local config = farm.config
local mode, host = ...
local chargePath = "/home/ore_farm/lower-charge-distance"

if mode == "charge" then
  farm.chargeSettings(chargePath, true, false, true)
  return
end

assert(mode == "observe" or mode == "once" or mode == "run",
  "Режимы: charge | observe|once|run АДРЕС_МОДЕМА_ПК")
local chargeOffset = mode ~= "observe" and farm.chargeSettings(chargePath, false, false, true) or nil
local scan = farm.client(host)
local machine = farm.robot()
local robot, up = machine.robot, machine.sides.up
local air = "minecraft:air"

local rechargeIfLow = farm.recharger(machine, chargeOffset, "/home/ore_farm/lower-charge.log")

-- Блоки, поставленные ранней версией, можно снять, но они больше не используются как опоры.
local managed = {{name = "minecraft:iron_block"}, {name = "minecraft:gold_block"}}
for _, target in pairs(config.targets) do
  for _, block in ipairs(target.blocks or {}) do managed[#managed + 1] = block end
end

local lastMessage, knownBlocks = {}, {}
local function report(cell, message)
  if lastMessage[cell] ~= message then
    print(("%d: %s"):format(cell, message))
    lastMessage[cell] = message
  end
end

local function matches(block, allowed)
  return block and block.name == allowed.name and (allowed.damage == nil or allowed.damage == block.damage)
end

local function accepted(block, choices)
  for _, allowed in ipairs(choices) do
    if matches(block, allowed) then return true end
  end
  return false
end

local function above()
  local name, damage = machine.block(up)
  return {name = name, damage = damage}
end

local function blockLabel(block)
  return block.damage and block.damage ~= 0 and (block.name .. " [" .. block.damage .. "]") or block.name
end

local function labels(blocks)
  local names = {}
  for index, block in ipairs(blocks) do names[index] = blockLabel(block) end
  return table.concat(names, " / ")
end

local function service(cell)
  local sampled, reason = scan(cell)
  local target = sampled and config.targets[sampled.id]
  if mode == "observe" then
    machine.go(cell)
    local crop = sampled and (sampled.id == "" and "пусто" or sampled.id) or tostring(reason)
    local needs = target and target.blocks and labels(target.blocks) or "—"
    local approval = sampled and sampled.approved and "подтверждён" or "без подтверждения"
    return report(cell, ("%s, %s, сверху %s, нужно %s"):format(crop, approval, blockLabel(above()), needs))
  end
  if not sampled then return report(cell, tostring(reason)) end
  if sampled.size < 1 or not target or not target.blocks then return end
  if not sampled.approved then return end

  if accepted(knownBlocks[cell], target.blocks) then return end
  local wanted
  for _, choice in ipairs(target.blocks) do
    if machine.selectItem(choice.name, 1, choice.damage) then
      wanted = choice
      break
    end
  end
  if not wanted then return report(cell, "нет в инвентаре " .. labels(target.blocks)) end

  machine.go(cell)
  local block = above()
  knownBlocks[cell] = block
  if accepted(block, target.blocks) then
    lastMessage[cell] = nil
    return
  end
  if block.name ~= air and not accepted(block, managed) then
    return report(cell, "пропускаю неизвестный опорный блок " .. blockLabel(block))
  end

  local currentBlock = above()
  if currentBlock.name ~= block.name or currentBlock.damage ~= block.damage then
    return report(cell, "блок сверху изменился")
  end
  local function stillApproved()
    local current = scan(cell)
    return current and current.approved and current.id == sampled.id and current.size >= sampled.size
      and current.gr == sampled.gr and current.ga == sampled.ga and current.re == sampled.re
  end
  if block.name ~= air then
    if not stillApproved() then return end
    robot.swingUp(up)
    knownBlocks[cell] = above()
    if knownBlocks[cell].name ~= air then return report(cell, "не удалось снять " .. blockLabel(block)) end
  end
  if not machine.selectItem(wanted.name, 1, wanted.damage) then
    return report(cell, "пропал блок " .. blockLabel(wanted))
  end
  if not stillApproved() then return end
  local placed, failure = robot.placeUp()
  knownBlocks[cell] = above()
  if not matches(knownBlocks[cell], wanted) then
    return report(cell, "блок не установлен: " .. tostring(failure or placed))
  end
  report(cell, sampled.id .. " → " .. blockLabel(wanted))
end

repeat
  for _, cell in ipairs(config.route) do
    rechargeIfLow()
    service(cell)
    os.sleep(0.1)
  end
  rechargeIfLow()
  machine.home()
  rechargeIfLow()
  if mode == "run" then os.sleep(3) end
until mode ~= "run"
]=],
}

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
