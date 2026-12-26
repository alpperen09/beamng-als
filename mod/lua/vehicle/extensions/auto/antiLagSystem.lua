-- Universal Anti-Lag System (ALS) for BeamNG.drive
-- Works across stock & modded turbocharged vehicles (plus 2-Step Launch Control on NA/SC engines)
-- Zero game file overrides; integrates natively with BeamNG powertrain, turbocharger, thermals, audio, QuickAccess & UI.

local M = {}

local max = math.max
local min = math.min
local abs = math.abs
local floor = math.floor
local ceil = math.ceil
local random = math.random

local RPM_TO_AV = 0.104719755
local AV_TO_RPM = 9.549296596425384
local PSI_TO_PA = 6894.757293178
local PA_TO_PSI = 0.00014503773773

-- Throttle-mapped spool curve for U (Hold/Rolling) & Shift+U (2-Step Launch):
-- <= 20% throttle is a lower deadzone (zero ALS boost); 20%..100% scales smoothly up to near-max boost.
local THROTTLE_DEADZONE = 0.20
local MAX_LAUNCH_BOOST_FRAC = 0.975
local MAX_ROLLING_BOOST_FRAC = 0.980

local function computeThrottleBoostRatio(pedal, maxBoostFrac)
  if pedal <= (THROTTLE_DEADZONE + 0.002) then
    return 0.0, 0.0
  end
  local norm = clamp((pedal - THROTTLE_DEADZONE) / (1.0 - THROTTLE_DEADZONE), 0.0, 1.0)
  return norm * maxBoostFrac, norm
end

-- Operating modes
local MODES = {
  off = {
    id = "off",
    index = 0,
    label = "OFF",
    shortLabel = "OFF",
    boostRatio = 0.0,
    minRpmRatio = 0.35,
    armRpmRatio = 0.50,
    armThrottle = 0.50,
    armTime = 0.50,
    disarmRpmRatio = 0.30,
    disarmThrottle = 0.25,
    disarmTime = 3.0,
    maxActiveThrottle = 0.0,
    minActiveBrake = 1.0,
    minWheelSpeed = 1.0,
    alwaysArmed = false,
    shiftAls = false,
    bangIntervalMin = 0.20,
    bangIntervalMax = 0.35,
    flameIntensity = 0,
    volumeMult = 0.0,
    heatRate = 0.0,
    fuelRate = 0.0,
    maxContinuousTime = 999.0,
    cooldownTime = 1.0,
    liftCutTime = 0.0
  },
  street = {
    id = "street",
    index = 1,
    label = "STREET (Mild)",
    shortLabel = "STREET",
    boostRatio = 0.56,
    minRpmRatio = 0.30,
    armRpmRatio = 0.40,
    armThrottle = 0.40,
    armTime = 0.30,
    disarmRpmRatio = 0.27,
    disarmThrottle = 0.25,
    disarmTime = 4.5,
    maxActiveThrottle = 0.14,
    minActiveBrake = 0.22,
    minWheelSpeed = 1.5,
    alwaysArmed = false,
    shiftAls = true,
    bangIntervalMin = 0.115,
    bangIntervalMax = 0.240,
    flameIntensity = 1,
    volumeMult = 0.82,
    heatRate = 18.0,
    fuelRate = 4500.0,
    maxContinuousTime = 40.0,
    cooldownTime = 2.0,
    liftCutTime = 0.0
  },
  sport = {
    id = "sport",
    index = 2,
    label = "SPORT (Track)",
    shortLabel = "SPORT",
    boostRatio = 0.78,
    minRpmRatio = 0.25,
    armRpmRatio = 0.30,
    armThrottle = 0.28,
    armTime = 0.12,
    disarmRpmRatio = 0.22,
    disarmThrottle = 0.20,
    disarmTime = 6.0,
    maxActiveThrottle = 0.18,
    minActiveBrake = 0.18,
    minWheelSpeed = 1.0,
    alwaysArmed = false,
    shiftAls = true,
    bangIntervalMin = 0.068,
    bangIntervalMax = 0.140,
    flameIntensity = 2,
    volumeMult = 1.0,
    heatRate = 42.0,
    fuelRate = 9000.0,
    maxContinuousTime = 30.0,
    cooldownTime = 2.5,
    liftCutTime = 0.035
  },
  rally = {
    id = "rally",
    index = 3,
    label = "RALLY (Full WRC)",
    shortLabel = "RALLY",
    boostRatio = 0.95,
    minRpmRatio = 0.21,
    armRpmRatio = 0.24,
    armThrottle = 0.20,
    armTime = 0.05,
    disarmRpmRatio = 0.18,
    disarmThrottle = 0.15,
    disarmTime = 10.0,
    maxActiveThrottle = 0.24,
    minActiveBrake = 0.12,
    minWheelSpeed = 0.6,
    alwaysArmed = true,
    shiftAls = true,
    bangIntervalMin = 0.042,
    bangIntervalMax = 0.092,
    flameIntensity = 3,
    volumeMult = 1.18,
    heatRate = 75.0,
    fuelRate = 15000.0,
    maxContinuousTime = 22.0,
    cooldownTime = 2.8,
    liftCutTime = 0.045
  }
}

local MODE_ORDER = {"street", "sport", "rally"}

-- Module state
local engines = {} -- list of inspected combustion engine contexts
local primaryCtx = nil
local nativeAntilagControllers = {}
local hasCombustionEngine = false
local hasTurboEngine = false
local initialized = false
local hasBuiltQuickAccess = false
local needsPostResetSync = false

-- User-controlled settings (preserved across vehicle Reset 'R')
local isEnabled = false
local selectedModeId = "sport" -- default active mode when user presses G
local launchControlEnabled = false
local launchRPM = 4000
local launchRPMMin = 2000
local launchRPMMax = 7500
local manualHoldActive = false
local rollingLockAV = nil

-- Live runtime state
local currentState = "off" -- off, standby, armed, active, launch, rolling, manual, cooldown, noturbo
local isArmed = false
local armTimer = 0
local disarmTimer = 0
local continuousTimer = 0
local cooldownTimer = 0
local shiftAlsTimer = 0
local prevThrottle = 0
local prevGearIndex = 0
local sparkCutArmed = false
local sparkCutTargetAV = 0
local sparkCutHysteresisAV = 150 * RPM_TO_AV
local sparkCutLatched = false
local sparkCutMinOnTimer = 0
local sparkCutJustFired = false

-- Audio/Visual timers & particle telemetry counters
local bangTimer = 0
local doubleBangPending = false
local doubleBangTimer = 0
local dieselSmokeTimer = 0
local flameBurstCount = 0
local smokeBurstCount = 0

-- UI broadcast throttle
local uiBroadcastTimer = 0
local uiBroadcastInterval = 0.065
local statePayload = {}

-- Helpers: safe upvalue inspection on LuaJIT functions
local function findUpvalues(fn, wantedNames)
  local found = {}
  if type(fn) ~= "function" or not debug or not debug.getupvalue then
    return found
  end
  local i = 1
  while true do
    local name, val = debug.getupvalue(fn, i)
    if not name then
      break
    end
    if wantedNames[name] then
      found[name] = {index = i, value = val}
    end
    i = i + 1
  end
  return found
end

local function getUpvalue(fn, idx)
  if not fn or not idx or not debug or not debug.getupvalue then
    return nil
  end
  local _, val = debug.getupvalue(fn, idx)
  return val
end

-- Invert turbo.turboPressureCurve to find exact turbine RPM for a target boost (PSI)
local function findTurboRPMForPSI(turboTable, maxTurboRPM, targetPSI)
  if not turboTable or not turboTable.turboPressureCurve then
    return maxTurboRPM * 0.70
  end
  local curve = turboTable.turboPressureCurve
  local step = max(200, floor(maxTurboRPM / 250))
  local bestRPM = maxTurboRPM * 0.70
  local foundBracket = false

  for rpm = 0, floor(maxTurboRPM), step do
    local p = curve[rpm]
    if p and p >= targetPSI then
      local low = max(0, rpm - step)
      local high = rpm
      -- Refine inside bracket
      for r = low, high, 50 do
        local pr = curve[r]
        if pr and pr >= targetPSI then
          bestRPM = r
          foundBracket = true
          break
        end
      end
      if not foundBracket then
        bestRPM = rpm
        foundBracket = true
      end
      break
    end
  end

  if not foundBracket then
    bestRPM = maxTurboRPM * 0.92
  end

  return clamp(bestRPM, 0, maxTurboRPM * 0.99)
end

-- Robust diesel engine detection (handles stock vehicles and community diesel mods)
local function detectDieselEngine(engine)
  local req = type(engine.requiredEnergyType) == "string" and string.lower(engine.requiredEnergyType) or ""
  if req == "diesel" then
    return true
  end
  local jdata = (v and v.data and engine.name and v.data[engine.name]) or {}
  local jReq = type(jdata.requiredEnergyType) == "string" and string.lower(jdata.requiredEnergyType) or ""
  if jReq == "diesel" then
    return true
  end
  if energyStorage and engine.registeredEnergyStorages then
    for _, sName in ipairs(engine.registeredEnergyStorages) do
      local st = energyStorage.getStorage(sName)
      if st and type(st.energyType) == "string" and string.lower(st.energyType) == "diesel" then
        return true
      end
    end
  end
  return false
end

