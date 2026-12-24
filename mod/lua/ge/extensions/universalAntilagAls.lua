-- Universal Anti-Lag System (ALS) - Game Engine Helper Extension
local M = {}

local function onExtensionLoaded()
  log("I", "universalAntilagAls", "Universal Anti-Lag System (ALS) GE helper loaded.")
end

local function onModManagerReady()
  if core_input_bindings and core_input_bindings.forceRefresh then
    core_input_bindings.forceRefresh(0.1)
  end
end

M.onExtensionLoaded = onExtensionLoaded
M.onModManagerReady = onModManagerReady

return M
