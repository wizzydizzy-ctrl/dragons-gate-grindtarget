-- Type grindtarget start inside a Target Room in the practice yard.
-- It trains the lowest-level unfinished weapon skill first. Dedicated Psionics practice is manual.
-- A skill with zero uses remaining is skipped. At the end, train the skills manually.
-- Carry a blowgun, darts, a throwing dagger, a regular dagger, a club, and a short spear.
-- A held quiver of darts can stay in the other hand.
-- Try from the current rank. Reposition after the game reports a range problem.
-- Sharp, blunt, and piercing practice disarm first while Disarming needs uses and fatigue is at least 3.
-- Psi Dart waits for at least 2 fatigue and keeps 1 psi in reserve.
-- Psycians and Psions also cast one Psi Dart between weapon attacks while Psionics needs uses.
-- Visits the Training Grounds healer at 4 fatigue or less in every practice stage.
-- Restocks two practice weapons at the Academy Supply Depot when no usable copies remain.
-- grindtarget start [missile|thrown|sharp|blunt|pierce|psi] starts at an optional stage.
-- grindtarget train visits the Academy Training Center, runs DGHUD trainall, and resumes practice.
-- grindtarget toggles the routine. grindtarget status reports progress.
-- grindtarget disarm [on|off] controls whether melee attempts to disarm.
-- grindtarget psi [on|off] controls Psi Dart between weapon attacks.

if _G.GrindTarget and _G.GrindTarget.isRunning() then _G.GrindTarget.stop("Reloading.") end
local settings = ...
settings = type(settings) == "table" and settings or {}
local stance = settings.stance
local disarmEnabled = settings.disarmEnabled ~= false
local psiFollowupEnabled = settings.psiFollowupEnabled ~= false
local GrindTarget = {}
local session
local defaultDartCost = 4
local walkAttempts = 3
local healerRoom = 184
local serviceCombatWait = 35
local trainerRoom = 199
local supplyRoom = 5130
local academyRoute = {
    [11934] = { "south", 38, "north" },
    [11935] = { "east", 38, "west" },
    [9147] = { "north", 38, "south" },
    [38] = { "go door", 174, "go door" },
    [174] = { "east", 173, "west" },
    [173] = { "go arch", 178, "go arch" },
    [178] = { "north", 179, "south" },
    [179] = { "west", healerRoom, "east" },
}
local supplyStep = { "northwest", supplyRoom, "southeast" }
local trainerStep = { "east", trainerRoom, "west" }
local targetRooms = { [38] = true, [11934] = true, [11935] = true, [9147] = true }
local stages = {
    { key = "missile", skill = "missile weapons", label = "Missile Weapons", selector = "blowgun", ranged = true,
        stock = "simple wooden blowgun" },
    { key = "thrown", skill = "thrown weapons", label = "Thrown Weapons", selector = "throw", ranged = true,
        stock = "short simple wooden throwing dagger" },
    { key = "sharp", skill = "sharp weapons", label = "Sharp Weapons", selector = "dagger",
        stock = "short simple wooden dagger" },
    { key = "blunt", skill = "blunt weapons", label = "Blunt Weapons", selector = "club",
        stock = "short simple wooden club" },
    { key = "pierce", skill = "piercing weapons", label = "Piercing Weapons", selector = "spear",
        stock = "short simple wooden spear" },
    { key = "psi", skill = "psionics", label = "Psionics" },
    { key = "disarm", skill = "disarming", label = "Disarming" },
}
local disarmStage = #stages
local knownSkills = { disarming = true, ["throw weapons"] = true }
for _, stage in ipairs(stages) do knownSkills[stage.skill] = true end
local competingTriggers = { "Hunting", "Grinding", "First Aid", "Looking", "Lay hands" }
local equipmentCommands = { ready = true, wear = true, remove = true, unready = true }
local targetActions = { attack = true, disarm = true, fire = true, psi = true, throw = true }
local conflictingCommands = { nock = true, load = true, fire = true, throw = true, get = true, kill = true,
    attack = true, att = true, disarm = true,
    adv = true, advance = true, ret = true, retreat = true, psi = true, psionic = true }

local function say(message)
    echo("\n[GrindTarget] " .. message .. "\n")
end

local function state()
    local char = gmcp and gmcp.Char or {}
    local room = gmcp and gmcp.Room and gmcp.Room.Info or {}
    return char.Status or {}, char.Vitals or {}, room
end

local function canUsePsi(status)
    local race, class = tostring(status.race or ""):lower(), tostring(status.class or ""):lower()
    return race == "psycian" or class == "psion"
end

local function currentHud(status)
    if settings.game then return settings.game.activeController(status.name, true) end
    local hud = DGHUD and DGHUD.controller
    if not hud or not hud.started or not hud.character_entry_started then return end
    local character = tostring(status.name or ""):lower():match("^%s*(%S+)")
    if character and character == tostring(hud.character_entry_name or ""):lower():match("^%s*(%S+)") then return hud end
end

local function hudReportPending(hud, key, now, room)
    local quiet = hud and hud.quiet_refresh
    local batch = quiet and quiet.active
    return batch and batch.expires and batch.expires > now and not batch.cancelled and not batch.interrupted
        and batch.wanted and batch.wanted[key] and not (batch.visible and batch.visible[key])
        and (key ~= "tac" or (tonumber(batch.room) == room and not batch.moved and not batch.rosterChanged))
end

local function freshHudTactics(hud, room, clock)
    local tactical = hud and hud.tactical
    local at = tactical and tactical.recorded
    if not at or at > clock or clock - at > 8 or tactical.stale or tactical.failure or tactical.pending
        or tonumber(tactical.room) ~= room or type(tactical.ranks) ~= "table" then return end
    return { ranks = tactical.ranks, at = at }
end

local function clean(line)
    line = line:match("^[%s%c]*(.-)[%s%c]*$")
    line = line:gsub("^%[%d+%]%s+%d+/%d+ hp,%s*%d+/%d+ ftg%s*>", ">")
    return (line:gsub("^>[%s%c]*(%S)", "%1"))
end

local function itemName(label)
    return (label:lower():gsub("^an? ", ""):gsub("^some ", ""):gsub("^the ", ""):gsub("%s+$", ""))
end