-- Pick best afterfire sound events for this engine
local function resolveAfterFireSounds(engine)
  local jdata = (v and v.data and engine.name and v.data[engine.name]) or {}
  local single = jdata.instantAfterFireSound
  local multi = jdata.sustainedAfterFireSound
  local shift = jdata.shiftAfterFireSound

  -- Fallback to verified built-in BeamNG afterfire audio profiles if jbeam omitted them
  if not single or single == "" then
    single = "event:>Vehicle>Afterfire>i4_01>single"
  end
  if not multi or multi == "" then
    multi = "event:>Vehicle>Afterfire>i4_01>multi"
  end
  if not shift or shift == "" then
    shift = "event:>Vehicle>Afterfire>i4_01>shift"
  end

  return {
    single = single,
    multi = multi,
    shift = shift,
    baseSingleVol = jdata.instantAfterFireVolumeCoef or 1.0,
    baseMultiVol = jdata.sustainedAfterFireVolumeCoef or 0.85,
    baseShiftVol = jdata.shiftAfterFireVolumeCoef or 1.0
  }
end

local WANTED_FIXED_UPVALUES = {
  antilagMaxPower = true,
  backPressureCoef = true,
  frictionCoef = true,
  wearFrictionCoef = true,
  damageFrictionCoef = true,
  damageExhaustPowerCoef = true,
  exhaustPower = true,
  invTurboInertia = true,
  maxTurboAV = true,
  maxExhaustPower = true,
  wastegateTargetBoost = true,
  turbo = true,
  curTurboAV = true,
  turboPressure = true,
  turboPressureRaw = true,
  wastegateFactor = true,
  bovEngaged = true
}

local WANTED_GFX_UPVALUES = {
  maxWastegateLimit = true,
  maxWastegateStart = true,
  maxTurboPressure = true,
  wastegateStartPerGear = true,
  wastegateRangePerGear = true,
  wastegateOffset = true,
  turboDamageThresholdTemperature = true
}

-- Inspect current turbocharger state and ensure calibrated maxAntilagPower is present.
-- Preserves any external mod's turbo tune (e.g. ECU stage tuners, boost-by-gear tables, wastegate offsets).
local function calibrateTurboContext(ctx, forceReinit)
  local engine = ctx.engine
  local tc = engine and engine.turbocharger
  if not tc or not tc.isExisting then
    ctx.hasTurbo = false
    return
  end

  ctx.hasTurbo = true
  ctx.fnFixed = tc.updateFixedStep
  ctx.fnGFX = tc.updateGFX

  local uvFixed = findUpvalues(ctx.fnFixed, WANTED_FIXED_UPVALUES)
  local uvGFX = findUpvalues(ctx.fnGFX, WANTED_GFX_UPVALUES)
  ctx.upvalues.fixed = uvFixed
  ctx.upvalues.gfx = uvGFX

  local turboTable = (uvFixed.turbo and uvFixed.turbo.value) or (v and v.data and v.data.turbocharger)
  ctx.turboTable = turboTable

  local maxTurboAV = (uvFixed.maxTurboAV and uvFixed.maxTurboAV.value) or 10000
  ctx.maxTurboAV = max(maxTurboAV, 100)
  ctx.maxTurboRPM = ctx.maxTurboAV * AV_TO_RPM

  local backPressureCoef = (uvFixed.backPressureCoef and uvFixed.backPressureCoef.value) or (turboTable and turboTable.backPressureCoef) or 0.0005
  local frictionCoef = (uvFixed.frictionCoef and uvFixed.frictionCoef.value) or (turboTable and turboTable.frictionCoef) or 0.01
  local invTurboInertia = (uvFixed.invTurboInertia and uvFixed.invTurboInertia.value)
    or (1 / max(0.000003 * (((turboTable and turboTable.inertia) or 1) * 100) * 2.5, 1e-9))

  ctx.backPressureCoef = backPressureCoef
  ctx.frictionCoef = frictionCoef

  -- Find actual maximum pressure this turbo's pressurePSI curve can deliver
  local maxCurvePSI = 0
  if turboTable and type(turboTable.pressurePSI) == "table" then
    for i = 1, #turboTable.pressurePSI do
      local pt = turboTable.pressurePSI[i]
      if pt and pt[2] and pt[2] > maxCurvePSI then
        maxCurvePSI = pt[2]
      end
    end
  end
  ctx.maxCurvePSI = maxCurvePSI

  -- Find true highest wastegate target across all gears (handles both scalar and per-gear tables!)
  local highestWgPSI = 0
  if turboTable and type(turboTable.wastegateStart) == "table" then
    for k, sVal in pairs(turboTable.wastegateStart) do
      if type(sVal) == "number" then
        local lVal = (type(turboTable.wastegateLimit) == "table" and turboTable.wastegateLimit[k])
          or (type(turboTable.wastegateLimit) == "number" and turboTable.wastegateLimit)
          or (sVal + 0.01)
        local mid = (sVal + lVal) * 0.5
        if mid > highestWgPSI then highestWgPSI = mid end
      end
    end
  elseif turboTable and type(turboTable.wastegateStart) == "number" then
    local sVal = turboTable.wastegateStart
    local lVal = (type(turboTable.wastegateLimit) == "number" and turboTable.wastegateLimit) or (sVal + 0.01)
    highestWgPSI = (sVal + lVal) * 0.5
  end

  if highestWgPSI <= 0 then
    local wgStartPa = uvGFX.maxWastegateStart and uvGFX.maxWastegateStart.value
    local wgLimitPa = uvGFX.maxWastegateLimit and uvGFX.maxWastegateLimit.value
    local nominalPa
    if type(wgStartPa) == "number" and wgStartPa > 0 and type(wgLimitPa) == "number" and wgLimitPa > 0 then
      nominalPa = (wgStartPa + wgLimitPa) * 0.5
    else
      nominalPa = wgLimitPa
        or (uvGFX.maxTurboPressure and uvGFX.maxTurboPressure.value)
        or ((electrics.values.turboBoostMax or 15) * PSI_TO_PA)
    end
    highestWgPSI = (nominalPa or (15 * PSI_TO_PA)) * PA_TO_PSI
  end

  -- Preserve any external wastegate offset (e.g. from ECU tuner mods) across tc.init()
  local savedWgOffsetPa
  if ctx.wgOverrideActive then
    savedWgOffsetPa = ctx.externalWgOffsetPa or 0
    ctx.wgOverrideActive = false
  else
    savedWgOffsetPa = (uvGFX.wastegateOffset and uvGFX.wastegateOffset.value) or 0
    ctx.externalWgOffsetPa = savedWgOffsetPa
  end
  local wgOffsetPSI = max(savedWgOffsetPa * PA_TO_PSI, 0)

  local maxWgPSI = max(highestWgPSI + wgOffsetPSI, 4.0)
  if maxCurvePSI > 4.0 then
    maxWgPSI = min(maxWgPSI, maxCurvePSI * 0.99)
  end
  ctx.maxWastegatePSI = maxWgPSI

  ctx.damageTempThreshold = (uvGFX.turboDamageThresholdTemperature and uvGFX.turboDamageThresholdTemperature.value)
    or (turboTable and turboTable.damageThresholdTemperature)
    or 1000

  local origPower = (uvFixed.antilagMaxPower and uvFixed.antilagMaxPower.value) or 0
  ctx.originalAntilagMaxPower = origPower

  -- Calculate exact turbine RPM for 100% nominal wastegate boost and exact steady-state drag power
  local fullBoostRPM = findTurboRPMForPSI(turboTable, ctx.maxTurboRPM, ctx.maxWastegatePSI)
  local fullBoostAV = fullBoostRPM * RPM_TO_AV
  local steadyDragPower = (fullBoostAV * fullBoostAV * backPressureCoef) + frictionCoef
  -- Inertia-aware spool power: guarantees fast ~0.50s spool from 0->100% on BOTH low-inertia (0.25) and heavy-inertia (14+) turbos
  local accelPowerNeeded = fullBoostAV / max(0.50 * 0.01 * invTurboInertia, 1e-6)
  local calibratedPower = max(steadyDragPower * 1.60, steadyDragPower + accelPowerNeeded, frictionCoef * 2.5, 45)
  calibratedPower = min(calibratedPower, max(steadyDragPower * 3.0, steadyDragPower + accelPowerNeeded * 1.3))
  ctx.calibratedAntilagMaxPower = max(origPower, calibratedPower)

  -- Centered PID trim around exact analytical feedforward (scales cleanly across 60k-250k RPM turbos)
  -- BeamNG PIDParallel: integralInCoef unwinds when error opposes integral; min/maxIntegral are in raw error*dt units
  local kp = clamp(1.15 / max(fullBoostAV * 0.20, 100), 0.00015, 0.015)
  local ki = kp * 0.45
  ctx.pid = newPIDParallel(kp, ki, 0.0, -0.55, 0.85, 3, 1, -0.25 / max(ki, 1e-6), 0.35 / max(ki, 1e-6))

  ctx.fullBoostRPM = fullBoostRPM
  ctx.fullBoostAV = fullBoostAV

  -- Sandbox-safe official turbocharger.init() injection:
  -- Sets calibrated maxAntilagPower while keeping every parameter of the current (stock or mod-tuned) turbo intact.
  -- When ALS is OFF, antilagCoef == 0 -> antilagPower == 0 (zero impact on normal driving).
  if (forceReinit or origPower < calibratedPower * 0.85) and turboTable and type(tc.init) == "function" then
    local patchedData = deepcopy(turboTable)
    patchedData.turboPressureCurve = nil
    patchedData.turboExhaustCurve = nil
    patchedData.turboEfficiencyCurve = nil
    patchedData.maxAntilagPower = ctx.calibratedAntilagMaxPower
    tc.init(engine, patchedData)

    if savedWgOffsetPa ~= 0 and type(tc.setWastegateOffset) == "function" then
      tc.setWastegateOffset(savedWgOffsetPa * PA_TO_PSI)
    end

    -- Refresh upvalue handles after re-init
    ctx.fnFixed = tc.updateFixedStep
    ctx.fnGFX = tc.updateGFX
    ctx.upvalues.fixed = findUpvalues(ctx.fnFixed, WANTED_FIXED_UPVALUES)
    ctx.upvalues.gfx = findUpvalues(ctx.fnGFX, WANTED_GFX_UPVALUES)
    ctx.turboTable = (ctx.upvalues.fixed.turbo and ctx.upvalues.fixed.turbo.value) or turboTable
    local verifiedPower = (ctx.upvalues.fixed.antilagMaxPower and ctx.upvalues.fixed.antilagMaxPower.value) or 0
    ctx.activeAntilagMaxPower = max(verifiedPower, 1)
    ctx.patchedPower = (verifiedPower >= ctx.calibratedAntilagMaxPower * 0.9)
    log("I", "antiLagSystem", string.format(
      "Turbo %s calibrated for Universal ALS: maxBoost=%.1f PSI, fullBoostRPM=%.0f, steadyDrag=%.1f, ALPower=%.1f (orig=%.1f, verified=%.1f)",
      ctx.name, ctx.maxWastegatePSI, fullBoostRPM, steadyDragPower, ctx.calibratedAntilagMaxPower, origPower, verifiedPower
    ))
  else
    ctx.activeAntilagMaxPower = max(origPower, 1)
    ctx.patchedPower = (origPower > 0)
    log("I", "antiLagSystem", string.format(
      "Turbo %s using native ALS power: maxBoost=%.1f PSI, fullBoostRPM=%.0f, steadyDrag=%.1f, ALPower=%.1f",
      ctx.name, ctx.maxWastegatePSI, fullBoostRPM, steadyDragPower, origPower
    ))
  end
