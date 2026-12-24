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

-- Audio/Visual timers
local bangTimer = 0
local doubleBangPending = false
local doubleBangTimer = 0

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

  return clamp(bestRPM, maxTurboRPM * 0.18, maxTurboRPM * 0.98)
end

-- Pick best afterfire sound events for this engine
local function resolveAfterFireSounds(engine)
  local jdata = (v and v.data and engine.name and v.data[engine.name]) or {}
  local single = jdata.instantAfterFireSound
  local multi = jdata.sustainedAfterFireSound
  local shift = jdata.shiftAfterFireSound

  -- Fallback smartly if the engine jbeam didn't specify custom afterfire samples
  if not single or single == "" then
    single = "event:>Vehicle>Afterfire>i4_motorsport_01>single"
  end
  if not multi or multi == "" then
    multi = "event:>Vehicle>Afterfire>i4_motorsport_01>multi"
  end
  if not shift or shift == "" then
    shift = "event:>Vehicle>Afterfire>i4_motorsport_01>shift"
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

local function inspectEngine(engine)
  local ctx = {
    engine = engine,
    name = engine.name or "mainEngine",
    hasTurbo = false,
    idleRPM = engine.idleRPM or 800,
    maxRPM = engine.maxRPM or 6500,
    isDiesel = (engine.requiredEnergyType == "diesel"),
    sounds = resolveAfterFireSounds(engine),
    pid = newPIDParallel(0.012, 0.002, 0.0, 0, 1, 1, 3, -0.25, 0.35),
    antilagCoefSmoother = newTemporalSmoothing(12, 16),
    currentCoef = 0,
    targetBoostPSI = 0,
    currentBoostPSI = 0,
    currentTurboRPM = 0,
    maxWastegatePSI = 0,
    maxTurboAV = 1,
    maxTurboRPM = 100000,
    damageTempThreshold = 1000,
    originalAntilagMaxPower = 0,
    calibratedAntilagMaxPower = 0,
    patchedPower = false,
    upvalues = {}
  }

  local tc = engine.turbocharger
  if tc and tc.isExisting then
    ctx.hasTurbo = true
    local fnFixed = tc.updateFixedStep
    local fnGFX = tc.updateGFX

    local wantedFixed = {
      antilagMaxPower = true,
      backPressureCoef = true,
      frictionCoef = true,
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
    local wantedGFX = {
      maxWastegateLimit = true,
      maxWastegateStart = true,
      maxTurboPressure = true,
      turboDamageThresholdTemperature = true
    }

    local uvFixed = findUpvalues(fnFixed, wantedFixed)
    local uvGFX = findUpvalues(fnGFX, wantedGFX)
    ctx.fnFixed = fnFixed
    ctx.fnGFX = fnGFX
    ctx.upvalues.fixed = uvFixed
    ctx.upvalues.gfx = uvGFX

    local turboTable = uvFixed.turbo and uvFixed.turbo.value or (v and v.data and v.data.turbocharger)
    ctx.turboTable = turboTable

    local maxTurboAV = (uvFixed.maxTurboAV and uvFixed.maxTurboAV.value) or 10000
    ctx.maxTurboAV = max(maxTurboAV, 100)
    ctx.maxTurboRPM = ctx.maxTurboAV * AV_TO_RPM

    local backPressureCoef = (uvFixed.backPressureCoef and uvFixed.backPressureCoef.value) or (turboTable and turboTable.backPressureCoef) or 0.0005
    local frictionCoef = (uvFixed.frictionCoef and uvFixed.frictionCoef.value) or (turboTable and turboTable.frictionCoef) or 0.01
    local maxExhaustPower = (uvFixed.maxExhaustPower and uvFixed.maxExhaustPower.value) or (turboTable and turboTable.maxExhaustPower) or 1000

    local maxWastegatePa = (uvGFX.maxWastegateLimit and uvGFX.maxWastegateLimit.value)
      or (uvGFX.maxTurboPressure and uvGFX.maxTurboPressure.value)
      or ((electrics.values.turboBoostMax or 15) * PSI_TO_PA)
    if maxWastegatePa <= 0 then
      maxWastegatePa = 15 * PSI_TO_PA
    end
    ctx.maxWastegatePSI = max(maxWastegatePa * PA_TO_PSI, 4.0)

    ctx.damageTempThreshold = (uvGFX.turboDamageThresholdTemperature and uvGFX.turboDamageThresholdTemperature.value)
      or (turboTable and turboTable.damageThresholdTemperature)
      or 1000

    local origPower = (uvFixed.antilagMaxPower and uvFixed.antilagMaxPower.value) or 0
    ctx.originalAntilagMaxPower = origPower

    -- Calculate exact turbine RPM for 100% wastegate pressure and exact steady-state drag power
    local fullBoostRPM = findTurboRPMForPSI(turboTable, ctx.maxTurboRPM, ctx.maxWastegatePSI)
    local fullBoostAV = fullBoostRPM * RPM_TO_AV
    local steadyDragPower = (fullBoostAV * fullBoostAV * backPressureCoef) + frictionCoef
    -- 2.25x steady drag gives realistic, snappy spool response respecting each turbo's real inertia
    local calibratedPower = max(steadyDragPower * 2.25, frictionCoef * 2.5, 45)
    -- Cap relative to turbo's maxExhaustPower so tiny/huge turbos remain realistic and stable
    calibratedPower = min(calibratedPower, max(maxExhaustPower * 1.25, steadyDragPower * 2.5))
    -- If vehicle already had factory rally maxAntilagPower, ensure we have at least that much authority
    ctx.calibratedAntilagMaxPower = max(origPower, calibratedPower)

    -- Scale PID proportional gain to turbine AV range so both 60k RPM and 240k RPM turbos control smoothly
    local kp = clamp(120.0 / max(fullBoostAV, 1000), 0.004, 0.08)
    local ki = kp * 0.25
    ctx.pid = newPIDParallel(kp, ki, 0.0, 0, 1, 1, 3, -0.2, 0.3)

    -- Precompute mode target turbo AVs for fast runtime lookups
    ctx.fullBoostRPM = fullBoostRPM
    ctx.fullBoostAV = fullBoostAV

    -- Sandbox-safe official turbocharger.init() injection:
    -- Sets calibrated maxAntilagPower ONCE on spawn. When ALS is OFF, antilagCoef == 0,
    -- so antilagPower = 0 * maxAntilagPower = 0 (zero impact on normal driving).
    -- Sounds initialized by initSounds() are untouched, and reset() preserves maxAntilagPower.
    if origPower < calibratedPower * 0.85 and turboTable and type(tc.init) == "function" then
      local patchedData = deepcopy(turboTable)
      patchedData.turboPressureCurve = nil
      patchedData.turboExhaustCurve = nil
      patchedData.turboEfficiencyCurve = nil
      patchedData.maxAntilagPower = ctx.calibratedAntilagMaxPower
      tc.init(engine, patchedData)

      -- Refresh upvalue handles after re-init
      ctx.fnFixed = tc.updateFixedStep
      ctx.fnGFX = tc.updateGFX
      ctx.upvalues.fixed = findUpvalues(ctx.fnFixed, wantedFixed)
      ctx.upvalues.gfx = findUpvalues(ctx.fnGFX, wantedGFX)
      ctx.turboTable = (ctx.upvalues.fixed.turbo and ctx.upvalues.fixed.turbo.value) or turboTable
      local verifiedPower = (ctx.upvalues.fixed.antilagMaxPower and ctx.upvalues.fixed.antilagMaxPower.value) or 0
      ctx.patchedPower = (verifiedPower >= ctx.calibratedAntilagMaxPower * 0.9)
      log("I", "antiLagSystem", string.format(
        "Turbo %s initialized with Universal ALS power: maxBoost=%.1f PSI, fullBoostRPM=%.0f, ALPower=%.1f (orig=%.1f, verified=%.1f)",
        ctx.name, ctx.maxWastegatePSI, fullBoostRPM, ctx.calibratedAntilagMaxPower, origPower, verifiedPower
      ))
    else
      ctx.patchedPower = (origPower > 0)
      log("I", "antiLagSystem", string.format(
        "Turbo %s using native ALS power: maxBoost=%.1f PSI, fullBoostRPM=%.0f, ALPower=%.1f",
        ctx.name, ctx.maxWastegatePSI, fullBoostRPM, origPower
      ))
    end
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

  -- Auto-calibrate sensible default 2-Step Launch RPM for this engine
  if primaryCtx then
    local idle = primaryCtx.idleRPM
    local maxR = primaryCtx.maxRPM
    launchRPMMin = max(1500, floor((idle * 1.6) / 250) * 250)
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

-- Emit exhaust bangs & flames from intact exhaust end nodes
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
  local smokeType = airspeed < 10 and 44 or 45
  local sample = isShift and ctx.sounds.shift or (intensity >= 2 and ctx.sounds.single or ctx.sounds.multi)
  local baseVol = isShift and ctx.sounds.baseShiftVol or ctx.sounds.baseSingleVol

  for _, n in ipairs(endNodes) do
    if n.finish and not obj:inWater(n.finish) then
      -- Audio gunshot/pop with slight pitch variation for realism
      local muffling = n.afterFireMufflingCoef or 0.5
      local color = clamp(1.0 - muffling * 0.65, 0.35, 1.0)
      local vol = clamp((n.afterFireVolumeCoef or 1.0) * baseVol * (volumeScale or 1.0), 0.25, 1.5)
      local pitch = 0.90 + random() * 0.22
      obj:playSFXOnceCT(sample, n.finish, vol, pitch, color, 0)

      -- Visual exhaust flames & exhaust puff scaled to intensity (1=Street, 2=Sport, 3=Rally/2-Step/Rolling)
      if n.start and intensity >= 1 then
        if intensity == 1 then
          -- Mild street flash (chance-based crisp orange/blue pop)
          if random() < 0.65 then
            obj:addParticleByNodesRelative(n.finish, n.start, -11, 62, 0, 1)
            obj:addParticleByNodesRelative(n.finish, n.start, -9, 64, 0, 1)
          end
        elseif intensity == 2 then
          -- Sport vibrant flame burst
          obj:addParticleByNodesRelative(n.finish, n.start, -14, 61, 0, 1)
          obj:addParticleByNodesRelative(n.finish, n.start, -10, 62, 0, 1)
          obj:addParticleByNodesRelative(n.finish, n.start, -18, 63, 0, 1)
          obj:addParticleByNodesRelative(n.finish, n.start, -9, 64, 0, 1)
          obj:addParticleByNodesRelative(n.finish, n.start, -4, smokeType, 0, 1)
        else
          -- Full WRC Rally / 2-Step / Rolling fireball + smoke puff
          obj:addParticleByNodesRelative(n.finish, n.start, -16, 61, 0, 1)
          obj:addParticleByNodesRelative(n.finish, n.start, -11, 62, 0, 1)
          obj:addParticleByNodesRelative(n.finish, n.start, -22, 63, 0, 1)
          obj:addParticleByNodesRelative(n.finish, n.start, -9, 64, 0, 1)
          obj:addParticleByNodesRelative(n.finish, n.start, -13, 65, 0, 1)
          obj:addParticleByNodesRelative(n.finish, n.start, -5, smokeType, 0, 1)
          obj:addParticleByNodesRelative(n.finish, n.start, -3, smokeType, 0, 1)
        end
      end
    end
  end
end

-- Compute live target turbo AV respecting per-gear wastegate limit if present
local function getTargetTurboAV(ctx, boostFraction)
  local currentWgPa = ctx.upvalues.fixed and ctx.upvalues.fixed.wastegateTargetBoost and getUpvalue(ctx.fnFixed, ctx.upvalues.fixed.wastegateTargetBoost.index)
  local wgPSI = ctx.maxWastegatePSI
  if type(currentWgPa) == "number" and currentWgPa > (2 * PSI_TO_PA) then
    wgPSI = min(ctx.maxWastegatePSI, currentWgPa * PA_TO_PSI)
  end
  local targetPSI = clamp(wgPSI * boostFraction, 2.0, wgPSI * 0.98)
  ctx.targetBoostPSI = targetPSI
  local targetRPM = findTurboRPMForPSI(ctx.turboTable, ctx.maxTurboRPM, targetPSI)
  return targetRPM * RPM_TO_AV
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
    -- Capture current RPM for Rolling Anti-Lag when moving
    local speed = (obj and obj.getVelocity and obj:getVelocity():length()) or abs(electrics.values.wheelspeed or 0)
    if primaryCtx and speed > 3.0 then
      local eng = primaryCtx.engine
      local minRollAV = max(primaryCtx.idleRPM * 2.0, primaryCtx.maxRPM * 0.28) * RPM_TO_AV
      local maxRollAV = primaryCtx.maxRPM * 0.88 * RPM_TO_AV
      rollingLockAV = clamp(eng.outputAV1 or minRollAV, minRollAV, maxRollAV)
    else
      rollingLockAV = nil
    end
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
        ctx.engine:setAntilagCoef(0)
        ctx.currentCoef = 0
        ctx.targetBoostPSI = 0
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

  -- Track turbo telemetry even when OFF so HUD always displays live boost & turbo RPM
  for _, ctx in ipairs(engines) do
    if ctx.hasTurbo then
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

  -- Priority 1: Manual Hold [U]
  if manualHoldActive then
    if groundSpeed > 3.0 and throttle >= 0.35 then
      -- ROLLING ANTI-LAG: Lock RPM & spool turbo to 95% max boost!
      activeRole = "rolling"
      if not rollingLockAV then
        local minRollAV = max(primaryCtx.idleRPM * 2.0, primaryCtx.maxRPM * 0.28) * RPM_TO_AV
        local maxRollAV = primaryCtx.maxRPM * 0.88 * RPM_TO_AV
        rollingLockAV = clamp(engineAV, minRollAV, maxRollAV)
      end
      sparkCutTargetAV = rollingLockAV
      sparkCutHysteresisAV = 75 * RPM_TO_AV
      sparkCutArmed = true
      desiredBoostFraction = 0.95
      bangIntensity = 3
      bangIntervalMin = 0.045
      bangIntervalMax = 0.085
      bangVolScale = 1.2
      heatRate = 65.0
      fuelRate = 14000.0
    elseif isStationary and throttle >= 0.25 then
      -- Momentary 2-Step Launch while holding [U] + Throttle stationary
      activeRole = "launch"
      sparkCutTargetAV = launchRPM * RPM_TO_AV
      sparkCutHysteresisAV = 150 * RPM_TO_AV
      sparkCutArmed = true
      desiredBoostFraction = 0.90
      bangIntensity = 3
      bangIntervalMin = 0.048
      bangIntervalMax = 0.085
      bangVolScale = 1.15
      heatRate = 55.0
      fuelRate = 12000.0
    elseif engineRPM >= primaryCtx.idleRPM * 1.25 then
      -- Manual ALS spool override
      activeRole = "manual"
      sparkCutArmed = false
      desiredBoostFraction = 0.92
      bangIntensity = 3
      bangIntervalMin = 0.055
      bangIntervalMax = 0.105
      bangVolScale = 1.15
      heatRate = 60.0
      fuelRate = 12000.0
    else
      sparkCutArmed = false
      activeRole = "standby"
    end

  -- Priority 2: Stationary 2-Step Launch Control [Shift+U]
  elseif launchControlEnabled and isStationary and throttle >= 0.25 and launchHoldInput then
    activeRole = "launch"
    sparkCutTargetAV = launchRPM * RPM_TO_AV
    sparkCutHysteresisAV = 150 * RPM_TO_AV
    sparkCutArmed = true
    desiredBoostFraction = 0.88
    bangIntensity = 3
    bangIntervalMin = 0.050
    bangIntervalMax = 0.090
    bangVolScale = 1.15
    heatRate = 52.0
    fuelRate = 11000.0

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
  local maxAppliedCoef = 0

  for _, ctx in ipairs(engines) do
    local e = ctx.engine
    if anyAlsFiring and ctx.hasTurbo then
      local targetAV = getTargetTurboAV(ctx, desiredBoostFraction)
      local curTurboAV = e.turbocharger.turboAV or 0

      local rawCoef
      if activeRole == "rolling" or activeRole == "launch" then
        -- Aggressive spool-up on 2-step & rolling ALS, gently tapering right at target to prevent surge
        local deficitRatio = clamp((targetAV - curTurboAV) / max(targetAV * 0.25, 1), 0, 1)
        local pidCoef = ctx.pid:get(curTurboAV, targetAV, dt)
        -- Maintain at least 0.55 base coef while building boost so BOV stays shut and turbine spools fast
        rawCoef = clamp(max(pidCoef, 0.55 + deficitRatio * 0.45), 0, 1)
        if curTurboAV >= targetAV * 1.01 then
          rawCoef = clamp(pidCoef, 0.25, 0.70)
        end
      elseif activeRole == "manual" then
        local pidCoef = ctx.pid:get(curTurboAV, targetAV, dt)
        rawCoef = clamp(max(pidCoef, 0.65), 0, 1)
      else
        -- Decel / Braking / Shift ALS: smooth PID tracking to target turbo AV
        local pidCoef = ctx.pid:get(curTurboAV, targetAV, dt)
        -- Keep a minimum holding floor (~0.18) while active in Sport/Rally so BOV stays closed & sound stays responsive
        local floorCoef = (mode.id == "rally" and 0.28) or (mode.id == "sport" and 0.16) or 0.08
        if curTurboAV > targetAV * 1.03 then
          rawCoef = clamp(pidCoef, 0.05, 0.50)
        else
          rawCoef = clamp(max(pidCoef, floorCoef), 0, 1)
        end
      end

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

  -- Synchronized Exhaust Bangs, Crackles & Flames
  if anyAlsFiring then
    bangTimer = max(bangTimer - dt, 0)

    -- Double-bang follow-up for authentic irregular WRC rally crackle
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
      -- Sync bangs directly to spark-cut events during 2-Step & Rolling ALS!
      sparkCutJustFired = false
      if bangTimer <= 0 then
        shouldFireBang = true
      end
    elseif (activeRole == "als" or activeRole == "manual") and bangTimer <= 0 and maxAppliedCoef > 0.08 then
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
  doubleBangPending = false
  sparkCutArmed = false
  sparkCutLatched = false
  sparkCutJustFired = false
  rollingLockAV = nil
  manualHoldActive = false

  for _, ctx in ipairs(engines) do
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
