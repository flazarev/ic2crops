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
    cyprium = {label = "медь", stage = 4, blocks = {
      {name = "IC2:blockOreCopper"}, {name = "ThermalFoundation:Ore", damage = 0},
    }},
    stagnium = {label = "олово", stage = 4, blocks = {
      {name = "IC2:blockOreTin"}, {name = "ThermalFoundation:Ore", damage = 1},
    }},
    plumbiscus = {label = "свинец", stage = 4, blocks = {
      {name = "IC2:blockOreLead"}, {name = "ThermalFoundation:Ore", damage = 3},
    }},
    shining = {label = "серебро", stage = 5, blocks = {{name = "ThermalFoundation:Ore", damage = 2}}},
    coffee = {label = "кофе", stage = 5},
    hops = {label = "хмель", stage = 7},
  },
}