end

-- Watchdog: detects if an external mod (e.g. ECU Tuner stage change) re-initialized turbocharger and wiped maxAntilagPower
local function syncTurboCalibrationIfChanged(ctx, dt)
  if not ctx.hasTurbo or not ctx.upvalues.fixed then
    return
  end
  ctx.recalCooldown = max((ctx.recalCooldown or 0) - dt, 0)
  if ctx.recalCooldown > 0 then
    return
  end

  local uvF = ctx.upvalues.fixed
  local liveTurboTable = uvF.turbo and getUpvalue(ctx.fnFixed, uvF.turbo.index)
  local liveAlMax = uvF.antilagMaxPower and getUpvalue(ctx.fnFixed, uvF.antilagMaxPower.index)

  local tableReplaced = (liveTurboTable ~= nil and liveTurboTable ~= ctx.turboTable)
  local powerWiped = (type(liveAlMax) == "number" and liveAlMax < max(ctx.calibratedAntilagMaxPower * 0.5, 10))

  if tableReplaced or powerWiped then
    ctx.recalCooldown = 0.35
    -- Sync updated engine maxRPM in case ECU tuner changed rev limiter too
    if ctx.engine and ctx.engine.maxRPM then
      ctx.maxRPM = ctx.engine.maxRPM
    end
    calibrateTurboContext(ctx, false)
  end
end

local function inspectEngine(engine)
  local ctx = {
    engine = engine,
    name = engine.name or "mainEngine",
    hasTurbo = false,
    idleRPM = engine.idleRPM or 800,
    maxRPM = engine.maxRPM or 6500,
    isDiesel = detectDieselEngine(engine),
    sounds = resolveAfterFireSounds(engine),
    pid = newPIDParallel(0.001, 0.0003, 0.0, -0.55, 0.85, 1, 3, -0.25, 0.35),
    antilagCoefSmoother = newTemporalSmoothing(22, 22),
    currentCoef = 0,
    targetBoostPSI = 0,
    currentBoostPSI = 0,
    currentTurboRPM = 0,
    maxWastegatePSI = 0,
    maxCurvePSI = 0,
    maxTurboAV = 1,
    maxTurboRPM = 100000,
    backPressureCoef = 0.0005,
    frictionCoef = 0.01,
    damageTempThreshold = 1000,
    originalAntilagMaxPower = 0,
    calibratedAntilagMaxPower = 0,
    activeAntilagMaxPower = 0,
    patchedPower = false,
    recalCooldown = 0,
    externalWgOffsetPa = 0,
    wgOverrideActive = false,
    lastBaseWgPSI = 0,
    upvalues = {}
  }

  if engine.turbocharger and engine.turbocharger.isExisting then
    calibrateTurboContext(ctx, false)
  end

  return ctx
end

local function setNativeControllersSuppressed(suppress)
  for _, ctrl in ipairs(nativeAntilagControllers) do
    if ctrl and ctrl.setAntilagState then
      if suppress then
        ctrl.setAntilagState("off")
      else
        ctrl.setAntilagState("idle")
      end
    end
  end
end

local function discoverSystems()
  engines = {}
  primaryCtx = nil
  nativeAntilagControllers = {}
  hasCombustionEngine = false
  hasTurboEngine = false

  local foundDevices = {}
  if powertrain and powertrain.getDevicesByCategory then
    local catDevices = powertrain.getDevicesByCategory("engine") or {}
    for _, dev in ipairs(catDevices) do
      if dev and dev.type == "combustionEngine" then
        table.insert(foundDevices, dev)
      end
    end
  end

  if #foundDevices == 0 and powertrain and powertrain.getDevice then
    local mainEng = powertrain.getDevice("mainEngine")
    if mainEng and mainEng.type == "combustionEngine" then
      table.insert(foundDevices, mainEng)
    end
  end

  for _, dev in ipairs(foundDevices) do
    local ctx = inspectEngine(dev)
    table.insert(engines, ctx)
    hasCombustionEngine = true
    if ctx.hasTurbo then
      hasTurboEngine = true
      if not primaryCtx or not primaryCtx.hasTurbo then
        primaryCtx = ctx
      end
    elseif not primaryCtx then
      primaryCtx = ctx
    end
  end

  -- Discover any factory BeamNG powertrainControl/antiLag controllers so we never fight them
  if controller and controller.getControllersByType then
    local list = controller.getControllersByType("powertrainControl/antiLag") or {}
    for _, ctrl in ipairs(list) do
      table.insert(nativeAntilagControllers, ctrl)
    end
  end

  -- Auto-calibrate sensible default 2-Step Launch RPM for this engine (supports low-RPM diesels too)
  if primaryCtx then
    local idle = primaryCtx.idleRPM
    local maxR = primaryCtx.maxRPM
    launchRPMMin = max(1000, floor((idle * 1.5) / 250) * 250)
    launchRPMMax = max(launchRPMMin + 500, floor((maxR * 0.85) / 250) * 250)
    local idealLaunch = idle + (maxR - idle) * 0.50
    launchRPM = clamp(floor((idealLaunch + 125) / 250) * 250, launchRPMMin, launchRPMMax)
  end

  initialized = true
end

local function getActiveMode()
  if not isEnabled then
    return MODES.off
  end
  return MODES[selectedModeId] or MODES.sport
end

local function notifyUser(msg, duration, category)
  if playerInfo and not playerInfo.firstPlayerSeated then
    return
  end
  guihooks.message(msg, duration or 2.5, category or "vehicle.universalAntiLag.status")
end

-- Emit continuous dark diesel soot stream (ZERO flame particles!)
local function emitDieselSootStream(ctx, intensity)
  local eng = ctx.engine
  local thermals = eng.thermals
  if not thermals or not thermals.exhaustEndNodes then
    return
  end

  local endNodes = thermals.exhaustEndNodes
  if #endNodes == 0 then
    return
  end

  local airspeed = electrics.values.airspeed or 0
  local lightSmoke = airspeed < 10 and 40 or 41
  local heavySmoke = airspeed < 10 and 42 or 43
  local emitted = false

  for _, n in ipairs(endNodes) do
    if n.finish and n.start and not obj:inWater(n.finish) then
      if intensity <= 1 then
        obj:addParticleByNodesRelative(n.finish, n.start, -6, lightSmoke, 0, 1)
      elseif intensity == 2 then
        obj:addParticleByNodesRelative(n.finish, n.start, -8, heavySmoke, 0, 1)
        obj:addParticleByNodesRelative(n.finish, n.start, -6, lightSmoke, 0, 1)
      else
        obj:addParticleByNodesRelative(n.finish, n.start, -11, heavySmoke, 0, 1)
        obj:addParticleByNodesRelative(n.finish, n.start, -7, heavySmoke, 0, 1)
        obj:addParticleByNodesRelative(n.finish, n.start, -9, lightSmoke, 0, 1)
      end
      emitted = true
    end
  end

  if emitted then
    smokeBurstCount = smokeBurstCount + 1
  end
end

