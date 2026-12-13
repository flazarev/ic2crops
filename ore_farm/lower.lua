local farm = dofile("/home/ore_farm/common.lua")
local computer = require("computer")
local config = farm.config
local mode, host = ...
local chargePath = "/home/ore_farm/lower-charge-distance"

local function steps(value)
  return value and value:match("^%s*%d+%s*$") and tonumber(value)
end

if mode == "charge" then
  io.write("Сколько блоков ехать налево от парковки до позиции зарядки? ")
  local input = io.read("*l")
  if not input or not input:find("%S") then return end
  local distance = steps(input)
  assert(distance and distance > 0 and distance < math.huge, "Введи целое положительное число блоков")
  local file = assert(io.open(chargePath, "w"))
  assert(file:write(input, "\n"))
  assert(file:flush())
  file:close()
  print(("Сохранено: налево от парковки, %s блоков. Порог зарядки — ниже 30%%."):format(tostring(distance)))
  return
end

assert(mode == "observe" or mode == "once" or mode == "run",
  "Режимы: charge | observe|once|run АДРЕС_МОДЕМА_ПК")
local distance
if mode ~= "observe" then
  local file = io.open(chargePath, "r")
  if file then
    distance = steps(file:read("*l"))
    file:close()
    assert(distance and distance > 0 and distance < math.huge, "Настрой расстояние через lower.lua charge")
  end
end
local scan = farm.client(host)
local machine = farm.robot()
local robot, up = machine.robot, machine.sides.up
local air = "minecraft:air"

local function rechargeIfLow()
  if not distance then return end
  local capacity = computer.maxEnergy()
  if computer.energy() >= capacity * 0.30 then return end

  print(("Заряд ниже 30%%. Еду к заряднику: %s блоков налево от парковки."):format(tostring(distance)))
  machine.toCharger(distance)
  local best = computer.energy()
  local progressAt = computer.uptime()
  while computer.energy() < capacity * 0.95 do
    os.sleep(2)
    local energy = computer.energy()
    if energy > best then
      best, progressAt = energy, computer.uptime()
    end
    assert(computer.uptime() - progressAt < 60,
      "Заряд не растёт. Робот у зарядника, проверь питание и расстояние")
  end
  machine.home()
  print("Робот зарядился и вернулся на парковку")
end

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
  machine.home()
  rechargeIfLow()
  if mode == "run" then os.sleep(3) end
until mode ~= "run"
