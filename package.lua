local config, makeEngine, makeUpdater, makeDigest, makeStatusBox, makeStance, makeAbbreviations, makeCoreClient, makeGameData = ...
local coreClient = makeCoreClient and makeCoreClient()
local name = "GrindTarget"
local root = getMudletHomeDir() .. "/DragonGateCombat"
local package = {
    name = name, commandName = "grindtarget", version = config.version,
    repository = config.repository, directory = root .. "/" .. name,
}

DGCombatPackages = DGCombatPackages or { entries = {} }
local entries = DGCombatPackages.entries

function package.say(message)
    echo("\n[GrindTarget] " .. message .. "\n")
end

function package.ensureDirectory()
    lfs.mkdir(root)
    lfs.mkdir(package.directory)
    return lfs.attributes(package.directory, "mode") == "directory"
end

local function installed()
    for _, entry in ipairs(getPackages()) do
        if entry == name then return true end
    end
    return false
end

local digest
local function hash(bytes)
    digest = digest or makeDigest()
    return digest.hex(bytes)
end
local updater = coreClient and coreClient.updater(package, makeUpdater, { hex = hash })
    or makeUpdater(package, { hex = hash })

if entries[name] and not config.version then return entries[name].run("update") end

if not config.version then
    function package.isRunning()
        return GrindTarget and GrindTarget.isRunning()
    end

    function package.installFirst(path, version)
        if entries[name] then return entries[name].run("update") end
        if package.isRunning() then return package.say("Stop the older GrindTarget and run the installer again.") end
        local legacy = installed()
        local previous = getMudletHomeDir() .. "/" .. name .. "/" .. name .. ".xml"
        local backup = package.directory .. "/before-github-" .. tostring(getEpoch()):gsub("[^%d]", "") .. ".xml"
        if legacy then
            local source = io.open(previous, "rb")
            if not source then return package.say("Could not read the old package. Upgrade stopped.") end
            local xml = source:read(10485761)
            source:close()
            if not xml or #xml > 10485760 then return package.say("Could not back up the old package.") end
            local file = io.open(backup, "wb")
            if not file then return package.say("Could not back up the old package.") end
            local wrote = file:write(xml)
            local closed = file:close()
            if not wrote or not closed then return package.say("Could not save the old package backup.") end
            local removed, reason = uninstallPackage(name)
            if not removed then return package.say("Could not remove the old package. " .. tostring(reason)) end
        end
        local ok, reason = installPackage(path)
        local entry = entries[name]
        if ok and not reason and entry and entry.version == version then
            return entry.say("Installed version " .. version .. ".")
        end
        if installed() then uninstallPackage(name) end
        if legacy then
            -- The import uses the XML file name as the package name.
            local folder = backup:sub(1, -5)
            if lfs.mkdir(folder) and os.rename(backup, folder .. "/" .. name .. ".xml") then
                backup = folder .. "/" .. name .. ".xml"
                local restored = installPackage(backup)
                if restored then return package.say("The update failed. The old package was restored.") end
            end
            return package.say("The update failed. The old package is saved at " .. backup)
        end
        package.say("The release did not load. " .. tostring(reason or "Runtime unavailable."))
    end
    return updater.fetch("update")
end

if entries[name] then entries[name].dispose() end
local game = coreClient.fields("game", makeGameData())
local function readToggle(path)
    local file = io.open(path, "rb")
    if not file then return true end
    local saved = file:read(4)
    file:close()
    return saved ~= "off\n"
end

local function saveToggle(path, enabled)
    if not package.ensureDirectory() then return false end
    local temporary = path .. ".tmp"
    local file = io.open(temporary, "wb")
    if not file then return false end
    local wrote = file:write(enabled and "on\n" or "off\n")
    local closed = file:close()
    return wrote and closed and os.rename(temporary, path)
end

local disarmPath = package.directory .. "/disarm.txt"
local psiPath = package.directory .. "/psi-followup.txt"
makeEngine({
    game = game, statusBox = coreClient.call("statusBox", makeStatusBox()), version = package.version,
    stance = (coreClient.module("makeStance", makeStance))(),
    disarmEnabled = readToggle(disarmPath),
    saveDisarm = function(enabled) return saveToggle(disarmPath, enabled) end,
    psiFollowupEnabled = readToggle(psiPath),
    savePsiFollowup = function(enabled) return saveToggle(psiPath, enabled) end,
})
local engine = GrindTarget
package.isRunning = engine.isRunning
package.pauseForUpdate = engine.pauseForUpdate
package.resumeAfterUpdate = engine.resumeAfterUpdate

function package.savePrevious(path, version)
    local archive = io.open(path, "rb")
    if not archive then return end
    local bytes = archive:read(10485761)
    archive:close()
    if not bytes or #bytes > 10485760 then return end
    local metadata = package.directory .. "/previous.json"
    local file = io.open(metadata .. ".tmp", "wb")
    if not file then return end
    local wrote = file:write(yajl.to_string({ version = version, sha256 = hash(bytes) }))
    local closed = file:close()
    if wrote and closed then os.rename(metadata .. ".tmp", metadata) end
end

function package.previous()
    local file = io.open(package.directory .. "/previous.json", "rb")
    if not file then return end
    local bytes = file:read(65537)
    file:close()
    if not bytes or #bytes > 65536 then return end
    local ok, value = pcall(yajl.to_value, bytes)
    if ok and type(value) == "table" then return value end
end

local abbreviate = coreClient.call("abbreviate", makeAbbreviations())
local commands = "start stop status/stats help check update rollback train disarm/disarming psi/psionics"
local arguments = { start = "missile thrown/throw sharp blunt pierce/piercing psi", disarm = "on off", psi = "on off" }

function package.run(action)
    local problem
    action, problem = abbreviate(action, commands, arguments)
    if problem then return package.say(problem) end
    if action == "check" or action == "update" then return updater.fetch(action) end
    if action == "rollback" then return updater.rollback() end
    if action == "help" then package.say("Version " .. package.version .. ".") end
    if action == "help" then package.say("grindtarget check | update | rollback.") end
    return engine.command(action)
end

local uninstallHandler
function package.dispose()
    updater.cancel()
    engine.stop("Package unloaded.")
    if uninstallHandler then killAnonymousEventHandler(uninstallHandler) end
    if GrindTarget == engine then GrindTarget = nil end
    if entries[name] == package then entries[name] = nil end
end

entries[name] = package
uninstallHandler = registerAnonymousEventHandler("sysUninstallPackage", function(_, removed)
    if removed == name then package.dispose() end
end)