-- Emit exhaust bangs & flames (gasoline) OR thick black diesel soot smoke with ZERO flames (diesel)
local function triggerExhaustBang(ctx, intensity, isShift, volumeScale)
  local eng = ctx.engine
  local thermals = eng.thermals
  if not thermals or not thermals.exhaustEndNodes then
    return
  end

  local endNodes = thermals.exhaustEndNodes
  if #endNodes == 0 then
    return
  end

  local airspeed = electrics.values.airspeed or 0
  local lightSmoke = airspeed < 10 and 40 or 41
  local heavySmoke = airspeed < 10 and 42 or 43
  local graySmoke = airspeed < 10 and 44 or 45

  if ctx.isDiesel then
    -- Diesel engines NEVER shoot flames: emit dense black diesel smoke + muffled hardcut/popcorn exhaust bark
    local sample = ctx.sounds.multi
    local baseVol = ctx.sounds.baseMultiVol or 0.85
    local emittedSmoke = false

    for _, n in ipairs(endNodes) do
      if n.finish and not obj:inWater(n.finish) then
        local muffling = n.afterFireMufflingCoef or 0.6
        local color = clamp(0.85 - muffling * 0.55, 0.25, 0.85)
        local vol = clamp((n.afterFireVolumeCoef or 1.0) * baseVol * (volumeScale or 1.0) * 0.72, 0.18, 1.05)
        local pitch = 0.72 + random() * 0.14
        obj:playSFXOnceCT(sample, n.finish, vol, pitch, color, 0)

        if n.start and intensity >= 1 then
          if intensity == 1 then
            obj:addParticleByNodesRelative(n.finish, n.start, -6, lightSmoke, 0, 1)
            obj:addParticleByNodesRelative(n.finish, n.start, -9, heavySmoke, 0, 1)
          elseif intensity == 2 then
            obj:addParticleByNodesRelative(n.finish, n.start, -7, heavySmoke, 0, 1)
            obj:addParticleByNodesRelative(n.finish, n.start, -12, heavySmoke, 0, 1)
            obj:addParticleByNodesRelative(n.finish, n.start, -10, lightSmoke, 0, 1)
          else
            obj:addParticleByNodesRelative(n.finish, n.start, -6, heavySmoke, 0, 1)
            obj:addParticleByNodesRelative(n.finish, n.start, -10, heavySmoke, 0, 1)
            obj:addParticleByNodesRelative(n.finish, n.start, -15, heavySmoke, 0, 1)
            obj:addParticleByNodesRelative(n.finish, n.start, -12, lightSmoke, 0, 1)
            obj:addParticleByNodesRelative(n.finish, n.start, -4, graySmoke, 0, 1)
          end
          emittedSmoke = true
        end
      end
    end

    if emittedSmoke then
      smokeBurstCount = smokeBurstCount + 1
    end
    return
  end

  -- Gasoline / Petrol engines: authentic gunshot/pop + flames scaled to intensity
  local sample = isShift and ctx.sounds.shift or (intensity >= 2 and ctx.sounds.single or ctx.sounds.multi)
  local baseVol = isShift and ctx.sounds.baseShiftVol or ctx.sounds.baseSingleVol
  local emittedFlame = false

  for _, n in ipairs(endNodes) do
    if n.finish and not obj:inWater(n.finish) then
      local muffling = n.afterFireMufflingCoef or 0.5
      local color = clamp(1.0 - muffling * 0.65, 0.35, 1.0)
      local vol = clamp((n.afterFireVolumeCoef or 1.0) * baseVol * (volumeScale or 1.0), 0.25, 1.5)
      local pitch = 0.90 + random() * 0.22
      obj:playSFXOnceCT(sample, n.finish, vol, pitch, color, 0)

      if n.start and intensity >= 1 then
        if intensity == 1 then
          if random() < 0.65 then
            obj:addParticleByNodesRelative(n.finish, n.start, -11, 62, 0, 1)
            obj:addParticleByNodesRelative(n.finish, n.start, -9, 64, 0, 1)
            emittedFlame = true
          end
        elseif intensity == 2 then
          obj:addParticleByNodesRelative(n.finish, n.start, -14, 61, 0, 1)
          obj:addParticleByNodesRelative(n.finish, n.start, -10, 62, 0, 1)
          obj:addParticleByNodesRelative(n.finish, n.start, -18, 63, 0, 1)
          obj:addParticleByNodesRelative(n.finish, n.start, -9, 64, 0, 1)
          obj:addParticleByNodesRelative(n.finish, n.start, -4, graySmoke, 0, 1)
          emittedFlame = true
        else
          obj:addParticleByNodesRelative(n.finish, n.start, -16, 61, 0, 1)
          obj:addParticleByNodesRelative(n.finish, n.start, -11, 62, 0, 1)
          obj:addParticleByNodesRelative(n.finish, n.start, -22, 63, 0, 1)
          obj:addParticleByNodesRelative(n.finish, n.start, -9, 64, 0, 1)
          obj:addParticleByNodesRelative(n.finish, n.start, -13, 65, 0, 1)
          obj:addParticleByNodesRelative(n.finish, n.start, -5, graySmoke, 0, 1)
          obj:addParticleByNodesRelative(n.finish, n.start, -3, graySmoke, 0, 1)
          emittedFlame = true
        end
      end
    end
  end

  if emittedFlame then
    flameBurstCount = flameBurstCount + 1
  end
end

-- Restore untouched stock/external-ECU wastegate offset whenever partial-throttle cap is not active
local function restoreWastegateOffset(ctx)
  if ctx and ctx.wgOverrideActive and ctx.engine and ctx.engine.turbocharger and type(ctx.engine.turbocharger.setWastegateOffset) == "function" then
    ctx.engine.turbocharger.setWastegateOffset((ctx.externalWgOffsetPa or 0) * PA_TO_PSI)
    ctx.wgOverrideActive = false
  end
end

-- Read un-overridden live base wastegate target (respects per-gear boost tables & external ECU offsets)
local function getLiveBaseWastegatePSI(ctx)
  local uvG = ctx.upvalues and ctx.upvalues.gfx
  if not ctx.wgOverrideActive and uvG and uvG.wastegateOffset then
    local liveOff = getUpvalue(ctx.fnGFX, uvG.wastegateOffset.index)
    if type(liveOff) == "number" then
      ctx.externalWgOffsetPa = liveOff
    end
  end

  local rawGearPSI = nil
  if uvG and uvG.wastegateStartPerGear then
    local wgStartPa = getUpvalue(ctx.fnGFX, uvG.wastegateStartPerGear.index)
    local wgRangePa = (uvG.wastegateRangePerGear and getUpvalue(ctx.fnGFX, uvG.wastegateRangePerGear.index)) or 0
    if type(wgStartPa) == "number" and wgStartPa > (1 * PSI_TO_PA) then
      rawGearPSI = (wgStartPa + (type(wgRangePa) == "number" and wgRangePa or 0) * 0.5) * PA_TO_PSI
    end
  end

  local wgPSI = ctx.maxWastegatePSI
  if rawGearPSI then
    wgPSI = max(rawGearPSI + (ctx.externalWgOffsetPa or 0) * PA_TO_PSI, 2.0)
  elseif not ctx.wgOverrideActive then
    local currentWgPa = ctx.upvalues.fixed and ctx.upvalues.fixed.wastegateTargetBoost and getUpvalue(ctx.fnFixed, ctx.upvalues.fixed.wastegateTargetBoost.index)
    if type(currentWgPa) == "number" and currentWgPa > (2 * PSI_TO_PA) then
      wgPSI = currentWgPa * PA_TO_PSI
    end
  elseif (ctx.lastBaseWgPSI or 0) > 2.0 then
    wgPSI = ctx.lastBaseWgPSI
  end

  if ctx.maxCurvePSI and ctx.maxCurvePSI > 4.0 then
    wgPSI = min(wgPSI, ctx.maxCurvePSI * 0.99)
  end
  ctx.lastBaseWgPSI = wgPSI
  return wgPSI, rawGearPSI
end

-- Compute live target turbo AV respecting per-gear wastegate limit if present
local function getTargetTurboAV(ctx, boostFraction)
  local wgPSI, rawGearPSI = getLiveBaseWastegatePSI(ctx)
  -- Cap just below wastegateTargetBoost (98.5%) so wastegateIntegral never winds up & causes boost sag/surge;
  -- allow smooth proportional targeting all the way down to 0 PSI just above the 20% throttle deadzone.
  local targetPSI = clamp(wgPSI * boostFraction, 0.0, wgPSI * 0.985)
  ctx.targetBoostPSI = targetPSI
  if targetPSI <= 0.05 then
    return 0, wgPSI, rawGearPSI
  end
  local targetRPM = findTurboRPMForPSI(ctx.turboTable, ctx.maxTurboRPM, targetPSI)
  return targetRPM * RPM_TO_AV, wgPSI, rawGearPSI
end

-- Update UI payload & broadcast to AntiLagHUD app
local function broadcastState(force)
  if not initialized then
    return
  end

  local mode = getActiveMode()
  local boostPSI = 0
  local maxBoostPSI = 0
  local targetBoostPSI = 0
  local turboRPM = 0
  local exhaustTemp = 0
  local turboTemp = 0
  local damageTemp = 1000
  local antilagCoef = 0

  if primaryCtx then
    local eng = primaryCtx.engine
    boostPSI = (electrics.values.turboBoost or 0)
    maxBoostPSI = primaryCtx.maxWastegatePSI or (electrics.values.turboBoostMax or 0)
    targetBoostPSI = primaryCtx.targetBoostPSI or 0
    turboRPM = primaryCtx.currentTurboRPM or 0
    antilagCoef = primaryCtx.currentCoef or 0
    if eng.thermals then
      exhaustTemp = eng.thermals.exhaustTemperature or 0
      turboTemp = exhaustTemp + (eng.thermals.coolantTemperature or 0) + (eng.thermals.oilTemperature or 0)
    end
    damageTemp = primaryCtx.damageTempThreshold or 1000
  end

  statePayload.hasCombustion = hasCombustionEngine
  statePayload.hasTurbo = hasTurboEngine
  statePayload.isDiesel = (primaryCtx and primaryCtx.isDiesel) or false
  statePayload.throttleDeadzone = THROTTLE_DEADZONE
  statePayload.flameBurstCount = flameBurstCount
  statePayload.smokeBurstCount = smokeBurstCount
  statePayload.isEnabled = isEnabled
  statePayload.mode = isEnabled and selectedModeId or "off"
  statePayload.modeLabel = mode.shortLabel
  statePayload.selectedMode = selectedModeId
  statePayload.state = currentState
  statePayload.launchEnabled = launchControlEnabled
  statePayload.launchRPM = launchRPM
  statePayload.launchRPMMin = launchRPMMin
  statePayload.launchRPMMax = launchRPMMax
  statePayload.manualHold = manualHoldActive
  statePayload.rollingRPM = rollingLockAV and floor(rollingLockAV * AV_TO_RPM) or 0
  statePayload.boostPSI = boostPSI
  statePayload.maxBoostPSI = maxBoostPSI
  statePayload.targetBoostPSI = targetBoostPSI
  statePayload.turboRPM = turboRPM
  statePayload.exhaustTemp = exhaustTemp
  statePayload.turboTemp = turboTemp
  statePayload.damageTemp = damageTemp
  statePayload.antilagCoef = antilagCoef
  statePayload.cooldownRemaining = cooldownTimer
  statePayload.thermalLoad = clamp(continuousTimer / max(mode.maxContinuousTime, 1), 0, 1)

  -- Export clean electrics channels for telemetry & gauges
  electrics.values.alsActive = (antilagCoef > 0.02)
  electrics.values.alsState = currentState
  electrics.values.alsMode = statePayload.mode
  electrics.values.alsLaunchEnabled = launchControlEnabled
  electrics.values.alsBoostTarget = targetBoostPSI

  if playerInfo and playerInfo.firstPlayerSeated then
    guihooks.trigger("AntiLagSystemState", statePayload)
  end
