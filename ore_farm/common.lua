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
