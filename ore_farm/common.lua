local component = require("component")
local computer = require("computer")
local event = require("event")
local config = dofile("/home/ore_farm/config.lua")
local farm = {config = config}

function farm.cropName(id)
  local name = id:lower():gsub("^ic2:", "")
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

  -- Как в stickyreed.lua: с парковки направление 0 смотрит на клетку 8.
  local function face(direction)
    local turns = (direction - facing) % 4
    if turns == 3 then
      assert(robot.turnLeft())
      facing = (facing + 3) % 4
    else
      for _ = 1, turns do
        assert(robot.turnRight())
        facing = (facing + 1) % 4
      end
    end
  end

  local function move()
    local ok, reason = robot.forward()
    assert(ok, ("Остановился на ряду %d, колонке %d, направление %d: %s")
      :format(row, col, facing, tostring(reason)))
  end

  local function go(targetRow, targetCol)
    if row ~= targetRow then
      local step = row < targetRow and 1 or -1
      face(step == 1 and 2 or 0)
      while row ~= targetRow do
        move()
        row = row + step
      end
    end
    if col ~= targetCol then
      local step = col < targetCol and 1 or -1
      face(step == 1 and 1 or 3)
      while col ~= targetCol do
        move()
        col = col + step
      end
    end
  end

  function machine.go(cell)
    go(farm.position(cell))
  end

  function machine.home()
    go(row, 2)
    go(4, 2)
    face(0)
  end

  function machine.toCharger(distance)
    machine.home()
    go(4, 2 - distance)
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