end

-- Public control API (invoked by input actions, UI App, QuickAccess, and tests)
local function setEnabled(enabled, silent)
  if not initialized then
    discoverSystems()
  end

  if enabled and not hasCombustionEngine then
    isEnabled = false
    currentState = "noturbo"
    if not silent then
      notifyUser("Anti-Lag: Bu aracta icten yanmali motor yok", 3)
    end
    broadcastState(true)
    return
  end

  if enabled and not hasTurboEngine then
    isEnabled = false
    currentState = "noturbo"
    if not silent then
      notifyUser("Anti-Lag: Bu aracta turbo yok! (2-Step Launch [Shift+U] kullanilabilir)", 3.5)
    end
    broadcastState(true)
    return
  end

  isEnabled = enabled and true or false
  if isEnabled then
    setNativeControllersSuppressed(true)
    local mode = getActiveMode()
    isArmed = mode.alwaysArmed
    armTimer = 0
    disarmTimer = 0
    cooldownTimer = 0
    currentState = isArmed and "armed" or "standby"
    if not silent then
      notifyUser(string.format("Anti-Lag: ACIK - %s (Hedef: ~%d%% Boost)", mode.label, floor(mode.boostRatio * 100)), 2.5)
    end
  else
    isArmed = false
    armTimer = 0
    disarmTimer = 0
    continuousTimer = 0
    cooldownTimer = 0
    if not launchControlEnabled and not manualHoldActive then
      setNativeControllersSuppressed(false)
    end
    for _, ctx in ipairs(engines) do
      restoreWastegateOffset(ctx)
      ctx.engine:setAntilagCoef(0)
      ctx.currentCoef = 0
      ctx.targetBoostPSI = 0
      ctx.pid:reset()
      ctx.antilagCoefSmoother:reset()
    end
    currentState = "off"
    if not silent then
      notifyUser("Anti-Lag: KAPALI", 2.0)
    end
  end

  broadcastState(true)
end

local function toggleEnabled(silent)
  setEnabled(not isEnabled, silent)
end

local function setMode(modeId, silent)
  if not initialized then
    discoverSystems()
  end

  if modeId == "off" then
    setEnabled(false, silent)
    return
  end

  if not MODES[modeId] then
    return
  end

  selectedModeId = modeId
  if not hasTurboEngine then
    if not silent then
      notifyUser("Anti-Lag: Bu aracta turbo yok!", 2.5)
    end
    broadcastState(true)
    return
  end

  if not isEnabled then
    setEnabled(true, silent)
  else
    local mode = getActiveMode()
    isArmed = mode.alwaysArmed or isArmed
    cooldownTimer = 0
    if not silent then
      notifyUser(string.format("Anti-Lag Modu: %s (Hedef: ~%d%% Boost)", mode.label, floor(mode.boostRatio * 100)), 2.5)
    end
    broadcastState(true)
  end
end

