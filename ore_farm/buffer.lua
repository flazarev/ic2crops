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
      if count > 0 then
        print(("В сундук: %s %d/%d/%d, семян=%d"):format(batch.id, batch.gr, batch.ga, batch.re, count))
      end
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