local function hasWord(name, selector)
    for word in name:gmatch("[a-z][a-z'-]*") do
        if word:sub(1, #selector) == selector then return true end
    end
    return false
end

local function fits(stage, name)
    if not stage.selector or name:find("%f[%a]broken%f[%A]") or not hasWord(name, stage.selector) then return false end
    if stage.key == "sharp" then return not name:find("throwing", 1, true) end
    if stage.key == "thrown" then return name:find("throwing", 1, true) ~= nil end
    return true
end

local function weaponBase(name)
    return (name:gsub("^broken%s+", ""):gsub("^damaged%s+", ""):gsub("%s+broken$", ""))
end

local function weaponStage(name)
    local base = weaponBase(name)
    for _, stage in ipairs(stages) do
        if fits(stage, base) then return stage end
    end
end

local function numberedItem(selector, ordinal)
    return ordinal == 1 and selector or ordinal .. " " .. selector
end

local function missingItem(reply)
    return reply:match("^i see no ") or reply:match("^i don't see ")
        or reply:match("^you don't see ") or reply:match("^you don't have ") or reply:match("^you have no ")
end

function GrindTarget.stop(reason, keepTraining)
    local active = session
    if not active then return end
    session = nil
    local pending = active.pending
    if not keepTraining and pending and pending.kind == "trainAll" then
        local operation = pending.quick.current
        if operation and (operation == pending.operation or pending.starting and operation.name == "trainall") then
            pending.quick:cancel("stopped")
        end
    end
    if active.timer then killTimer(active.timer) end
    if active.trigger then killTrigger(active.trigger) end
    for _, id in ipairs(active.handlers) do killAnonymousEventHandler(id) end
    for _, name in ipairs(active.paused) do enableTrigger(name) end
    say(reason or "Stopped.")
end

function GrindTarget.isRunning()
    return session ~= nil
end

function GrindTarget.pauseForUpdate()
    local previous = session
    GrindTarget.stop("Paused to apply the update.", true)
    return previous
end

local function issue(command, kind, details)
    local now = getEpoch()
    local pending = details or {}
    pending.command, pending.kind, pending.deadline = command, kind, now + 10
    if targetActions[kind] and session.rangeErrors == 0 then
        local status = state()
        -- The HUD marks TAC stale when KILL is sent, even if it is rejected.
        pending.tactical = freshHudTactics(currentHud(status), session.room, os.time())
    end
    session.pending, session.readyAt = pending, now + 0.4
    session.sending = true
    send(command)
    if session then session.sending = nil end
end

local function complete(now, seconds)
    session.pending = nil
    session.readyAt = math.max(session.readyAt, now + (seconds or 0.25))
end

local function checkLocation(status, room)
    local trip, roomId = session.trip, tonumber(room.num)
    if trip and trip.awaitingEntry and not status.name then return false end
    if status.name ~= session.name then
        GrindTarget.stop("Character changed.")
        return false
    end
    if trip and trip.awaitingEntry then
        if not trip.welcomed or roomId ~= trainerRoom then return false end
        trip.awaitingEntry, trip.welcomed, trip.returning = nil, nil, true
        session.readyAt = getEpoch() + 1
    end
    if roomId == (trip and trip.room or session.room) then return true end
    local pending = session.pending
    if trip and pending and pending.kind == "tripWalk" and roomId == pending.destination then
        trip.room, trip.walkFailures = roomId, nil
        complete(getEpoch())
        return true
    end
    GrindTarget.stop("Room changed unexpectedly.")
    return false
end

local function routeStep(trip, room)
    if trip.stock and room == 173 then return supplyStep end
    if trip.training and room == 178 then return trainerStep end
    return academyRoute[room]
end

local function nextTripCommand(active)
    local trip = active.trip
    if not trip.returning then
        if trip.stock and trip.room == supplyRoom then
            if trip.itemId then return "shop buy " .. trip.itemId, "supplyBuy" end
            return "shop list all", "supplyList"
        end
        if trip.training and trip.room == trainerRoom then return "trainall", "trainAll" end
        if not trip.stock and trip.room == healerRoom then return "shop heal all", "healShop" end
        local step = routeStep(trip, trip.room)
        return step[1], "tripWalk", step[2]
    end
    if trip.room == active.room then return end
    local destination = active.room
    local step = routeStep(trip, destination)
    while step[2] ~= trip.room do
        destination = step[2]
        step = routeStep(trip, destination)
    end
    return step[3], "tripWalk", destination
end

local function trainAtAcademy(active)
    local hud = currentHud(state())
    if not hud or type(hud.runQuickAction) ~= "function" or not hud.quick_actions then
        say("DGHUD trainall is unavailable. Returning to the Target Room.")
        active.trip.returning = true
        return
    end
    local quick = hud.quick_actions
    local now = getEpoch()
    if quick:busy() or (hud.collector and hud.collector.active) or (hud.quiet_refresh and hud.quiet_refresh.active) then
        active.trip.waitingForHudAt = active.trip.waitingForHudAt or now
        if now - active.trip.waitingForHudAt >= 15 then
            say("DGHUD is still busy. Returning to the Target Room.")
            active.trip.returning = true
        end
        return
    end
    active.trip.waitingForHudAt = nil
    local pending = { kind = "trainAll", command = "trainall", quick = quick, deadline = now + 90, starting = true }
    active.pending, active.readyAt = pending, now + 0.75
    local called, started, reason = pcall(hud.runQuickAction, hud, "trainall")
    pending.starting = nil
    if session ~= active or active.pending ~= pending then return end
    if pending.combatBlocked then return end
    if called and started then
        pending.operation = quick.current
    else
        say(called and tostring(reason or "Trainall could not start.") or "DGHUD trainall failed to start.")
        active.trip.returning = true
        complete(now)
    end
end

local function runTrip(active)
    local trip = active.trip
    if trip.returning and trip.room == active.room then
        active.trip = nil
        if trip.stock then
            active.carried, active.lastRestockStage = nil, trip.stage
        end
        if trip.training then
            active.skills, active.levels, active.skippedWeapons = {}, {}, {}
            active.scanned, active.rotationKnown, active.preferredStage = false, false, nil
            active.skillReport, active.skillRequestedAt = nil, nil
            active.lastSkillReportAt = trip.trainedAt
            active.hudSkillSnapshot = nil
            active.attacks, active.hits, active.disarmAttempts, active.unchanged = 0, 0, 0, 0
            active.awaitingHit, active.carried, active.loaded = nil, nil, false
            active.rangeAction, active.requiredPsi, active.requiredDisarmFatigue = nil, nil, nil
            active.psiReading, active.psiBalance = nil, nil
        end
        active.index, active.disarmed, active.rangeErrors = 1, false, 0
        active.targetCount, active.rangeCheck, active.rangeMove, active.rangeMoveTarget = nil, nil, nil, nil
        active.sweepRecheck, active.nextPsiCheck, active.waitingFor = nil, nil, nil
        active.lastCombatAt = nil
        active.progressReports = 0
        say("Back in the same Target Room. Resuming practice.")
        return
    end
    local command, kind, destination = nextTripCommand(active)
    if (kind == "healShop" or kind == "trainAll") and active.lastCombatAt
        and getEpoch() < active.lastCombatAt + serviceCombatWait then return end
    if kind == "trainAll" then return trainAtAcademy(active) end
    issue(command, kind, { destination = destination })
end

local function observeTraining(line, now)
    local trip = session.trip
    if not trip or not trip.training or trip.room ~= trainerRoom then return end
    if trip.awaitingEntry then
        local name = line:match("^welcome to dragon's gate, ([^ !]+).*!$")
        if name == session.name:lower():match("^%s*(%S+)") then trip.welcomed = true end
        return
    end
    local pending = session.pending
    if (pending and pending.kind == "trainAll") or (trip.trainingFinishedAt and now <= trip.trainingFinishedAt + 2) then
        if line:match("^there you are given advanced instruction in .- skill until your return%.$") then
            trip.trainedAt = os.time()
        elseif line:match("^it will take about .- %(real%-time%) to complete your training%.%.%.$")
            or line:match("^as this character is out%-of%-play until ") then
            trip.awaitingEntry, trip.returning = true, false
            complete(now)
            say("Training takes your character out of play. Re-enter with the same character to continue the return trip.")
        elseif pending and not pending.combatBlocked and line == "you cannot do that while in combat!" then
            pending.combatBlocked = now
            local operation = pending.quick.current
            if operation and (operation == pending.operation or pending.starting and operation.name == "trainall") then
                pending.quick:cancel("combat")
            end
        end
    end
end

local function finishTraining(pending, now)
    if pending.combatBlocked then
        say("Combat blocked training. Trying again in five seconds.")
        return complete(now, math.max(0, pending.combatBlocked + 5 - now))
    elseif pending.operation and pending.quick.current == pending.operation then
        if now < pending.deadline then return end
        pending.quick:cancel("timeout")
        say("Trainall took too long to finish. Returning to the Target Room.")
    end
    if pending.operation and pending.operation.error then
        say("Trainall ended early. Returning to the Target Room.")
    end
    local training = pending.operation and pending.operation.training
    if training and training.success > 0 then session.trip.trainedAt = os.time() end
    session.trip.trainingFinishedAt, session.trip.returning = now, true
    complete(now, 1.5)
end

local function competingScript()
    for name, package in pairs(DGCombatPackages and DGCombatPackages.entries or {}) do
        if name ~= "GrindTarget" and package.isRunning and package.isRunning() then return package.name end
    end
    if GrindShield and GrindShield.isRunning and GrindShield.isRunning() then return "GrindShield" end
    if OldCemeteryHunt and OldCemeteryHunt.running then return "TheHunt" end
end

local function readRoundtime(vitals, now)
    local rt = tonumber(vitals.roundtime)
    if rt ~= nil and rt >= 0 and rt ~= session.roundtime then
        session.roundtime = rt
        session.gmcpReadyAt = now + rt + (rt > 0 and 0.2 or 0)
    end
end

local function readySkill(name, remaining)
    name = name == "throw weapons" and "thrown weapons" or name
    if knownSkills[name] then session.skills[name] = remaining end
end

local function targetOrdinal(n)
    if n == 1 then return "target" end
    local endings = { [1] = "st", [2] = "nd", [3] = "rd" }
    local suffix = n % 100 >= 11 and n % 100 <= 13 and "th" or endings[n % 10] or "th"
    return n .. suffix .. " target"
end

local function reapTarget()
    session.disarmed = false
    session.rangeErrors, session.unchanged = 0, 0
    session.awaitingHit = nil
end

local function advanceSweep(pending, now)
    if not pending.targetGone then session.index = session.index + 1 end
    session.disarmed, session.rangeMove, session.rangeErrors = false, nil, 0
    session.sweepRecheck = nil
    complete(now)
end

local function lowestWeaponSkill(active)
    local choice, lowest
    for index = 1, disarmStage - 1 do
        local stage = stages[index]
        local level = active.levels[stage.skill]
        if stage.selector and not active.skippedWeapons[stage.key]
            and active.skills[stage.skill] and active.skills[stage.skill] > 0
            and level and (not lowest or level < lowest) then
            choice, lowest = index, level
        end
    end
    return choice
end

local function skillCheckDue(active, remaining)
    local steady = (active.progressReports or 0) >= 2 and (remaining or 0) > 12
    return active.attacks >= (steady and 12 or 8) or active.hits >= (steady and 6 or 3)
end

local function hudCanCoverSkillCheck(hud, active, remaining, clock)
    local quiet = hud and hud.quiet_refresh
    local display = hud and hud.settings and hud.settings.display
    local sections = display and display.auto_refresh_sections
    local last = active.lastSkillReportAt
    if not quiet or not quiet.due or not display or (sections and sections.skills == false)
        or not last or (active.progressReports or 0) < 2 or (remaining or 0) <= 12
        or (active.skills.disarming > 0 and active.skills.disarming <= 8) then return false end
    local period = tonumber(display.auto_refresh_seconds) or 0
    -- Keep practicing if the HUD is due soon. Bound the wait if it is busy
    -- or its response is incomplete, and check sooner during a dry streak.
    return period > 0 and period <= 60 and quiet.due <= clock + 12 and clock < last + period + 10
        and active.attacks < 16 and active.hits < 10
end

local function recordSkills(report, now)
    local stage = stages[session.stage]
    local before = session.skills[stage.skill]
    for label, remaining in pairs(report.rows) do
        -- The immediate readiness message can arrive before a report finishes.
        if session.skills[label] ~= 0 then readySkill(label, remaining) end
    end
    for label, level in pairs(report.levels) do session.levels[label] = level end
    session.disarmAttempts = 0
    session.skillReport, session.skillRequestedAt = nil, nil
    session.lastSkillReportAt = report.hudAt or os.time()
    if session.pending and session.pending.kind == "skill" then
        session.scanned = true
        complete(now)
    end
    if report.stage ~= session.stage or report.rows[stage.skill] == nil or session.stage == disarmStage then return end
    session.scanned = session.scanned or session.skills.disarming ~= nil
    local remaining = session.skills[stage.skill]
    if before == remaining and remaining > 0 then
        if skillCheckDue(session, remaining) then
            session.attacks, session.hits = 0, 0
            session.unchanged = session.unchanged + 1
            session.progressReports = 0
            if session.unchanged >= 2 then reapTarget() end
        end
    else
        session.attacks, session.hits, session.unchanged = 0, 0, 0
        session.progressReports = before and remaining < before and (session.progressReports or 0) + 1 or 0
    end
end

local function reuseHudSkills(hud, status, now, clock)
    local active = session
    if not hud or active.skillReport or (active.pending and active.pending.kind == "skill") then return end
    local quiet = hud.quiet_refresh
    local at = quiet and quiet.updated and quiet.updated.skill
    local snapshot = hud.collector and hud.collector.snapshot and hud.collector.snapshot.skills
    if not at or at > clock or clock - at > 30 or (active.lastSkillReportAt and at <= active.lastSkillReportAt)
        or not snapshot or not snapshot.items or snapshot == active.hudSkillSnapshot
        or (quiet.pending and quiet.pending.skill) then return end
    local report = { rows = {}, levels = {}, stage = active.stage, hudAt = at }
    for _, row in ipairs(snapshot.items) do
        local label = type(row.name) == "string" and row.name:lower()
        if label == "throw weapons" then label = "thrown weapons" end
        if knownSkills[label] then
            report.rows[label], report.levels[label] = tonumber(row.remain), tonumber(row.level)
        end
    end
    local canPsi = canUsePsi(status)
    for _, stage in ipairs(stages) do
        if (stage.key ~= "psi" or canPsi) and (not report.rows[stage.skill] or not report.levels[stage.skill]) then return end
    end
    active.hudSkillSnapshot, active.scanned = snapshot, true
    recordSkills(report, now)
end

local function readSkills(line, lower, now)
    if lower:match("^skill%s+remain%s+level$") then
        session.skillReport = { rows = {}, levels = {}, stage = session.stage, lastLine = now }
        return true
    end
    local report = session.skillReport
    if not report then return end
    local label, left, level = lower:match("^%*?([%a ]-)%s+(%d+)%s+(%d+)%s*$")
    if label then
        label = label == "throw weapons" and "thrown weapons" or label
        if knownSkills[label] then
            report.rows[label], report.levels[label] = tonumber(left), tonumber(level)
        end
        report.lastLine = now
        return true
    end
    if line == ">" and next(report.rows) then recordSkills(report, now); return true end
end

local function roomOffset(pending)
    local count, distance, largest, tied = 0, nil, 0, false
    for offset, targets in pairs(pending.ranks) do
        count = count + targets
        if targets > largest then
            distance, largest, tied = offset, targets, false
        elseif targets == largest then
            tied = true
        end
    end
    return count, not tied and distance or nil
end

local function finishSupplyList(pending, now)
    local trip = session.trip
    if pending.itemId then
        trip.itemId, trip.itemName = pending.itemId, pending.itemName
    else
        say("The Supply Depot has no available " .. trip.stock .. ". Returning to the Target Room.")
        trip.returning = true
    end
    complete(now)
end

local function supplyItemPriority(trip, name)
    if name == trip.preferredStock then return 2 end
    if name == trip.stock then return 1 end
    return 0
end

local function readReport(pending, line, lower, now)
    if pending.kind == "inventory" then
        if line == "Items equipped:" then pending.section = "equipped"
        elseif line == "Items carried:" then pending.section = "carried"
        elseif pending.section and line:match("^Your inventory totals ") then
            session.weapon, session.carried = pending.weapon, pending.carried
            complete(now)
        elseif pending.section then
            local label, slot
            if settings.game then label, slot = settings.game.inventoryLabel(line, true)
            else label, slot = line:match("^(.-)%s+%[[%d.]+%s+lbs?%]%.?%s*(.*)$") end
            if label and pending.section == "carried" then
                pending.carried[#pending.carried + 1] = itemName(label .. (slot:find("broken",1,true) and " broken" or ""))
            elseif label and (slot:find("(right hand)", 1, true) or slot:find("(left hand)", 1, true)
                or slot:find("(both hands)", 1, true)) then
                local held = itemName(label .. (slot:find("broken", 1, true) and " broken" or ""))
                if weaponBase(held):match("^quiver of .-%f[%a]darts?%f[%A]") then return true end
                if pending.weapon then
                    GrindTarget.stop("More than one held item besides the dart quiver. Free your weapon hand before starting.")
                else
                    pending.weapon = held
                end
            end
        end
    elseif pending.kind == "supplyList" then
        if lower:match("^id#%s+item type%s+item name") then
            pending.lastLine = now
        elseif pending.lastLine then
            local id, name, stock = lower:match("^(%d+)%s+%S+%s+(.-)%s+yes%s+x(%d+)%s+")
            if id then
                pending.lastLine = now
                local priority = supplyItemPriority(session.trip, name)
                if tonumber(stock) > 0 and priority > (pending.itemPriority or 0) then
                    pending.itemId, pending.itemPriority = tonumber(id), priority
                    pending.itemName = name
                end
            elseif line == ">" then
                finishSupplyList(pending, now)
            end
        elseif lower == "you cannot do that while in combat!" then
            complete(now, 2)
        end
    elseif pending.kind == "tac" then
        if lower:match("^standing in this rank ") then pending.rank, pending.lastRow = 0, now
        else
            local front = lower:match("^standing in front of you at (%d+) uds?,")
            local back = lower:match("^standing behind you at (%d+) uds?,")
            if front or back then
                pending.rank, pending.lastRow = front and tonumber(front) or -tonumber(back), now
            elseif pending.rank ~= nil then
                local cleanRoster = lower:gsub("%s+", " ")
                if cleanRoster:match("^[%a][%a ,'*%-]*$") and not cleanRoster:match("^you ") then
                    local roster = (pending.rosterTail or "") .. cleanRoster
                    local _, count = roster:gsub("%f[%a]practice target%f[%A]", "")
                    pending.rosterTail = roster:match("%f[%a]practice$") and "practice " or nil
                    if count > 0 then
                        pending.ranks[pending.rank] = (pending.ranks[pending.rank] or 0) + count
                        pending.lastRow = now
                    end
                end
            end
        end
        if lower:match("^standing ") then pending.rosterTail = nil end
        if line == ">" and pending.lastRow then pending.finish = true end
    else
        return false
    end
    return true
end

local function reply(pending, lower, now)
    local kind = pending.kind
    if kind == "healShop" then
        if lower == "you are healed and restored to full vitality!" then
            session.trip.returning = true
            session.psiReading, session.psiBalance = nil, nil
            if session.lastCombatAt then
                say(("Shop heal confirmed %.1f seconds after the last practice combat action.")
                    :format(now - session.lastCombatAt))
            end
            return complete(now)
        end
        if lower == "you cannot do that while in combat!" then return complete(now, 2) end
        return
    end
    if kind == "supplyBuy" then
        local trip = session.trip
        local item = lower:match("^the merchant accepts your .- and hands you (.-)%.$")
        if item then
            if itemName(item) ~= trip.itemName then
                return GrindTarget.stop("The Supply Depot handed you " .. item .. ". Check your inventory before restarting.")
            end
            trip.bought = trip.bought + 1
            trip.returning = trip.bought >= 2
            return complete(now)
        end
        if lower == "you cannot do that while in combat!" then return complete(now, 2) end
        if lower:match("^you cannot carry ") or lower:match("^you can't carry ") or lower:find("no room", 1, true)
            or lower:find("too heavy", 1, true) or lower:find("not enough money", 1, true)
            or lower:find("cannot afford", 1, true) or lower:find("sold out", 1, true)
            or lower:match("^the merchant .- have any") then
            say("The Supply Depot refused the purchase. Returning to the Target Room.")
            trip.returning = true
            return complete(now)
        end
        return
    end
    if kind == "tripWalk" then
        if session.trip.training and lower:find("while in combat", 1, true) then return complete(now, 5) end
        if lower == "you cannot move in that direction." or lower == "you cannot go that way."
            or lower:match("^.- blocks your way") or lower:match("^.- blocks your path")
            or lower:match("^the .-door is closed[.!]$") or lower:match("^the .-door is locked[.!]$")
            or lower:find("while in combat", 1, true) then
            local trip = session.trip
            trip.walkFailures = (trip.walkFailures or 0) + 1
            if trip.walkFailures >= walkAttempts then
                return GrindTarget.stop(("%s route blocked in room %d on '%s' after %d attempts.")
                    :format(trip.stock and "Supply Depot" or "Healer", trip.room, pending.command, walkAttempts))
            end
            return complete(now, 2)
        end
        return
    end
    if kind == "inspectWeapon" then
        local label = lower:match("^it looks like (.-)%.$")
        if label then
            local work = session.weaponCheck
            local item = itemName(label)
            local broken = item:find("%f[%a]broken%f[%A]") ~= nil
            if broken == work.discard and weaponBase(item) == work.weapon then
                work.confirmed = pending.selector
            end
            return complete(now)
        end
        if missingItem(lower) or lower:match("^you cannot see ") then return complete(now) end
        return
    end
    if kind == "discardWeapon" then
        local thrown = lower:match("^you throw your (.-) which flies")
        if thrown then
            if thrown:match("^broken%s+") and weaponBase(thrown) == pending.weapon then
                session.brokenWeapon, session.weaponCheck = nil, nil
            else
                say("The game reported a different item. Checking inventory for the broken " .. pending.weapon .. ".")
                if session.weaponCheck then session.weaponCheck.retry = true end
            end
            session.carried = nil
            return complete(now)
        end
        if missingItem(lower) or lower:match("^you cannot ") or lower:find("perfectly good weapon", 1, true) then
            if session.weaponCheck then session.weaponCheck.retry = true end
            session.carried = nil
            return complete(now)
        end
        return
    end
    local sweeping = session.stage == disarmStage
    local targetAction = targetActions[kind]
    if targetAction and (lower == "but the practice target is dead!"
        or lower:match("^but the %d+%a+ practice target is dead!$")
        or lower == "you need only to search or strip the dead."
        or (kind == "psi" and lower == "the dead make poor targets.")) then
        if sweeping then return advanceSweep(pending, now) end
        reapTarget()
        return complete(now, 0.75)
    end
    local direction = lower:match("^you must (advance) to that target")
        or lower:match("^you must (retreat) to that target")
    local tooClose = lower:match("^you're too close") or lower:match("^you are too close")
    local tooFar = lower:find("too far", 1, true) or lower:find("out of range", 1, true)
    if targetAction and (direction or tooClose or tooFar
        or lower:match("^you must move closer to your opponent") or lower:find("same rank", 1, true)) then
        if pending.betweenAttacks then return complete(now) end
        if kind == "disarm" and not sweeping and pending.targetIndex ~= 1 then return complete(now) end
        session.rangeErrors = session.rangeErrors + 1
        local target = kind == "disarm" and targetOrdinal(pending.targetIndex or session.index) or "target"
        if session.rangeErrors >= 4 then
            return GrindTarget.stop("Could not get into range for " .. pending.command .. ".")
        end
        local ranged = kind == "fire" or kind == "throw" or kind == "psi"
        if direction and not ranged then
            session.rangeMove = direction .. " " .. target
            session.rangeMoveTarget = target
            session.rangeAction = kind
        elseif tooClose and ranged and session.rangeErrors == 1 then
            session.rangeMove = "ret 1"
            session.rangeAction = kind
        else
            session.rangeCheck = { target = target, ranged = ranged, tooClose = tooClose, tooFar = tooFar,
                tactical = pending.tactical }
            session.rangeAction = kind
        end
        return complete(now)
    end
    if kind == "move" and direction and pending.target then
        if pending.abandonedDisarmMove then return complete(now) end
        session.rangeErrors = session.rangeErrors + 1
        if session.rangeErrors >= 4 then return GrindTarget.stop("Could not reach " .. pending.target .. ".") end
        session.rangeMove = direction .. " " .. pending.target
        session.rangeMoveTarget = pending.target
        return complete(now)
    end
    if kind == "move" and (missingItem(lower) or lower:match("^but the .-practice target is dead!")
        or lower == "you need only to search or strip the dead.") then
        reapTarget()
        return complete(now)
    end
    if lower == "i don't see what you are referring to." or lower:match("^i see no .+ in the room") then
        if kind == "recover" then
            session.replacementName = weaponBase(session.thrownWeapon)
            session.thrownWeapon, session.carried = nil, nil
            say("The throwing dagger is missing. Checking for a spare.")
            return complete(now)
        end
        if sweeping and targetAction then
            if pending.targetGone then return advanceSweep(pending, now) end
            if session.sweepRecheck == session.index then return advanceSweep(pending, now) end
            -- Recount before skipping an ordinal the game did not find.
            session.sweepRecheck = session.index
            session.rangeCheck = { recount = true }
            session.targetCount = nil
            return complete(now, 0.6)
        elseif targetAction then
            reapTarget()
            return complete(now, 2)
        end
    end
    if kind == "psi" and (lower:match("^you don't have enough psi") or lower:match("^you do not have enough psi")
        or lower:match("^you have insufficient psi") or lower:match("^you try, but find you don't have enough energy")) then
        if pending.betweenAttacks then
            session.psiReading, session.psiBalance = pending.psiReading, 0
            return complete(now)
        end
        session.requiredPsi = math.max(session.dartCost or defaultDartCost, (pending.psi or 0) + 1)
        return complete(now, 5)
    end
    if kind == "disarm" and sweeping and (lower:find("don't have enough energy", 1, true)
        or lower:find("too fatigued", 1, true) or lower:find("too tired", 1, true)) then
        local _, vitals = state()
        session.requiredDisarmFatigue = math.max(3, (tonumber(vitals.fatigue) or 0) + 1)
        if session.requiredDisarmFatigue > (tonumber(vitals.fatigue_max) or math.huge) then
            return GrindTarget.stop("The game rejected disarm at full fatigue.")
        end
        return complete(now, 5)
    end
    if lower:find("too tired", 1, true) or lower:find("too fatigued", 1, true)
        or lower:find("don't have enough energy", 1, true) then
        if pending.betweenAttacks then return complete(now) end
        return GrindTarget.stop("Too fatigued to continue. Recover and run grindtarget start.")
    end
    if kind == "move" and (lower:match("^you advance ") or lower:match("^you retreat ")) then
        return complete(now)
    elseif kind == "unready" and (lower:match("^you return your ") or lower:match("^you sling your ")
        or lower:match("^you unready your ") or lower:match("^you remove your ")) then
        if session.brokenWeapon then session.carried = nil
        elseif session.carried and session.weapon then table.insert(session.carried, session.weapon) end
        session.weapon, session.loaded = nil, false
        return complete(now)
    elseif kind == "ready" then
        local weapon = lower:match("^the (.+) is now your ready weapon%.$")
        if weapon then
            session.weapon, session.loaded = weapon, false
            if not fits(stages[session.stage], weapon) or (pending.weapon and weaponBase(weapon) ~= pending.weapon) then
                return GrindTarget.stop("The game readied " .. weapon .. ". Check the weapon selectors.")
            end
            if pending.weapon then
                session.carried, session.weaponCheck = nil, nil
            elseif session.carried and pending.index then
                table.remove(session.carried, pending.index)
            end
            session.replacementName, session.lastRestockStage = nil, nil
            return complete(now)
        end
        if pending.weapon and missingItem(lower) then
            session.carried = nil
            return complete(now)
        end
        if lower:match("^you already have a weapon readied") then
            return GrindTarget.stop("The game reports another readied weapon. Check your equipment.")
        end
    elseif kind == "nock" and (lower == "done." or lower:match("^your .+ is already loaded!$")
        or lower:match("^you nock ")) then
        session.loaded = true
        return complete(now)
    elseif kind == "fire" and lower:match("^you must load or nock ") then
        session.loaded = false
        return complete(now)
    elseif kind == "throw" and lower:match("^to throw that at an enemy, ready it and attack%.?$") then
        return GrindTarget.stop("The game rejected the readied throwing weapon. Check your gear.")
    elseif kind == "disarm" then
        local failed = lower:match("^you fail to disarm .-practice target!")
        local succeeded = lower:match("^you successfully disarm .-practice target ")
        if succeeded or failed then session.lastCombatAt = now end
        if succeeded or lower == "but the target is not armed!"
            or (failed and pending.targetDisarmed and not pending.targetGone) then
            if sweeping then return advanceSweep(pending, now) end
            if pending.targetIndex == 1 and not pending.targetGone then session.disarmed = true end
            session.rangeErrors = 0
            return complete(now)
        end
        if failed then
            session.rangeErrors = 0
            return complete(now, 0.5)
        end
    elseif kind == "recover" then
        local pickedUp = lower:match("^you pick up (.+)%.$")
        if pickedUp then
            local item = itemName(pickedUp)
            if item:match("^broken%s+") and weaponBase(item) == weaponBase(session.thrownWeapon) then
                session.brokenWeapon, session.replacementName = weaponBase(item), weaponBase(item)
                session.thrownWeapon, session.carried = nil, nil
                return complete(now)
            end
            if item ~= session.thrownWeapon then
                return GrindTarget.stop("Recovered a different item. Check the throwing dagger before restarting.")
            end
            if session.carried then table.insert(session.carried, session.thrownWeapon) end
            session.thrownWeapon = nil
            return complete(now)
        end
        if lower:find("no room in your inventory", 1, true) or lower:find("too heavy", 1, true) then
            return GrindTarget.stop("Could not recover the throwing dagger. Check your inventory space.")
        end
    end
    if kind == "psi" then
        if lower == "you just don't have the energy for that!" then
            if pending.betweenAttacks then session.psiReading, session.psiBalance = pending.psiReading, 0 end
            return complete(now, 2)
        end
        if lower == "you fail to focus your concentration properly." then
            if not pending.betweenAttacks then session.attacks = session.attacks + 1 end
            return complete(now, 1)
        end
        local points = tonumber(lower:match("^you expend (%d+) psi points?%.$"))
        if points then
            session.lastCombatAt = now
            session.dartCost, session.requiredPsi, session.rangeErrors = points, nil, 0
            session.psiReading = pending.psiReading
            session.psiBalance = math.max(0, pending.psi - points)
            if not pending.betweenAttacks then session.attacks, session.hits = session.attacks + 1, session.hits + 1 end
            return complete(now, 0.5)
        end
    end
    if (kind == "fire" and lower:match("^you fire your .- at the .-practice target!"))
        or (kind == "throw" and lower:match("^you throw your .- at the .-practice target!"))
        or (kind == "attack" and lower:match("^you .* at the .-practice target!")) then
        session.lastCombatAt = now
        session.loaded, session.rangeErrors = false, 0
        session.psiFollowup = psiFollowupEnabled
        if kind == "throw" then session.thrownWeapon, session.weapon = session.weapon, nil end
        session.attacks = session.attacks + 1
        session.awaitingHit = true
        return complete(now, 0.5)
    end
    if lower:match("^you don't have ") or lower:match("^you do not have ") or lower:match("^you are unable to ") then
        if pending.betweenAttacks then return complete(now) end
        return GrindTarget.stop(pending.command .. " failed. " .. lower)
    end
end

local function observe(raw)
    if not session then return end
    if stance then stance.observe(raw) end
    local line, now = clean(raw), getEpoch()
    if DGAutoLight and DGAutoLight.waitForLocalLight(session, raw) then
        if not session.pending or session.pending.kind ~= "tripWalk" then session.pending = nil end
        session.rangeCheck, session.rangeMove, session.rangeMoveTarget, session.carried = nil, nil, nil, nil
        return
    end
    local lower = line:lower()
    observeTraining(lower, now)
    if lower:find("command queue cleared", 1, true) or lower:find("type-ahead queue full", 1, true) then
        return GrindTarget.stop("The game queue changed. Run grindtarget start when ready.")
    end
    local delay = tonumber(line:match("^%[([%d.]+) sec%. delay%]$"))
    if delay then
        session.textReadyAt = math.max(session.textReadyAt, now + delay + 0.25)
        if session.pending then session.pending.deadline = math.max(session.pending.deadline, session.textReadyAt + 4) end
        return
    end
    local psi = tonumber(lower:match("^hp:%s*%d+%s*/%s*%d+%s+ftg:%s*%d+%s*/%s*%d+%s+psi:%s*(%d+)%s*/%s*%d+$"))
    if psi then
        local _, vitals = state()
        session.psiReading, session.psiBalance = tonumber(vitals.psi), psi
        if session.pending and session.pending.kind == "psiHealth" then complete(now) end
        return
    end
    local skill = lower:match("^you now feel prepared to train further in (.-)[.!]$")
        or lower:match("^you are ready to train your skill in (.-)[.!]$")
    if skill then readySkill(skill, 0); return end
    if readSkills(line, lower, now) then return end
    local broken = lower:match("^your (.+) just broke!$")
    if broken then
        broken = weaponBase(itemName(broken))
        local held = session.weapon or session.thrownWeapon
        if weaponStage(broken) and (not held or weaponBase(held) == broken) then
            session.brokenWeapon, session.replacementName = broken, broken
            local pending = session.pending
            if session.thrownWeapon and weaponBase(session.thrownWeapon) == broken then
                session.thrownWeapon = nil
                if pending and pending.kind == "recover" then complete(now) end
            elseif pending and (pending.kind == "nock" or pending.kind == "fire" or pending.kind == "throw"
                or pending.kind == "attack" or pending.kind == "ready") then
                complete(now)
            end
        end
        -- Re-read the hand and carried gear before using a spare.
        session.carried, session.loaded = nil, false
        session.readyAt = math.max(session.readyAt, now + 0.5)
        return
    end
    local targetNumber, targetChange = lower:match("^the (%d+)%a+ practice target (.+)$")
    if not targetChange then targetChange = lower:match("^the practice target (.+)$") end
    local index = tonumber(targetNumber) or 1
    local arrivals = tonumber(lower:match("^(%d+) practice targets just wandered in"))
        or (lower:match("^a practice target just wandered in") and 1)
    local targetFell = targetChange and targetChange:match("^falls into several pieces")
    local targetCentered = targetChange and targetChange:match("^returns to center rank")
    local targetMoved = targetCentered or (targetChange and targetChange:match("^is knocked back"))
    local playerMoved = lower:match("^you are knocked back") or lower:match("^you have been knocked back")
        or lower:match("^you are sent reeling back")
    local pending = session.pending
    if targetFell or arrivals or targetMoved or playerMoved then
        if pending then pending.tactical = nil end
        if session.rangeCheck then
            session.rangeCheck.tactical, session.rangeCheck.requireScan = nil, true
        end
    end
    local tracked = session.stage == disarmStage and session.index or 1
    if playerMoved or (targetMoved and index == tracked) or (targetFell and index <= tracked) then
        session.rangeMove, session.rangeMoveTarget = nil, nil
        if targetCentered then session.rangeCheck = nil end
        if pending and pending.kind == "tac" and pending.recovery and not pending.recovery.recount then
            pending.rangeStale = true
        end
    end
    if targetFell then
        local pending = session.pending
        if session.stage == disarmStage and index == session.index then
            session.disarmed = false
        end
        if pending and pending.kind == "disarm" and index == (pending.targetIndex or session.index) then
            pending.targetGone = true
        end
        if index < session.index then session.index = session.index - 1 end
        if index == 1 and session.stage ~= disarmStage then
            session.disarmed, session.unchanged = false, 0
        end
        if index <= session.index then session.sweepRecheck = nil end
        if session.targetCount then session.targetCount = math.max(0, session.targetCount - 1) end
    elseif targetChange and index == session.index and targetChange:match("^was just disarmed by ") then
        local pending = session.pending
        if pending and pending.kind == "disarm" and pending.targetIndex == index and not pending.targetGone then
            -- Let the outstanding reply advance the index exactly once.
            pending.targetDisarmed = true
        elseif session.stage == disarmStage then
            session.index, session.sweepRecheck = index + 1, nil
        else
            session.disarmed = true
        end
    elseif arrivals and session.targetCount then
        session.targetCount = session.targetCount + arrivals
    end
    if session.awaitingHit and (lower:match("^the shot ") or lower:match("^the swing ")) then
        if lower:match("^the shot is ") or lower:match("^the swing is ") then session.hits = session.hits + 1 end
        session.awaitingHit = nil
    end
    if line == ">" and pending and pending.kind == "move" then pending.promptAt = pending.promptAt or now end
    if pending and not readReport(pending, line, lower, now) then reply(pending, lower, now) end
end

local function unreadyWeapon(stage)
    local verb = stage.key == "missile" and "unready " or "remove "
    issue(verb .. stage.selector, "unready")
end

local function verifyWeapon(active, stage, weapon, count, discard)
    local work = active.weaponCheck
    if not work or work.weapon ~= weapon or work.discard ~= discard then
        work = { weapon = weapon, discard = discard, tried = {} }
        active.weaponCheck = work
    end
    if work.confirmed then
        local selector = work.confirmed
        work.confirmed = nil
        if discard then return issue("throw " .. selector, "discardWeapon", { weapon = weapon }) end
        return issue("ready " .. selector, "ready", { weapon = weapon })
    end
    -- The server's selector order can differ from the printed inventory order.
    local keywords = stage.key == "sharp" and { "dagg", stage.selector } or { stage.selector }
    for _, keyword in ipairs(keywords) do
        for ordinal = 1, count do
            local selector = numberedItem(keyword, ordinal)
            if not work.tried[selector] then
                work.tried[selector] = true
                return issue("look at " .. selector, "inspectWeapon", { selector = selector })
            end
        end
    end
    if work.retry and not work.retried then
        work.tried, work.retried = {}, true
        return
    end
    GrindTarget.stop("Could not identify the " .. (discard and "broken " or "spare ") .. weapon .. " in inventory.")
end

local function recoverBrokenWeapon(active)
    if not active.carried then
        issue("inventory", "inventory", { carried = {} })
        return true
    end
    local broken = active.brokenWeapon
    local stage = weaponStage(broken)
    local selector = stage.selector
    -- Remove ambiguity between a carried broken copy and a weapon in hand.
    if active.weapon and hasWord(active.weapon, selector) then
        local heldStage = weaponStage(active.weapon)
        if not heldStage then
            GrindTarget.stop("Free the weapon hand before throwing the broken " .. broken .. ".")
            return true
        end
        unreadyWeapon(heldStage)
        return true
    end
    local count, found = 0, false
    for _, item in ipairs(active.carried) do
        if hasWord(item, selector) then
            count = count + 1
            if item:find("%f[%a]broken%f[%A]") and weaponBase(item) == broken then
                found = true
            end
        end
    end
    if found then
        verifyWeapon(active, stage, broken, count, true)
        return true
    end
    -- A shattered weapon may no longer be carried. Continue with the spare check.
    active.brokenWeapon, active.weaponCheck = nil, nil
    return false
end

local function ensureWeapon(stage)
    if not session.carried then
        issue("inventory", "inventory", { carried = {} })
    elseif session.weapon and fits(stage, session.weapon) then
        return true
    elseif session.weapon then
        local heldStage = weaponStage(session.weapon)
        if not heldStage then GrindTarget.stop("Free the weapon hand before starting with " .. session.weapon .. "."); return end
        if session.weapon:find("%f[%a]broken%f[%A]") then
            session.brokenWeapon = weaponBase(session.weapon)
            session.replacementName = session.brokenWeapon
            recoverBrokenWeapon(session)
        else
            unreadyWeapon(heldStage)
        end
    else
        local ordinal = 0
        local spareIndex, spareSelector
        for index, item in ipairs(session.carried) do
            if hasWord(item, stage.selector) then
                ordinal = ordinal + 1
                if fits(stage, item) then
                    if not spareIndex or weaponBase(item) == session.replacementName then
                        spareIndex, spareSelector = index, numberedItem(stage.selector, ordinal)
                    end
                    if not session.replacementName then break end
                end
            end
        end
        if spareIndex then
            if session.replacementName then
                return verifyWeapon(session, stage, weaponBase(session.carried[spareIndex]), ordinal, false)
            end
            return issue("ready " .. spareSelector, "ready", { index = spareIndex })
        end
        if targetRooms[session.room] and session.lastRestockStage ~= stage.key then
            session.trip = { room = session.room, stock = stage.stock, stage = stage.key, bought = 0 }
            if session.replacementName and fits(stage, session.replacementName) then
                session.trip.preferredStock = session.replacementName
            end
            say("Out of usable " .. stage.selector .. " weapons. Walking to the Academy Supply Depot for two replacements.")
            return runTrip(session)
        end
        if session.replacementName or session.lastRestockStage == stage.key or next(session.skippedWeapons) then
            session.skippedWeapons[stage.key] = true
            session.replacementName = nil
            return say("No usable " .. stage.selector .. " in carried inventory. Skipping " .. stage.label .. ".")
        end
        GrindTarget.stop("No usable " .. stage.selector .. " in carried inventory for " .. stage.label .. ".")
    end
end

local function finishTactics(pending, now)
    if pending.rangeStale then return complete(now) end
    local count, offset = roomOffset(pending)
    session.targetCount = count
    if count == 0 then session.disarmed = false end
    local recovery = pending.recovery
    if recovery and not recovery.recount and count > 0
        and (session.rangeAction ~= "disarm" or disarmEnabled) then
        if not recovery.ranged then
            local direction = offset and offset < 0 and "retreat" or "advance"
            session.rangeMove = direction .. " " .. recovery.target
            session.rangeMoveTarget = recovery.target
        elseif offset then
            local desired = offset < 0 and -1 or 1
            local adjustment = offset - desired
            if adjustment ~= 0 then
                session.rangeMove = (adjustment > 0 and "adv " or "ret ") .. math.abs(adjustment)
            else
                local direction = offset < 0 and "adv 1" or "ret 1"
                if recovery.tooFar then direction = offset < 0 and "ret 1" or "adv 1" end
                session.rangeMove = direction
            end
        end
    end
    complete(now)
end

local function reuseHudTactics(hud, recovery, now, clock)
    if recovery.requireScan then return end
    local tactical = freshHudTactics(hud, session.room, clock) or recovery.tactical
    if not tactical or tactical.at > clock or clock - tactical.at > 8 then return end
    local ranks = {}
    for _, rank in ipairs(tactical.ranks) do
        local count = 0
        for _, group in ipairs(rank.groups or {}) do
            if group.name:lower():gsub("%*$", "") == "practice target" then count = count + group.count end
        end
        ranks[rank.offset] = count
    end
    if ranks[0] == nil then return end
    finishTactics({ ranks = ranks, recovery = recovery }, now)
    return true
end

local function tryDisarm(target, vitals, waitForFatigue)
    local active = session
    local fatigue = tonumber(vitals.fatigue)
    local minimum = active.requiredDisarmFatigue or 3
    if not fatigue or fatigue < minimum then
        if waitForFatigue and active.waitingFor ~= "fatigue" then say("Waiting for fatigue to disarm.") end
        if waitForFatigue then active.waitingFor = "fatigue" end
        return waitForFatigue
    end
    active.requiredDisarmFatigue, active.waitingFor = nil, nil
    active.disarmAttempts = (active.disarmAttempts or 0) + 1
    issue("disarm " .. target, "disarm", { targetIndex = active.index })
    return true
end

local function psiAvailable(active, vitals)
    local reading = tonumber(vitals.psi)
    -- The expenditure line can arrive before GMCP updates the displayed balance.
    if reading ~= active.psiReading then
        active.psiReading, active.psiBalance = reading, reading
    end
    return active.psiBalance, reading
end

local function psiMinimum(active)
    return math.max(active.dartCost or defaultDartCost, active.requiredPsi or 0) + 1
end

local function castPsiDart(target, vitals, now, betweenAttacks)
    local active = session
    local fatigue = tonumber(vitals.fatigue)
    if not fatigue or fatigue < 2 then
        if betweenAttacks then return end
        if active.waitingFor ~= "dartFatigue" then say("Waiting for at least 2 fatigue to use Psi Dart.") end
        active.waitingFor = "dartFatigue"
        return
    end
    local psi, reading = psiAvailable(active, vitals)
    local minimum = psiMinimum(active)
    if not psi or psi < minimum then
        if not betweenAttacks then
            if active.waitingFor ~= "psi" then say("Waiting for psi to use Psi Dart (need " .. minimum .. ").") end
            active.waitingFor = "psi"
        end
        -- GMCP can repeat the same value even after psi has recovered.
        if now >= (active.nextPsiCheck or 0) then
            active.nextPsiCheck = now + 12
            issue("health", "psiHealth", { betweenAttacks = betweenAttacks })
            return true
        end
        return
    end
    active.waitingFor, active.psiFollowup = nil, nil
    issue("psi dart at " .. target, "psi", { psi = psi, psiReading = reading, betweenAttacks = betweenAttacks })
    return true
end

local function tick()
    if session and DGAutoLight and DGAutoLight.waiting(session) then return end
    local active = session
    if not active then return end
    local status, vitals, room = state()
    if not checkLocation(status, room) then return end
    if tonumber(vitals.hp) and tonumber(vitals.hp) <= 0 then return GrindTarget.stop("HP reached zero.") end
    local other = competingScript()
    if other then return GrindTarget.stop(other .. " started. GrindTarget stopped.") end
    local now, clock = getEpoch(), os.time()
    local hud = currentHud(status)
    readRoundtime(vitals, now)
    local report = active.skillReport
    if report and now >= report.lastLine + 0.6 then
        if next(report.rows) then recordSkills(report, now) else active.skillReport = nil end
    end
    reuseHudSkills(hud, status, now, clock)
    if now < math.max(active.readyAt, active.textReadyAt, active.gmcpReadyAt) then return end
    local pending = active.pending
    if pending then
        if pending.kind == "trainAll" then return finishTraining(pending, now) end
        if pending.kind == "tac" and (pending.finish or (pending.lastRow and now >= pending.lastRow + 0.6)) then
            return finishTactics(pending, now)
        end
        if pending.kind == "supplyList" and pending.lastLine and now >= pending.lastLine + 0.75 then
            return finishSupplyList(pending, now)
        end
        -- A target that changed ranks can make ADVANCE/RETREAT return only a prompt.
        if pending.kind == "move" and (now >= pending.deadline
            or (pending.promptAt and now >= pending.promptAt + 0.6)) then
            return complete(now)
        end
        if now >= pending.deadline then
            if pending.betweenAttacks and pending.kind == "psi" then
                active.psiReading, active.psiBalance = pending.psiReading, 0
            end
            if pending.kind == "psiHealth" or pending.kind == "inspectWeapon" or pending.betweenAttacks then
                return complete(now)
            end
            if pending.kind == "discardWeapon" then
                if active.weaponCheck then active.weaponCheck.retry = true end
                active.carried = nil
                return complete(now)
            end
            if pending.kind == "tripWalk" then
                return GrindTarget.stop(("%s route could not confirm '%s' from room %d to room %d.")
                    :format(active.trip.stock and "Supply Depot" or "Healer", pending.command, active.trip.room, pending.destination))
            end
            return GrindTarget.stop("No confirmed reply to " .. pending.command .. ". Check the log and restart when ready.")
        end
        return
    end
    if active.thrownWeapon then
        return issue("get throw", "recover")
    end
    if active.trip then return runTrip(active) end
    if not active.trainRequested and (tonumber(vitals.fatigue) or 0) > 4
        and stance and stance.step("defensive", now) then return end
    if active.trainRequested then
        active.trainRequested = nil
        active.trip = { room = active.room, training = true }
        return runTrip(active)
    end
    if active.brokenWeapon and recoverBrokenWeapon(active) then return end
    if active.skillReport then return end
    local waitingForSkills = hudReportPending(hud, "skill", clock, active.room)
        or (active.skillRequestedAt and now < active.skillRequestedAt + 1.25)
    if not active.scanned then
        if not waitingForSkills then issue("skill", "skill") end
        return
    end
    if active.skills.disarming == nil then
        return GrindTarget.stop("The skill report did not include Disarming.")
    end
    local canPsi = canUsePsi(status)
    if not active.rotationKnown then
        for index = 1, disarmStage - 1 do
            local candidate = stages[index]
            if (candidate.key ~= "psi" or canPsi) and active.skills[candidate.skill] == nil then
                return GrindTarget.stop("The skill report did not include " .. candidate.label .. ".")
            end
        end
        active.rotationKnown = true
    end
    local stage = stages[active.stage]
    local nextStage
    local preferred = stages[active.preferredStage]
    if preferred and not active.skippedWeapons[preferred.key] and active.skills[preferred.skill] > 0 then
        nextStage = active.preferredStage
    else
        active.preferredStage = nil
        nextStage = lowestWeaponSkill(active)
    end
    local skippedWeapons = next(active.skippedWeapons) ~= nil
    if not nextStage and disarmEnabled and active.skills.disarming > 0 then nextStage = disarmStage end
    if not nextStage then
        if active.skills[stage.skill] == 0 then say(stage.label .. " ready to train.") end
        if skippedWeapons then return GrindTarget.stop("No more practice skills with usable gear. Restock and restart.") end
        return GrindTarget.stop("Practice rotation finished. Train your ready skills before starting again.")
    end
    if nextStage ~= active.stage then
        if active.skills[stage.skill] == 0 then say(stage.label .. " ready to train.") end
        if stage.key == "psi" then active.waitingFor = nil end
        active.stage, stage = nextStage, stages[nextStage]
        active.disarmed, active.unchanged, active.awaitingHit = false, 0, nil
        active.attacks, active.hits, active.rangeErrors = 0, 0, 0
        active.index = 1
        active.progressReports = 0
        active.rangeMove, active.rangeMoveTarget, active.rangeCheck, active.rangeAction = nil, nil, nil, nil
        if nextStage == disarmStage then
            active.targetCount = nil
            active.sweepRecheck, active.waitingFor = nil, nil
            say(skippedWeapons and "Available attack practice complete. Sweeping the room for Disarming."
                or "Attack skills ready. Sweeping the room for Disarming.")
        end
    end
    local fatigue = tonumber(vitals.fatigue)
    local practicingDisarm = disarmEnabled and active.skills.disarming > 0
        and (active.stage == disarmStage or (stage.selector and not stage.ranged))
    local healAt = 4
    if fatigue and fatigue > healAt then active.healerUsed = false end
    if fatigue and fatigue <= healAt and targetRooms[active.room] and not active.healerUsed then
        active.healerUsed = true
        active.trip = { room = active.room }
        say("Fatigue at 4 or less. Walking to the Healer's Shack.")
        return runTrip(active)
    end
    if active.rangeAction == "disarm" and not practicingDisarm then
        active.rangeMove, active.rangeMoveTarget, active.rangeCheck, active.rangeAction = nil, nil, nil, nil
    end
    if active.rangeMove then
        local command, target = active.rangeMove, active.rangeMoveTarget
        active.rangeMove, active.rangeMoveTarget = nil, nil
        return issue(command, "move", { target = target })
    end
    if active.rangeCheck then
        local recovery = active.rangeCheck
        if not recovery.requireScan and hudReportPending(hud, "tac", clock, active.room) then return end
        active.rangeCheck = nil
        if reuseHudTactics(hud, recovery, now, clock) then return end
        return issue("tac", "tac", { ranks = {}, recovery = recovery })
    end
    local remaining = active.skills[stage.skill]
    if (skillCheckDue(active, remaining) or (disarmEnabled and active.skills.disarming > 0
        and (active.disarmAttempts or 0) >= 8)) and not hudCanCoverSkillCheck(hud, active, remaining, clock) then
        if not waitingForSkills then issue("skill", "skill") end
        return
    end
    if active.psiFollowup and stage.key ~= "psi" then
        if psiFollowupEnabled and stage.selector and canPsi and active.skills.psionics > 0
            and castPsiDart("target", vitals, now, true) then return end
        active.psiFollowup = nil
    end
    if stage.selector and not ensureWeapon(stage) then return end
    if active.stage == disarmStage then
        if active.targetCount and active.index > active.targetCount then
            if (active.disarmAttempts or 0) > 0 then
                if not waitingForSkills then issue("skill", "skill") end
                return
            end
            return GrindTarget.stop("Disarm sweep complete. " .. active.skills.disarming .. " uses left. Restart for another sweep.")
        end
        tryDisarm(targetOrdinal(active.index), vitals, true)
        return
    end
    if stage.key == "psi" then
        castPsiDart("target", vitals, now)
        return
    end
    if stage.key == "missile" then
        if active.loaded then issue("fire target", "fire")
        else issue("nock dart", "nock") end
    elseif stage.key == "thrown" then
        issue("kill target", "throw")
    elseif disarmEnabled and not active.disarmed and active.skills.disarming > 0
        and tryDisarm("target", vitals, false) then
        return
    else
        issue("kill target", "attack")
    end
end

local function start(first, previous, train)
    if session then return say("Already running. Use grindtarget status or grindtarget stop.") end
    local status, vitals, room = state()
    local zone = (room.name or ""):lower():gsub("%.$", "")
    local awaitingEntry = previous and previous.trip and previous.trip.awaitingEntry
    if not awaitingEntry and (not status.name or not tonumber(room.num)) then return say("Wait for character and room GMCP.") end
    if previous and previous.healTrip then
        previous.trip, previous.healTrip = previous.healTrip, nil
        if previous.pending and previous.pending.kind == "healWalk" then previous.pending.kind = "tripWalk" end
    end
    if not (previous and previous.trip) and zone ~= "target room" and zone ~= "practice target room" then
        return say("Start inside a Target Room. Current room is " .. (room.name or "unknown") .. ".")
    end
    if tonumber(vitals.hp) and tonumber(vitals.hp) <= 0 then return say("Your character cannot practice right now.") end
    if previous then
        local actualRoom = tonumber(room.num)
        local trip = previous.trip
        local expectedRoom = trip and trip.room or previous.room
        local pending = previous.pending
        if (previous.name ~= status.name and not (awaitingEntry and not status.name))
            or (actualRoom ~= expectedRoom and not awaitingEntry and not (trip and pending
            and pending.kind == "tripWalk" and actualRoom == pending.destination)) then
            return say("Room or character changed. Use grindtarget start when ready.")
        end
    end
    local other = competingScript()
    if other then return say("Stop " .. other .. " before starting.") end
    local stageIndex = 1
    if first ~= "" then
        for index = 1, disarmStage - 1 do if stages[index].key == first then stageIndex = index end end
        if stages[stageIndex].key ~= first then return say("Choose missile, thrown, sharp, blunt, pierce, or psi.") end
        if first == "psi" and not canUsePsi(status) then return say("Psi Dart practice requires a Psycian or Psion.") end
    end
    local now = getEpoch()
    session = previous or { name = status.name, room = tonumber(room.num), stage = stageIndex, skills = {}, index = 1,
        preferredStage = first ~= "" and stageIndex or nil,
        readyAt = now, textReadyAt = 0, gmcpReadyAt = 0,
        attacks = 0, hits = 0, unchanged = 0, rangeErrors = 0 }
    if train then session.trainRequested = true end
    session.paused, session.handlers = {}, {}
    session.timer, session.trigger, session.sending = nil, nil, nil
    session.skippedWeapons = session.skippedWeapons or {}
    if session.stage ~= disarmStage and (session.index ~= 1 or session.disarmFailures ~= nil) then
        -- An older version could have disarmed a different numbered target.
        session.index, session.disarmed, session.disarmFailures = 1, false, nil
        if session.rangeAction == "disarm" then
            session.rangeMove, session.rangeMoveTarget, session.rangeCheck, session.rangeAction = nil, nil, nil, nil
            if session.pending and session.pending.kind == "move" and session.pending.target ~= "target" then
                session.pending.abandonedDisarmMove = true
            end
        end
    end
    if session.psiBefore and session.psiSpent then
        session.psiReading = session.psiBefore
        session.psiBalance = math.max(0, session.psiBefore - session.psiSpent)
        session.psiBefore, session.psiSpent = nil, nil
    end
    if not session.levels then
        session.levels, session.scanned = {}, false
        if session.skillReport then session.skillReport.levels = {} end
    end
    if session.pending and session.pending.kind == "skill" and session.pending.lastRow then
        -- An older build stored partial skill rows on the command itself.
        session.pending, session.scanned = nil, false
    end
    readRoundtime(vitals, now)
    for _, name in ipairs(competingTriggers) do
        if isActive(name, "trigger", true) > 0 then
            disableTrigger(name)
            session.paused[#session.paused+1] = name
        end
    end
    for _, event in ipairs({ "sysDisconnectionEvent", "gmcp.Room.Info", "gmcp.Char.Status" }) do
        local id = registerAnonymousEventHandler(event, function(eventName)
            if not session then return end
            if eventName == "sysDisconnectionEvent" then
                if stance then stance.reset() end
                return GrindTarget.stop("Disconnected.")
            end
            local current, _, info = state()
            checkLocation(current, info)
        end)
        session.handlers[#session.handlers+1] = id
    end
    session.handlers[#session.handlers+1] = registerAnonymousEventHandler("sysDataSendRequest", function(_, command)
        if not session or session.sending then return end
        -- HUD status reports can arrive during practice without changing the tactical rank or weapon.
        local verb = command:lower():match("^%s*(%a+)")
        if verb == "skill" or verb == "skills" then
            session.skillRequestedAt = getEpoch()
        elseif equipmentCommands[verb] and not session.pending and not session.thrownWeapon then
            -- Refresh the weapon and ammo state before the next weapon action.
            session.carried, session.loaded, session.weaponCheck = nil, false, nil
            session.skippedWeapons = {}
            session.readyAt = math.max(session.readyAt, getEpoch() + 0.75)
        elseif conflictingCommands[verb] or equipmentCommands[verb] then
            GrindTarget.stop("Another command sent " .. verb .. ". Stop the other practice loop and run grindtarget start.")
        end
    end)
    session.trigger = tempRegexTrigger([[^(.+)$]], function() observe(matches[2]) end)
    session.timer = tempTimer(0.25, tick, true)
    if not train then
        say((previous and "Resumed" or "Started") .. " for " .. session.name .. " at " .. stages[session.stage].label .. ".")
    end
    tick()
end

function GrindTarget.resumeAfterUpdate(previous)
    if previous then return start("", previous) end
end

local function showStatus()
    local status, vitals = state()
    local active = session
    local rows = {
        { "Session", active and "RUNNING" or "STOPPED", active and "green" or "red" },
        { "Disarm", disarmEnabled },
        { "Psi Dart follow-up", canUsePsi(status) and psiFollowupEnabled or false },
    }
    local function add(label, value, color)
        rows[#rows + 1] = { label, value, color }
    end
    if active then
        local stage = stages[active.stage]
        local disarm = active.skills.disarming
        add("Practice", stage.label)
        add("Uses left", active.skills[stage.skill])
        add("Disarming uses", disarm == 0 and "Ready to train" or disarm)
        add(active.stage == disarmStage and "Next disarm target" or "Next attack target",
            active.stage == disarmStage and targetOrdinal(active.index) or "1st")
        add("Fatigue", ("%s / %s"):format(vitals.fatigue or "?", vitals.fatigue_max or "?"))
        if canUsePsi(status) then
            add("Available psi", ("%s / %s"):format(psiAvailable(active, vitals) or "?", vitals.psi_max or "?"))
        end
        local trip, pending = active.trip, active.pending
        if trip then
            local direction = trip.awaitingEntry and ("Waiting to re-enter as " .. active.name)
                or trip.returning and "Returning to the Target Room"
                or trip.stock and "Going to the Supply Depot"
                or trip.training and "Going to the Training Center"
                or "Going to the Healer's Shack"
            rows[1] = { "Session", trip.awaitingEntry and "WAITING" or "TRAVELING", "yellow" }
            add("Trip", direction)
            add("Practice room", active.room)
            add("Current room", trip.room)
            if not trip.awaitingEntry then add("Next step", nextTripCommand(active) or "Resume practice") end
            if trip.walkFailures then add("Blocked moves", ("%d / %d"):format(trip.walkFailures, walkAttempts), "yellow") end
        end
        if active.brokenWeapon then add("Replacing", active.brokenWeapon, "yellow") end
        local waiting = pending and ("Reply to " .. pending.command)
            or active.waitingFor == "psi" and ("%d psi needed"):format(psiMinimum(active))
            or active.waitingFor == "dartFatigue" and "2 fatigue needed for Psi Dart"
            or active.waitingFor == "fatigue" and ("%d fatigue needed to disarm"):format(active.requiredDisarmFatigue or 3)
        local left = math.max(active.textReadyAt, active.gmcpReadyAt) - getEpoch()
        if not waiting and left > 0 then waiting = ("Roundtime (%.1f seconds)"):format(left) end
        if waiting then add("Waiting for", waiting, "yellow") end
    end
    if stance then
        local current, eligible = stance.status()
        add("Stance eligible", eligible)
        add("Combat stance", current)
    end
    if settings.statusBox then return settings.statusBox("GrindTarget", settings.version, rows) end
    for _, row in ipairs(rows) do
        local value = row[2]
        if type(value) == "boolean" then value = value and "ON" or "OFF" end
        say(row[1] .. "  " .. tostring(value or "Unknown"))
    end
end

local function requestTraining()
    local status, vitals, room = state()
    local hud = currentHud(status)
    if not hud or type(hud.runQuickAction) ~= "function" or not hud.quick_actions then
        return say("grindtarget train requires Dragons Gate HUD's trainall command.")
    end
    if hud.quickActionEnabled and not hud:quickActionEnabled("trainall") then
        return say("Enable trainall in DGHUD's Skills & Runes settings first.")
    end
    if session and session.trip then return say("Finish the current trip before starting another.") end
    if not targetRooms[tonumber(room.num)] then return say("Run grindtarget train from a Training Grounds Target Room.") end
    if tonumber(vitals.hp) and tonumber(vitals.hp) <= 0 then return say("Your character cannot train right now.") end
    if session then
        session.trainRequested = true
        return say("Pausing practice after the current action and heading to the Academy Training Center.")
    end
    say("Heading to the Academy Training Center. Practice will start on return.")
    return start("", nil, true)
end

function GrindTarget.command(action)
    action = (action or ""):lower():match("^%s*(.-)%s*$")
    if action == "" then action = GrindTarget.isRunning() and "stop" or "start" end
    local first = action:match("^start%s+(%a+)$")
    if first or action == "start" then return start(first or "") end
    if action == "train" then return requestTraining() end
    if action == "stop" then return GrindTarget.stop() end
    if action == "disarm" or action == "disarm on" or action == "disarm off" then
        local enabled = action == "disarm on" or (action == "disarm" and not disarmEnabled)
        if settings.saveDisarm and not settings.saveDisarm(enabled) then
            return say("Could not save the disarm setting.")
        end
        disarmEnabled = enabled
        return say("Disarm " .. (enabled and "ON." or "OFF."))
    end
    if action == "psi" or action == "psi on" or action == "psi off" then
        local status = state()
        if not canUsePsi(status) then return say("Psi Dart between attacks is available to Psycians and Psions.") end
        local enabled = action == "psi on" or (action == "psi" and not psiFollowupEnabled)
        if settings.savePsiFollowup and not settings.savePsiFollowup(enabled) then
            return say("Could not save the Psi Dart setting.")
        end
        psiFollowupEnabled = enabled
        if session and not enabled then session.psiFollowup = nil end
        return say("Psi Dart between attacks " .. (enabled and "ON." or "OFF."))
    end
    if action == "status" then return showStatus() end
    say("grindtarget toggles the session. Use grindtarget start [missile|thrown|sharp|blunt|pierce|psi], train, stop, status, disarm [on|off], or psi [on|off].")
end

_G.GrindTarget = GrindTarget