local function cycleMode(silent)
  if not initialized then
    discoverSystems()
  end

  if not hasTurboEngine then
    if not silent then
      notifyUser("Anti-Lag: Bu aracta turbo yok! (2-Step Launch [Shift+U] kullanilabilir)", 3.0)
    end
    broadcastState(true)
    return
  end

  if not isEnabled then
    -- Pressing Y while OFF turns ALS ON directly into STREET mode (or current mode)
    selectedModeId = MODE_ORDER[1]
    setEnabled(true, silent)
    return
  end

  local nextIdx = 1
  for i, id in ipairs(MODE_ORDER) do
    if id == selectedModeId then
      nextIdx = (i % #MODE_ORDER) + 1
      break
    end
  end
  setMode(MODE_ORDER[nextIdx], silent)
end

local function setLaunchControl(enabled, silent)
  if not initialized then
    discoverSystems()
  end

  if enabled and not hasCombustionEngine then
    launchControlEnabled = false
    if not silent then
      notifyUser("2-Step Launch: Bu aracta icten yanmali motor yok", 2.5)
    end
    broadcastState(true)
    return
  end

  launchControlEnabled = enabled and true or false
  if launchControlEnabled then
    if hasTurboEngine then
      setNativeControllersSuppressed(true)
    end
    if not silent then
      local tag = hasTurboEngine and "2-Step Launch Anti-Lag" or "2-Step Launch (NA)"
      notifyUser(string.format("%s: ACIK (%d RPM) - El Freni/Fren/Debriyaj + Gaz", tag, launchRPM), 3.0, "vehicle.universalAntiLag.launch")
    end
  else
    sparkCutArmed = false
    sparkCutLatched = false
    if not isEnabled and not manualHoldActive then
      setNativeControllersSuppressed(false)
    end
    if not silent then
      notifyUser("2-Step Launch: KAPALI", 2.0, "vehicle.universalAntiLag.launch")
    end
  end
  broadcastState(true)
end

local function toggleLaunchControl(silent)
  setLaunchControl(not launchControlEnabled, silent)
end

local function changeLaunchRPM(delta, silent)
  if not initialized then
    discoverSystems()
  end
  if not hasCombustionEngine then
    return
  end
  launchRPM = clamp(launchRPM + (delta or 0), launchRPMMin, launchRPMMax)
  if not silent then
    notifyUser(string.format("2-Step Launch Devri: %d RPM", launchRPM), 2.0, "vehicle.universalAntiLag.rpm")
  end
  broadcastState(true)
end

local function setLaunchRPM(rpm, silent)
  if not initialized then
    discoverSystems()
  end
  if not hasCombustionEngine or type(rpm) ~= "number" then
    return
  end
  launchRPM = clamp(floor((rpm + 125) / 250) * 250, launchRPMMin, launchRPMMax)
  if not silent then
    notifyUser(string.format("2-Step Launch Devri: %d RPM", launchRPM), 2.0, "vehicle.universalAntiLag.rpm")
  end
  broadcastState(true)
end

local function setManualHold(held)
  if not initialized then
    discoverSystems()
  end

  if held and not hasCombustionEngine then
    manualHoldActive = false
    notifyUser("Rolling Anti-Lag: Bu aracta icten yanmali motor yok", 2.0)
    return
  end

  manualHoldActive = held and true or false
  if manualHoldActive then
    if hasTurboEngine then
      setNativeControllersSuppressed(true)
    end
    -- Rolling lock RPM is captured in updateGFX only once driver throttle exceeds the 20% deadzone
    rollingLockAV = nil
  else
    rollingLockAV = nil
    if sparkCutArmed or sparkCutLatched then
      for _, ctx in ipairs(engines) do
        ctx.engine.ignitionCutTime = 0
      end
    end
    sparkCutArmed = false
    sparkCutLatched = false
    if not isEnabled and not launchControlEnabled then
      setNativeControllersSuppressed(false)
      for _, ctx in ipairs(engines) do
        restoreWastegateOffset(ctx)
        ctx.engine:setAntilagCoef(0)
        ctx.currentCoef = 0
        ctx.targetBoostPSI = 0
      end
    else
      for _, ctx in ipairs(engines) do
        restoreWastegateOffset(ctx)
      end
    end
  end

  broadcastState(true)
end

-- High-frequency physics step (2000Hz) for closed-loop, zero-overshoot 2-Step & Rolling ALS spark cut
local function onPhysicsStep(dtPhys)
  if not sparkCutArmed or not primaryCtx then
    sparkCutLatched = false
    return
  end

  local eng = primaryCtx.engine
  if eng.isDisabled or eng.isStalled or (eng.ignitionCoef or 0) <= 0 then
    sparkCutLatched = false
    return
  end

  local engAV = eng.outputAV1 or 0
  if sparkCutLatched then
    if engAV > (sparkCutTargetAV - sparkCutHysteresisAV) then
      -- Keep ignition cleanly cut until RPM drops back across the hysteresis band
      for _, ctx in ipairs(engines) do
        if (ctx.engine.ignitionCutTime or 0) < 0.015 then
          ctx.engine:cutIgnition(0.025)
        end
      end
    else
      -- Re-ignite immediately for crisp machine-gun recovery
      sparkCutLatched = false
      sparkCutMinOnTimer = 0.012
      for _, ctx in ipairs(engines) do
        ctx.engine.ignitionCutTime = 0
      end
    end
  else
    sparkCutMinOnTimer = max(sparkCutMinOnTimer - dtPhys, 0)
    if engAV >= sparkCutTargetAV and sparkCutMinOnTimer <= 0 then
      sparkCutLatched = true
      sparkCutJustFired = true
      for _, ctx in ipairs(engines) do
        ctx.engine:cutIgnition(0.025)
      end
    end
  end
end

local function updateGFX(dt)
  if not initialized then
    discoverSystems()
  end
  if dt <= 0 or not hasCombustionEngine then
    return
  end

  -- Re-sync after vehicle reset ('R') because controller.reset() & powertrain.reset() run after onReset hook
  if needsPostResetSync then
    needsPostResetSync = false
    if isEnabled or launchControlEnabled or manualHoldActive then
      if hasTurboEngine then
        setNativeControllersSuppressed(true)
      end
    end
  end

  -- Keep factory native antiLag controller suppressed while our system is active
  if (isEnabled or launchControlEnabled or manualHoldActive) and #nativeAntilagControllers > 0 then
    setNativeControllersSuppressed(true)
  end

  local throttle = electrics.values.throttle or 0
  -- Exact driver gas pedal [0..1] (immune to Arcade Reverse brake->throttle inversion)
  local driverThrottle = clamp(
    electrics.values.throttleOverride
      or (input and input.throttle)
      or (input and input.state and input.state.throttle and input.state.throttle.val)
      or 0,
    0, 1
  )
  local brake = max(electrics.values.brake or 0, (input and input.brake) or 0)
  -- Read ONLY direct user clutch input (never electrics.values.clutch, which BeamNG's Clutch Assistant holds at 1 while stopped)
  local userClutch = max((input and input.clutch) or 0, (input and input.state and input.state.clutch and input.state.clutch.val) or 0)
  local parkingbrake = max(electrics.values.parkingbrake or 0, (input and input.parkingbrake) or 0)
  local wheelSpeed = abs(electrics.values.wheelspeed or 0)
  local groundSpeed = (obj and obj.getVelocity and obj:getVelocity():length()) or abs(electrics.values.airspeed or wheelSpeed)
  local gearIndex = electrics.values.gearIndex or 0

  local eng = primaryCtx.engine
  local engineRunning = (not eng.isDisabled) and (not eng.isStalled) and ((eng.ignitionCoef or 0) > 0) and (eng.hasFuel ~= false)
  local engineAV = eng.outputAV1 or 0
  local engineRPM = engineAV * AV_TO_RPM

  -- Track turbo telemetry & detect external turbo re-init (e.g. ECU tuner stage changes)
  for _, ctx in ipairs(engines) do
    if ctx.hasTurbo then
      syncTurboCalibrationIfChanged(ctx, dt)
      local tc = ctx.engine.turbocharger
      ctx.currentTurboRPM = (tc.turboAV or 0) * AV_TO_RPM
      ctx.currentBoostPSI = electrics.values.turboBoost or 0
    end
  end

  -- If engine is off/stalled, safely zero everything
  if not engineRunning then
    sparkCutArmed = false
    sparkCutJustFired = false
    for _, ctx in ipairs(engines) do
      restoreWastegateOffset(ctx)
      ctx.engine:setAntilagCoef(0)
      ctx.currentCoef = 0
      ctx.targetBoostPSI = 0
      ctx.pid:reset()
    end
    currentState = isEnabled and "standby" or (hasTurboEngine and "off" or "noturbo")
    uiBroadcastTimer = uiBroadcastTimer + dt
    if uiBroadcastTimer >= uiBroadcastInterval then
      uiBroadcastTimer = 0
      broadcastState(false)
    end
    prevThrottle = throttle
    prevGearIndex = gearIndex
    return
  end

  local mode = getActiveMode()

  -- Detect gear shift for Shift Anti-Lag (keeps turbo spooled through upshifts & fires shift bang!)
  local gearChanged = (gearIndex ~= prevGearIndex) and (gearIndex > 0) and (prevGearIndex > 0)
  if isEnabled and mode.shiftAls and gearChanged and engineRPM > primaryCtx.maxRPM * 0.42 then
    shiftAlsTimer = 0.28
    for _, ctx in ipairs(engines) do
      if ctx.hasTurbo then
        triggerExhaustBang(ctx, max(mode.flameIntensity, 2), true, mode.volumeMult * 1.1)
      end
    end
  end
  if shiftAlsTimer > 0 then
    shiftAlsTimer = max(shiftAlsTimer - dt, 0)
  end

  -- Determine highest-priority active operating state:
  -- 1) Rolling Anti-Lag / Manual Hold [U]
  -- 2) Stationary 2-Step Launch Control [K]
  -- 3) Off-throttle / Braking / Shift Anti-Lag [G/Y]
  local activeRole = "none" -- "rolling", "launch", "manual", "als", "cooldown", "armed", "standby", "off"
  local desiredBoostFraction = 0
  local bangIntensity = 0
  local bangIntervalMin = 0.08
  local bangIntervalMax = 0.16
  local bangVolScale = 1.0
  local heatRate = 0
  local fuelRate = 0

  local isStationary = (groundSpeed <= (currentState == "launch" and 3.5 or 2.2))
  local launchHoldInput = (brake >= 0.15) or (parkingbrake >= 0.35) or (userClutch >= 0.35) or (gearIndex == 0)

  -- Priority 1: Manual / Rolling Hold [U]
  -- Requires gas pedal above 20% lower deadzone; scales boost smoothly with throttle up to near-max at 100% gas.
  if manualHoldActive then
    local maxFrac = (groundSpeed > 3.0) and MAX_ROLLING_BOOST_FRAC or MAX_LAUNCH_BOOST_FRAC
    local boostFrac, normThr = computeThrottleBoostRatio(driverThrottle, maxFrac)

    if boostFrac > 0 then
      if groundSpeed > 3.0 then
        -- ROLLING ANTI-LAG: Lock RPM & scale turbo boost smoothly with throttle (20%..100% -> 0%..98%)
        activeRole = "rolling"
        if not rollingLockAV then
          local minRollAV = max(primaryCtx.idleRPM * 2.0, primaryCtx.maxRPM * 0.28) * RPM_TO_AV
          local maxRollAV = primaryCtx.maxRPM * 0.88 * RPM_TO_AV
          rollingLockAV = clamp(engineAV, minRollAV, maxRollAV)
        end
        sparkCutTargetAV = rollingLockAV
        sparkCutHysteresisAV = 75 * RPM_TO_AV
        sparkCutArmed = true
      elseif isStationary then
        -- Stationary Momentary 2-Step Launch: Hold launchRPM & scale boost smoothly with throttle (20%..100% -> 0%..97.5%)
        activeRole = "launch"
        rollingLockAV = nil
        sparkCutTargetAV = launchRPM * RPM_TO_AV
        sparkCutHysteresisAV = 150 * RPM_TO_AV
        sparkCutArmed = true
      else
        -- Low-speed roll (2.2..3.0 m/s) with pedal above deadzone
        activeRole = "manual"
        rollingLockAV = nil
        sparkCutArmed = false
      end

      desiredBoostFraction = boostFrac
      bangIntensity = normThr < 0.35 and 1 or (normThr < 0.70 and 2 or 3)
      bangIntervalMin = 0.048 + (1.0 - normThr) * 0.055
      bangIntervalMax = 0.085 + (1.0 - normThr) * 0.085
      bangVolScale = 0.70 + 0.50 * normThr
      heatRate = 20.0 + 45.0 * normThr
      fuelRate = 4000.0 + 10000.0 * normThr
    else
      -- Pedal <= 20% deadzone (or off throttle): NEVER spool turbo or fire bangs/flames/smoke
      rollingLockAV = nil
      if sparkCutArmed or sparkCutLatched then
        for _, ctx in ipairs(engines) do
          ctx.engine.ignitionCutTime = 0
        end
      end
      sparkCutArmed = false
      sparkCutLatched = false
      activeRole = "standby"
    end

  -- Priority 2: Stationary 2-Step Launch Control [Shift+U]
  -- Requires gas pedal above 20% lower deadzone; scales boost smoothly with throttle up to near-max at 100% gas.
  elseif launchControlEnabled and isStationary and launchHoldInput and driverThrottle > (THROTTLE_DEADZONE + 0.002) then
    local boostFrac, normThr = computeThrottleBoostRatio(driverThrottle, MAX_LAUNCH_BOOST_FRAC)
    activeRole = "launch"
    sparkCutTargetAV = launchRPM * RPM_TO_AV
    sparkCutHysteresisAV = 150 * RPM_TO_AV
    sparkCutArmed = true
    desiredBoostFraction = boostFrac
    bangIntensity = normThr < 0.35 and 1 or (normThr < 0.70 and 2 or 3)
    bangIntervalMin = 0.050 + (1.0 - normThr) * 0.055
    bangIntervalMax = 0.090 + (1.0 - normThr) * 0.085
    bangVolScale = 0.70 + 0.45 * normThr
    heatRate = 18.0 + 36.0 * normThr
    fuelRate = 3500.0 + 8000.0 * normThr

  -- Priority 3: Standard Decel / Braking / Shift Anti-Lag [G / Y]
  else
    if sparkCutArmed or sparkCutLatched then
      for _, ctx in ipairs(engines) do
        ctx.engine.ignitionCutTime = 0
      end
    end
    sparkCutArmed = false
    sparkCutLatched = false

    if isEnabled and hasTurboEngine then
      -- Check thermal protection & continuous timeout
      local turboTemp = 0
      if eng.thermals then
        turboTemp = (eng.thermals.exhaustTemperature or 0) + (eng.thermals.coolantTemperature or 0) + (eng.thermals.oilTemperature or 0)
      end
      local thermalDanger = turboTemp >= (primaryCtx.damageTempThreshold * 0.94)

      if cooldownTimer > 0 then
        cooldownTimer = max(cooldownTimer - dt, 0)
        continuousTimer = max(continuousTimer - dt * 4, 0)
        activeRole = "cooldown"
        if cooldownTimer <= 0 then
          isArmed = mode.alwaysArmed
        end
      elseif thermalDanger then
        cooldownTimer = mode.cooldownTime + 1.5
        activeRole = "cooldown"
        notifyUser("Anti-Lag: Yuksek turbo sicakligi - Kisa sogutma aktif", 2.5, "vehicle.universalAntiLag.thermal")
      else
        local minActiveRPM = max(primaryCtx.idleRPM * 1.65, primaryCtx.maxRPM * mode.minRpmRatio)
        local armRPM = primaryCtx.maxRPM * mode.armRpmRatio
        local disarmRPM = primaryCtx.maxRPM * mode.disarmRpmRatio

        -- Arming state machine
        if mode.alwaysArmed then
          isArmed = true
        elseif not isArmed then
          if throttle >= mode.armThrottle and engineRPM >= armRPM then
            armTimer = armTimer + dt
            if armTimer >= mode.armTime then
              isArmed = true
              armTimer = 0
              disarmTimer = 0
            end
          else
            armTimer = max(armTimer - dt * 2, 0)
          end
        end

        if isArmed then
          local speedOk = (wheelSpeed >= mode.minWheelSpeed) or (shiftAlsTimer > 0)
          local rpmOk = (engineRPM >= minActiveRPM)
          local throttleLow = (throttle <= mode.maxActiveThrottle)
          local brakingHard = (brake >= mode.minActiveBrake)
          local shifting = (shiftAlsTimer > 0) or ((eng.ignitionCutTime or 0) > 0)
          local liftOffJustHappened = (prevThrottle >= 0.45 and throttle <= mode.maxActiveThrottle)

          if speedOk and rpmOk and (throttleLow or brakingHard or shifting) then
            activeRole = "als"
            desiredBoostFraction = mode.boostRatio
            bangIntensity = mode.flameIntensity
            bangIntervalMin = mode.bangIntervalMin
            bangIntervalMax = mode.bangIntervalMax
            bangVolScale = mode.volumeMult
            heatRate = mode.heatRate
            fuelRate = mode.fuelRate

            -- Brief lift-off spark cut in Sport/Rally prevents BOV boost dump & triggers authentic lift-off bang
            if liftOffJustHappened and mode.liftCutTime > 0 then
              for _, ctx in ipairs(engines) do
                ctx.engine:cutIgnition(mode.liftCutTime)
                if ctx.hasTurbo then
                  triggerExhaustBang(ctx, mode.flameIntensity, false, mode.volumeMult * 1.1)
                end
              end
              bangTimer = bangIntervalMin * 1.2
            end

            -- Track continuous runtime for thermal protection
            continuousTimer = continuousTimer + dt
            if continuousTimer >= mode.maxContinuousTime then
              cooldownTimer = mode.cooldownTime
              activeRole = "cooldown"
              notifyUser("Anti-Lag: Termal koruma - Kisa sogutma molasi", 2.0, "vehicle.universalAntiLag.thermal")
            end
          else
            continuousTimer = max(continuousTimer - dt * 3.0, 0)
            activeRole = "armed"

            -- Auto-disarm after calm driving (for Street/Sport)
            if not mode.alwaysArmed then
              if throttle < mode.disarmThrottle and engineRPM < disarmRPM then
                disarmTimer = disarmTimer + dt
                if disarmTimer >= mode.disarmTime then
                  isArmed = false
                  disarmTimer = 0
                end
              else
                disarmTimer = 0
              end
            end
          end
        else
          continuousTimer = max(continuousTimer - dt * 3.5, 0)
          activeRole = "standby"
        end
      end
    else
      continuousTimer = max(continuousTimer - dt * 4.0, 0)
      activeRole = hasTurboEngine and "off" or "noturbo"
    end
  end

  -- Open-clutch launch assist while holding stationary 2-Step Launch:
  -- Allows DCT, Sequential, and Manual cars (even with mouse throttle + Space handbrake or U hold)
  -- to rev freely onto the 2-step limiter and build full boost, then snap-engage clutch on release!
  if activeRole == "launch" and isStationary then
    if electrics.values.clutchRatio1 ~= nil then
      electrics.values.clutchRatio1 = 0
    end
    if electrics.values.clutchRatio2 ~= nil then
      electrics.values.clutchRatio2 = 0
    end
    if electrics.values.clutchRatio ~= nil then
      electrics.values.clutchRatio = 0
    end
  end

  -- Apply Anti-Lag torque coefficient to every turbocharged engine
  local anyAlsFiring = (activeRole == "als" or activeRole == "launch" or activeRole == "rolling" or activeRole == "manual")
  local isThrottleMapped = (activeRole == "launch" or activeRole == "rolling" or activeRole == "manual")
  local maxAppliedCoef = 0

  for _, ctx in ipairs(engines) do
    local e = ctx.engine
    if anyAlsFiring and ctx.hasTurbo then
      -- Prevent BeamNG's BOV logic (highLoadDrop / loadLow) from dumping boost while ALS / 2-Step / Rolling / Manual spool is active.
      -- turbocharger.lua checks `assignedEngine.revLimiterWasActiveTimer > 0.1` right after our updateGFX.
      e.revLimiterWasActiveTimer = 0

      local targetAV, baseWgPSI, rawGearPSI = getTargetTurboAV(ctx, desiredBoostFraction)
      local curTurboAV = e.turbocharger.turboAV or 0

      -- Dynamic partial-throttle wastegate cap:
      -- On high-exhaust/VGT diesels & quick-spooling turbos where natural exhaust alone would overshoot partial-throttle targetPSI,
      -- temporarily cap wastegate just above targetPSI and restore full stock/ECU wastegate immediately at full throttle or release.
      if isThrottleMapped and desiredBoostFraction < 0.94 and rawGearPSI and type(e.turbocharger.setWastegateOffset) == "function" then
        local wgCapPSI = min(baseWgPSI, ctx.targetBoostPSI + 0.25)
        e.turbocharger.setWastegateOffset(wgCapPSI - rawGearPSI)
        ctx.wgOverrideActive = true
      else
        restoreWastegateOffset(ctx)
      end

      -- Read live turbocharger physics state for exact analytical feedforward (zero overshoot, zero drop, zero surge!)
      local uvF = ctx.upvalues.fixed
      local liveWgFactor = (uvF and uvF.wastegateFactor and getUpvalue(ctx.fnFixed, uvF.wastegateFactor.index)) or 1.0
      local liveWearFric = (uvF and uvF.wearFrictionCoef and getUpvalue(ctx.fnFixed, uvF.wearFrictionCoef.index)) or 1.0
      local liveDmgFric = (uvF and uvF.damageFrictionCoef and getUpvalue(ctx.fnFixed, uvF.damageFrictionCoef.index)) or 1.0
      local liveDmgExh = (uvF and uvF.damageExhaustPowerCoef and getUpvalue(ctx.fnFixed, uvF.damageExhaustPowerCoef.index)) or 1.0
      local liveExhStep = (uvF and uvF.exhaustPower and getUpvalue(ctx.fnFixed, uvF.exhaustPower.index)) or 0
      -- turbocharger.updateFixedStep multiplies exhaustPower by engine.fixedStepTime (default 0.01s)
      local fixedDt = max(e.fixedStepTime or 0.01, 1e-4)
      local liveExhPower = max(liveExhStep / fixedDt, 0)

      local steadyDrag = (targetAV * targetAV * ctx.backPressureCoef) + (ctx.frictionCoef * liveWearFric * liveDmgFric)
      local effWg = clamp(liveWgFactor, 0.25, 1.0)
      local neededTotalPower = steadyDrag / effWg
      local neededAntilagPower = max(neededTotalPower - liveExhPower, 0)
      local denom = max((ctx.activeAntilagMaxPower or 1) * max(liveDmgExh, 0.1), 1)
      local ffCoef = clamp(neededAntilagPower / denom, 0.0, 1.0)

      -- On diesel engines, also suppress BeamNG's native afterfire fuel buffers so a diesel never accidentally spits flames
      if ctx.isDiesel then
        e.instantAfterFireFuel = 0
        e.sustainedAfterFireFuel = 0
        e.shiftAfterFireFuel = 0
        e.continuousAfterFireFuel = 0
      end

      -- Smooth closed-loop trim around exact feedforward (0.0 floor for throttle-mapped modes prevents partial-throttle overshoot)
      local trimCoef = ctx.pid:get(curTurboAV, targetAV, dt)
      local floorCoef = (activeRole == "als") and 0.04 or 0.0
      local rawCoef = clamp(ffCoef + trimCoef, floorCoef, 1.0)

      local smoothedCoef = ctx.antilagCoefSmoother:getUncapped(rawCoef, dt)
      smoothedCoef = clamp(smoothedCoef, 0, 1)
      e:setAntilagCoef(smoothedCoef)
      ctx.currentCoef = smoothedCoef
      maxAppliedCoef = max(maxAppliedCoef, smoothedCoef)

      -- Realistic exhaust manifold heat & extra fuel consumption during manifold combustion
      if smoothedCoef > 0.05 then
        if e.thermals and e.thermals.exhaustTemperature then
          local maxSafeExhTemp = max(ctx.damageTempThreshold - 240, 620)
          if e.thermals.exhaustTemperature < maxSafeExhTemp then
            e.thermals.exhaustTemperature = e.thermals.exhaustTemperature + heatRate * smoothedCoef * dt
          end
        end
        if fuelRate > 0 and e.spentEnergy ~= nil then
          e.spentEnergy = e.spentEnergy + fuelRate * smoothedCoef * dt
        end
      end
    else
      restoreWastegateOffset(ctx)
      local smoothedCoef = ctx.antilagCoefSmoother:getUncapped(0, dt)
      if smoothedCoef < 0.01 then
        smoothedCoef = 0
      end
      e:setAntilagCoef(smoothedCoef)
      ctx.currentCoef = smoothedCoef
      if smoothedCoef == 0 then
        ctx.targetBoostPSI = 0
        ctx.pid:reset()
      end
    end
  end

  -- Synchronized Exhaust Bangs/Flames (Gasoline) or Thick Black Diesel Soot Smoke (Diesel)
  if anyAlsFiring then
    bangTimer = max(bangTimer - dt, 0)
    dieselSmokeTimer = max(dieselSmokeTimer - dt, 0)

    -- Continuous diesel rolling-coal smoke stream while ALS/2-Step/Rolling is spooling a diesel engine
    if dieselSmokeTimer <= 0 and (maxAppliedCoef > 0.03 or desiredBoostFraction > 0.05) then
      local hasDieselEngine = false
      for _, ctx in ipairs(engines) do
        if ctx.isDiesel then
          emitDieselSootStream(ctx, bangIntensity)
          hasDieselEngine = true
        end
      end
      if hasDieselEngine then
        dieselSmokeTimer = (bangIntensity >= 3) and 0.055 or ((bangIntensity == 2) and 0.075 or 0.105)
      end
    end

    -- Double-bang follow-up for authentic irregular WRC rally crackle (or extra smoke puff on diesel)
    if doubleBangPending then
      doubleBangTimer = doubleBangTimer - dt
      if doubleBangTimer <= 0 then
        doubleBangPending = false
        for _, ctx in ipairs(engines) do
          if ctx.hasTurbo or activeRole == "launch" or activeRole == "rolling" then
            triggerExhaustBang(ctx, bangIntensity, false, bangVolScale * 0.85)
          end
        end
      end
    end

    local shouldFireBang = false
    if (activeRole == "launch" or activeRole == "rolling") and sparkCutJustFired then
      -- Sync bangs/smoke directly to spark-cut events during 2-Step & Rolling ALS!
      sparkCutJustFired = false
      if bangTimer <= 0 then
        shouldFireBang = true
      end
    elseif (activeRole == "launch" or activeRole == "rolling") and bangTimer <= 0 and maxAppliedCoef > 0.05 then
      -- Smooth spool puffs/pops even while building boost below 2-step RPM at partial throttle
      shouldFireBang = true
    elseif (activeRole == "als" or activeRole == "manual") and bangTimer <= 0 and maxAppliedCoef > 0.04 then
      shouldFireBang = true
    end

    if shouldFireBang then
      local rpmFactor = clamp(engineRPM / max(primaryCtx.maxRPM, 1000), 0.3, 1.0)
      local vol = bangVolScale * (0.75 + 0.30 * rpmFactor)
      for _, ctx in ipairs(engines) do
        if ctx.hasTurbo or activeRole == "launch" or activeRole == "rolling" then
          triggerExhaustBang(ctx, bangIntensity, false, vol)
        end
      end

      -- Compute next irregular burst interval (faster at higher RPM!)
      local speedScale = 1.25 - 0.45 * rpmFactor
      bangTimer = (bangIntervalMin + random() * (bangIntervalMax - bangIntervalMin)) * speedScale

      -- Occasional rapid double-bang in Sport/Rally/2-Step
      if bangIntensity >= 2 and random() < (bangIntensity == 3 and 0.38 or 0.18) then
        doubleBangPending = true
        doubleBangTimer = 0.025 + random() * 0.025
      end
    end
  else
    bangTimer = 0
    dieselSmokeTimer = 0
    doubleBangPending = false
    sparkCutJustFired = false
  end

  -- Map internal role to clean display state
  if activeRole == "als" then
    currentState = "active"
  elseif activeRole == "none" then
    currentState = isEnabled and "standby" or (hasTurboEngine and "off" or "noturbo")
  else
    currentState = activeRole
  end

  prevThrottle = throttle
  prevGearIndex = gearIndex

  -- Keep core electrics channels fresh every GFX frame
  electrics.values.alsActive = (maxAppliedCoef > 0.02)
  electrics.values.alsState = currentState
  electrics.values.alsMode = isEnabled and selectedModeId or "off"

  -- Throttled HUD broadcast
  uiBroadcastTimer = uiBroadcastTimer + dt
  if uiBroadcastTimer >= uiBroadcastInterval then
    uiBroadcastTimer = 0
    broadcastState(false)
  end
