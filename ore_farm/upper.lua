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
assert(mode == "select" or mode == "check" or mode == "observe" or mode == "once" or mode == "run",
  "Режимы: select | charge | check|observe АДРЕС_ПК | once|run АДРЕС_ПК [СТАДИЯ_СБОРА]")

local machine = farm.robot()
local robot, sides, inventory = machine.robot, machine.sides, machine.inventory
local down = sides.down
local air, farmland, tallGrass = "minecraft:air", "minecraft:farmland", "minecraft:tallgrass"
local working = mode == "run" or mode == "once" or mode == "observe"
local distance = working and farm.chargeSettings(chargePath, false, true) or nil
local rechargeIfLow = farm.recharger(machine, distance, "/home/ore_farm/upper-charge.log")

local function strong(crop)
  return farm.goodGenes(crop.gr, crop.ga, crop.re)
end

local function rejection(crop)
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

local storage, state
if mode ~= "observe" and mode ~= "check" then
  storage = dofile("/home/ore_farm/buffer.lua")(machine, config, farm.isHoe)
  state = storage.state
  if state.queue then
    state.target = state.queue[1]
    state.started = state.target and state.active == state.target.id and state.started or false
    state.queue, state.active = nil, nil
  end
  state.nextJob = state.nextJob or 0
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
    if id ~= config.starter then entries[#entries + 1] = id end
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
  assert(id and config.targets[id] and id ~= config.starter, "Укажи имя или номер из списка")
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
        or rejection(crop) or "оставить до зрелости"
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

local function protectedCrop(crop)
  return rejection(crop) == nil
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
  if protectedCrop(crop) and crop.size < harvestStage(crop.id) then
    print(("Клетка %d: оставляю подходящий росток %s до зрелости"):format(cell, crop.id))
    return
  end
  local revoked = scan(cell, "revoke")
  if not revoked or not same(revoked, crop) or revoked.size < expected.size then return end
  -- Решение о ранней отбраковке сверяем по общему списку, а не по рабочей культуре.
  if discardReason and not rejection(revoked) then return end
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
    or result and "результат" or "сбор"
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
  local suitableParent = protectedCrop(previous)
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

print("Рабочая культура: " .. state.target.id .. ". Отбор ростков по общему списку.")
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
local function parentBeds()
  local beds = {}
  for _, cell in ipairs(config.parents) do beds[cell] = scan(cell) end
  return beds
end

local function replaceCorner(beds)
  local center = beds[config.center]
  if not center or center.id ~= state.target.id or center.size < 1 or not strong(center) then return false end
  local _, available = choose(function(seed) return seed.id == state.target.id end)
  if not available then
    cornerWaiting = nil
    return false
  end
  local blocked, missing
  for _, cell in ipairs(config.parents) do
    if not beds[cell] then missing = true; break end
  end
  for priority = 1, 3 do
    for _, cell in ipairs(config.parents) do
      local parent = beds[cell]
      local rank = parent and ((parent.id == "" or parent.id == "weed") and 1
        or parent.id ~= state.target.id and 2 or 3)
      if cell ~= config.center and rank == priority then
        local slot, packet, held = choose(function(seed)
          return seed.id == state.target.id and (rank < 3 or improves(seed, parent))
        end)
        if slot then
          if missing and parent.id ~= "" then
            blocked = blocked or "датчик одного из родителей пока недоступен"
          elseif pendingRepair[cell] then
            blocked = blocked or ("жду восстановления клетки " .. cell)
          elseif protectedCrop(parent) and parent.size < harvestStage(parent.id) then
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
  local reason = blocked or "нет угла, где это семя улучшит родителя без ухудшения других генов"
  if reason ~= cornerWaiting then
    print("Семя остаётся в буфере: " .. reason)
    cornerWaiting = reason
  end
  return false
end

local function plantWorkingSeed()
  if not choose(function(seed) return seed.id == state.target.id end) then return false end
  local beds = parentBeds()
  if state.started then return replaceCorner(beds) end
  if beds[config.center] then startCulture(beds) end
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
    if protectedCrop(crop) and crop.size >= 1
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
      local reason = rejection(crop)
      if reason or crop.size >= harvestStage(crop.id) then
        local result = active and isResult(crop) and state.target.job or nil
        local collected = cut(cell, crop, not reason, result, reason)
        if result and collected and collected > 0 and storage.flush() > 0 then
          finishCulture(crop)
          return
        end
        if active and not result and collected and collected > 0 and not replaced then
          replaced = plantWorkingSeed()
        end
      end
    end
  end

  if not replaced then plantWorkingSeed() end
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