end

-- Register QuickAccess Radial Menu entries (E -> Vehicle Features -> Anti-Lag System)
local function setupQuickAccess()
  if hasBuiltQuickAccess or not core_quickAccess or not core_quickAccess.addEntry then
    return
  end
  if not hasCombustionEngine then
    return
  end

  core_quickAccess.addEntry({
    level = "/root/playerVehicle/vehicleFeatures/",
    generator = function(entries)
      table.insert(entries, {
        title = "Anti-Lag System",
        priority = 42,
        ["goto"] = "/root/playerVehicle/vehicleFeatures/universalAntiLag/",
        icon = "drag01",
        uniqueID = "universalAntiLag"
      })
    end
  })

  core_quickAccess.addEntry({
    level = "/root/playerVehicle/vehicleFeatures/universalAntiLag",
    generator = function(entries)
      local toggleEntry = {
        title = isEnabled and ("ALS: " .. getActiveMode().shortLabel) or "ALS: OFF",
        priority = 10,
        icon = "powerOnOff",
        onSelect = function()
          M.toggleEnabled()
          return {"reload"}
        end
      }
      if isEnabled then
        toggleEntry.color = "#ff5500"
      end

      local modeEntry = {
        title = "Mode: " .. (MODES[selectedModeId] and MODES[selectedModeId].shortLabel or "SPORT"),
        priority = 20,
        icon = "settings",
        onSelect = function()
          M.cycleMode()
          return {"reload"}
        end
      }

      local launchEntry = {
        title = launchControlEnabled and ("2-Step: " .. tostring(launchRPM)) or "2-Step: OFF",
        priority = 30,
        icon = "raceFlag",
        onSelect = function()
          M.toggleLaunchControl()
          return {"reload"}
        end
      }
      if launchControlEnabled then
        launchEntry.color = "#ffaa00"
      end

      local rpmUpEntry = {
        title = "Launch RPM +250",
        priority = 40,
        icon = "arrowLargeUp",
        onSelect = function()
          M.changeLaunchRPM(250)
          return {"reload"}
        end
      }

      local rpmDownEntry = {
        title = "Launch RPM -250",
        priority = 50,
        icon = "arrowLargeDown",
        onSelect = function()
          M.changeLaunchRPM(-250)
          return {"reload"}
        end
      }

      table.insert(entries, toggleEntry)
      table.insert(entries, modeEntry)
      table.insert(entries, launchEntry)
      table.insert(entries, rpmUpEntry)
      table.insert(entries, rpmDownEntry)
    end
  })

  hasBuiltQuickAccess = true
end

-- Lifecycle hooks
local function onExtensionLoaded()
  discoverSystems()
  setupQuickAccess()
  if enablePhysicsStepHook then
    enablePhysicsStepHook()
  end
  broadcastState(true)
end

local function onVehicleLoaded()
  if not initialized then
    discoverSystems()
    setupQuickAccess()
  end
  if enablePhysicsStepHook then
    enablePhysicsStepHook()
  end
  broadcastState(true)
end

local function onReset()
  armTimer = 0
  disarmTimer = 0
  continuousTimer = 0
  cooldownTimer = 0
  shiftAlsTimer = 0
  bangTimer = 0
  dieselSmokeTimer = 0
  doubleBangPending = false
  flameBurstCount = 0
  smokeBurstCount = 0
  sparkCutArmed = false
  sparkCutLatched = false
  sparkCutJustFired = false
  rollingLockAV = nil
  manualHoldActive = false

  for _, ctx in ipairs(engines) do
    restoreWastegateOffset(ctx)
    ctx.pid:reset()
    ctx.antilagCoefSmoother:reset()
    ctx.currentCoef = 0
    ctx.targetBoostPSI = 0
  end

  if isEnabled then
    isArmed = getActiveMode().alwaysArmed
    currentState = isArmed and "armed" or "standby"
  else
    isArmed = false
    currentState = hasTurboEngine and "off" or "noturbo"
  end

  -- Note: powertrain.reset() & controller.reset() run AFTER onReset() in main.lua,
  -- so we flag needsPostResetSync to re-apply our turbo power & native suppression on the next frame!
  needsPostResetSync = true
  broadcastState(true)
end

local function onPlayersChanged(anySeated)
  if anySeated then
    broadcastState(true)
  end
end

local function requestState()
  broadcastState(true)
end

local function getTelemetry()
  broadcastState(false)
  return deepcopy(statePayload)
end

-- Public interface
M.onExtensionLoaded = onExtensionLoaded
M.onVehicleLoaded = onVehicleLoaded
M.onReset = onReset
M.onPlayersChanged = onPlayersChanged
M.onPhysicsStep = onPhysicsStep
M.updateGFX = updateGFX

M.setEnabled = setEnabled
M.toggleEnabled = toggleEnabled
M.setMode = setMode
M.cycleMode = cycleMode
M.setLaunchControl = setLaunchControl
M.toggleLaunchControl = toggleLaunchControl
M.setLaunchRPM = setLaunchRPM
M.changeLaunchRPM = changeLaunchRPM
M.setManualHold = setManualHold
M.requestState = requestState
M.getTelemetry = getTelemetry

return M
