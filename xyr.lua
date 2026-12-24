local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local HttpService = game:GetService("HttpService")
local workspace = game:GetService("Workspace")
local SoundService = game:GetService("SoundService")
local player = Players.LocalPlayer

while not player do
	task.wait()
	player = Players.LocalPlayer
end

local cachedHardwareIdentifier, hasResolvedHardwareIdentifier = nil, false
local function resolveExecutorHardwareId()
    if hasResolvedHardwareIdentifier then return cachedHardwareIdentifier end
    hasResolvedHardwareIdentifier = true
    local getter = type(gethwid) == "function" and gethwid or nil
    if not getter and type(getgenv) == "function" then
        local ok, environment = pcall(getgenv)
        if ok and type(environment) == "table" and type(environment.gethwid) == "function" then
            getter = environment.gethwid
        end
    end
    if not getter then return nil end
    local ok, value = pcall(getter)
    if not ok or type(value) ~= "string" then return nil end
    value = value:match("^%s*(.-)%s*$")
    if #value < 8 or #value > 256 or value:find("[%c]") then return nil end
    cachedHardwareIdentifier = value
    return cachedHardwareIdentifier
end
local HttpTransportClient = {}
function HttpTransportClient.decodeJson(body)
    if type(body) ~= "string" then return nil end
    local service = HttpService
    local ok, value = pcall(service.JSONDecode, service, body)
    return ok and type(value) == "table" and value or nil
end
function HttpTransportClient.status(response)
    if type(response) ~= "table" then return nil end
    return tonumber(response.StatusCode or response.Status or response.status or response.status_code or response.statusCode)
end
function HttpTransportClient.request(options, config)
    config = config or {}
    local seen = {}
    local requestFailureReason = "No supported HTTP transport"
    for _, send in ipairs(config.Transports or {}) do
        if config.Deadline and (config.IsRunning and not config.IsRunning() or os.clock() >= config.Deadline) then
            return false, nil, "Verification timed out"
        end
        if type(send) == "function" and not seen[send] then
            seen[send] = true
            local ok, response = pcall(send, options)
            if config.Deadline and (config.IsRunning and not config.IsRunning() or os.clock() >= config.Deadline) then
                return false, nil, "Verification timed out"
            end
            if ok and type(response) == "table" then
                local status = HttpTransportClient.status(response)
                local isAcceptedHttpStatus = status == nil and config.RequireStatus ~= true
                    or status ~= nil and status >= 200 and status < 300
                if isAcceptedHttpStatus and response.Success ~= false then return true, response end
                requestFailureReason = status and ("HTTP " .. status) or "HTTP status unavailable"
                if config.StopOnResponse and status then return false, response, requestFailureReason end
            elseif not ok then
                requestFailureReason = tostring(response)
            end
        end
    end
    if type(config.HttpGetFallback) == "function" then
        if config.Deadline and (config.IsRunning and not config.IsRunning() or os.clock() >= config.Deadline) then
            return false, nil, "Verification timed out"
        end
        local ok, body = pcall(config.HttpGetFallback)
        if ok and type(body) == "string" then
            return true, {Success = true, StatusCode = 200, Body = body, body = body}
        elseif not ok then
            requestFailureReason = tostring(body)
        end
    end
    return false, nil, requestFailureReason
end
function HttpTransportClient.defaultTransports(order)
    local transports = {}
    for _, name in ipairs(order or {"request", "syn", "http_request", "request_async"}) do
        local send
        if name == "request" then
            send = type(request) == "function" and request or nil
        elseif name == "syn" then
            send = type(syn) == "table" and type(syn.request) == "function" and syn.request or nil
        elseif name == "http_request" then
            send = type(http_request) == "function" and http_request or nil
        elseif name == "http" then
            send = type(http) == "table" and type(http.request) == "function" and http.request or nil
        elseif name == "request_async" then
            send = function(data) return game:GetService("HttpService"):RequestAsync(data) end
        end
        if send then transports[#transports + 1] = send end
    end
    return transports
end
do
    local endpoint = "https://synergy-team.xyraniz.workers.dev/bans"
    local payload = HttpService:JSONEncode({userId = tostring(player.UserId), hwid = resolveExecutorHardwareId()})
    local ok, response = HttpTransportClient.request({
        Url = endpoint, Method = "POST",
        Headers = {["Accept"] = "application/json", ["Content-Type"] = "application/json"},
        Body = payload, Timeout = 7,
    }, {
        Transports = HttpTransportClient.defaultTransports({"request", "http_request", "syn", "http"}),
        HttpGetFallback = function()
            return game:HttpGet(endpoint .. "?userId=" .. tostring(player.UserId))
        end,
    })
    local result = ok and HttpTransportClient.decodeJson(response and (response.Body or response.body)) or nil
    if result and result.banned == true then
        player:Kick("Banned Of The Script!\n\nSupport: discord.gg/synergyteam")
        return
    end
end

local ConnectionManager = {}
ConnectionManager.__index = ConnectionManager

function ConnectionManager.new()
	return setmetatable({ Items = {} }, ConnectionManager)
end

function ConnectionManager:Add(item)
	self.Items[#self.Items + 1] = item
	return item
end

function ConnectionManager.Release(item)
	local kind = typeof(item)
	if kind == "RBXScriptConnection" then
		pcall(function() item:Disconnect() end)
	elseif kind == "Instance" then
		pcall(function() item:Destroy() end)
	elseif kind == "thread" then
		if item ~= coroutine.running() and coroutine.status(item) ~= "dead" then
			pcall(task.cancel, item)
		end
	elseif kind == "function" then
		pcall(item)
	end
end

function ConnectionManager.CleanupList(list)
	if not list then return end
	for i = #list, 1, -1 do
		local item = list[i]
		list[i] = nil
		ConnectionManager.Release(item)
	end
end

function ConnectionManager:Cleanup()
	ConnectionManager.CleanupList(self.Items)
end

ConnectionManager.List = {
	Add = function(list, item) list[#list + 1] = item; return item end,
	Cleanup = ConnectionManager.CleanupList,
}

function ConnectionManager.newList(items)
	return setmetatable(items or {}, { __index = ConnectionManager.List })
end

local Session = {
	Active = true,
	Closing = false,
	Connections = {},
	Instances = setmetatable({}, { __mode = "k" }),
	Roots = {},
	Threads = {},
	RenderBindings = {},
	Cleanups = ConnectionManager.new(),
	PlayerList = {},
	PlayerDirty = true,
	PlayerRefresh = -math.huge,
}

local env = getgenv()
local previousSession = env.__NexvyrRuntimeSession

if type(previousSession) == "table" and type(previousSession.Cleanup) == "function" then
	local okCleanup, cleanupError = pcall(previousSession.Cleanup)
	if not okCleanup then
		warn("[Nexvyr] Could not close the previous session: " .. tostring(cleanupError))
		return
	end
	local deadline = os.clock() + 15
	while previousSession.Closing and previousSession.Active and os.clock() < deadline do task.wait() end
	if previousSession.Active then
		warn("[Nexvyr] The previous session has not finished closing yet")
		return
	end
end

env.__NexvyrRuntimeSession = Session

function Session.Track(instance)
	if not Session.Active then
		ConnectionManager.Release(instance)
		return instance
	end
	Session.Instances[instance] = true
	if instance:IsA("ScreenGui") or instance:IsA("Sound") then
		Session.Roots[instance] = true
	end
	return instance
end

function Session.New(className, parent)
	return Session.Track(Instance.new(className, parent))
end

function Session.Prune()
	for connection in pairs(Session.Connections) do
		if not connection.Connected then Session.Connections[connection] = nil end
	end
	for thread in pairs(Session.Threads) do
		if coroutine.status(thread) == "dead" then Session.Threads[thread] = nil end
	end
end

function Session.Run(callback, ...)
	if not Session.Active or Session.Closing then return end
	local thread = coroutine.running()
	local alreadyTracked = Session.Threads[thread]
	Session.Threads[thread] = true
	local result = table.pack(pcall(callback, ...))
	if not alreadyTracked then Session.Threads[thread] = nil end
	if not result[1] then error(result[2], 0) end
	return table.unpack(result, 2, result.n)
end

function Session.Connect(signal, callback)
	local connection = signal:Connect(function(...)
		return Session.Run(callback, ...)
	end)
	if not Session.Active or Session.Closing then
		connection:Disconnect()
	else
		Session.Connections[connection] = true
	end
	return connection
end

function Session.Schedule(method, duration, callback, ...)
	if not Session.Active or Session.Closing then return nil end
	local args = table.pack(...)
	local function run()
		local thread = coroutine.running()
		Session.Threads[thread] = true
		local ok, err = pcall(function()
			if Session.Active and not Session.Closing then callback(table.unpack(args, 1, args.n)) end
		end)
		Session.Threads[thread] = nil
		if not ok then error(err, 0) end
	end
	local thread
	if duration ~= nil then
		thread = method(duration, run)
	else
		thread = method(run)
	end
	if thread and coroutine.status(thread) ~= "dead" then Session.Threads[thread] = true end
	return thread
end

function Session.Spawn(callback, ...) return Session.Schedule(task.spawn, nil, callback, ...) end
function Session.Defer(callback, ...) return Session.Schedule(task.defer, nil, callback, ...) end
function Session.Delay(duration, callback, ...) return Session.Schedule(task.delay, duration, callback, ...) end

function Session.Bind(name, priority, callback)
	if not Session.Active or Session.Closing then return end
	RunService:BindToRenderStep(name, priority, function(...)
		if Session.Active and not Session.Closing then callback(...) end
	end)
	Session.RenderBindings[name] = true
end

function Session.Unbind(name)
	Session.RenderBindings[name] = nil
	RunService:UnbindFromRenderStep(name)
end

function Session.Players()
	local now = os.clock()
	if Session.PlayerDirty or now - Session.PlayerRefresh >= 1 then
		Session.PlayerList = Players:GetPlayers()
		Session.PlayerDirty = false
		Session.PlayerRefresh = now
	end
	return Session.PlayerList
end

function Session.InvalidatePlayers()
	Session.PlayerDirty = true
end

Session.Connect(Players.PlayerAdded, Session.InvalidatePlayers)

Session.Connect(Players.PlayerRemoving, function(other)
	local list = {}
	for _, current in ipairs(Session.Players()) do
		if current ~= other then list[#list + 1] = current end
	end
	Session.PlayerList = list
	Session.PlayerDirty = false
	Session.PlayerRefresh = os.clock()
end)

local function httpGet(url)
	local req = (syn and syn.request) or http_request or request or (fluxus and fluxus.request)
	if req then
		local okReq, res = pcall(req, { Url = url, Method = "GET", Headers = { ["Accept"] = "application/json" } })
		if okReq and type(res) == "table" and res.StatusCode == 200 and type(res.Body) == "string" then
			return res.Body
		end

		return nil
	end

	local okGet, body = pcall(function()
		return game:HttpGet(url)
	end)

	if okGet and type(body) == "string" then
		return body
	end

	return nil
end

local camera = workspace.CurrentCamera
local autoShootEnabled = false
local autoShootAgresivoEnabled = false
local autoShootTargetPart = "Head"
local silentAimManualEnabled = false
local silentAimTargetPart = "Head"
local teamCheckEnabled = true
local espEnabled = false
local espColor = Color3.fromRGB(255, 182, 193)
local espSettings = { Glow = true, Box = false, Name = false }
local KillAllEnabled = false
local hitboxEnabled = false
local hitboxInvisible = false
local hitboxSize = 30.5
local hitboxColor = Color3.fromRGB(255, 0, 0)
local fakeNameEnabled = false
local InvisibilityActive = false
local animacionActualActiva = nil
local misAnimacionesOriginales = nil
local UIElements = {}

local Persist = {
	Items = {},
	Order = {},
	Loading = false,
	Ready = false,
	Data = nil,
	Base = 0,
	Start = os.clock()
}

Persist.Folder = "NexvyrHub_Configs_WindUI"
Persist.File = Persist.Folder .. "/autoload.json"

pcall(function()
	if isfolder and makefolder and not isfolder(Persist.Folder) then
		makefolder(Persist.Folder)
	end

	if isfile and readfile and isfile(Persist.File) then
		local decoded = HttpService:JSONDecode(readfile(Persist.File))
		if type(decoded) == "table" then
			Persist.Data = decoded
		end
	end
end)

Persist.AutoSave = not (type(Persist.Data) == "table" and Persist.Data.AutoSave == false)
Persist.Base = tonumber(Persist.Data and Persist.Data.TotalSeconds) or 0
Persist.Start = os.clock()
Persist.Dirty = true
Persist.Revision = 0
Persist.DirtyAt = os.clock()
Persist.LastWrite = os.clock()
Persist.TimeInterval = 60
Persist.Debounce = 0.75

function Persist.MarkDirty()
	if not Persist.Loading and not Session.Closing then
		Persist.Dirty = true
		Persist.Revision += 1
		Persist.DirtyAt = os.clock()
	end
end

function Persist.Total()
	return Persist.Base + (os.clock() - Persist.Start)
end

function Persist.Save(force, timeOnly)
	if not Persist.Ready or Persist.Loading or not writefile then return false end
	if not force and not Persist.Dirty and not timeOnly then return false end
	local revision = Persist.Revision
	local values = (type(Persist.Data) == "table" and type(Persist.Data.Values) == "table") and Persist.Data.Values or {}
	if Persist.AutoSave and (Persist.Dirty or (force and not timeOnly)) then
		local nextValues = table.clone(values)
		for key, item in pairs(Persist.Items) do
			local okGet, value = pcall(item.Get)
			if okGet then nextValues[key] = value end
		end
		values = nextValues
	end
	local data = { TotalSeconds = Persist.Total(), AutoSave = Persist.AutoSave, Values = values }
	local okEncode, encoded = pcall(HttpService.JSONEncode, HttpService, data)
	if not okEncode then return false end
	local okWrite = pcall(writefile, Persist.File, encoded)
	if not okWrite then return false end
	local okSnapshot, snapshot = pcall(HttpService.JSONDecode, HttpService, encoded)
	Persist.Data = okSnapshot and snapshot or data
	Persist.Dirty = Persist.Revision ~= revision
	Persist.LastWrite = os.clock()
	return true
end

local function persist(key, get, set)
	if not Persist.Items[key] then
		Persist.Order[#Persist.Order + 1] = key
	end

	Persist.Items[key] = { Get = get, Set = function(value)
			set(value)
			Persist.MarkDirty()
		end }
end

local function persistToggle(key, element, get)
	persist(key, get, function(v)
		if type(v) == "boolean" and element then
			element:Set(v)
		end
	end)
end

local function persistSlider(key, element, get)
	persist(key, get, function(v)
		if type(v) == "number" and element then
			element:Set(v)
		end
	end)
end

local function persistDropdown(key, element, get, apply)
	persist(key, get, function(v)
		if v == nil then
			return
		end

		if apply then
			apply(v)
		end

		if element then
			element:Select(v)
		end
	end)
end

local function persistColor(key, element, get, apply)
	persist(key, function()
		local c = get()
		return { R = c.R, G = c.G, B = c.B }
	end, function(v)
		if type(v) ~= "table" then
			return
		end

		local c = Color3.new(v.R or 1, v.G or 1, v.B or 1)
		apply(c)
		if element then
			element:Set(c)
		end
	end)
end

function Persist.Control(tab, kind, key, options, getter, apply)
	local callback = options.Callback
	options.Callback = function(...)
		if not Session.Active or Session.Closing then return end
		local result = table.pack(pcall(callback or function() end, ...))
		Persist.MarkDirty()
		if not result[1] then error(result[2], 0) end
		return table.unpack(result, 2, result.n)
	end
	local method = kind == "Color" and "Colorpicker" or kind
	local element = tab[method](tab, options)
	if kind == "Toggle" then
		persistToggle(key, element, getter)
		Persist.Items[key].Set = function(value)
			if type(value) ~= "boolean" or not element then return end
			element:Set(value, true)
			if callback then callback(value) end
			Persist.MarkDirty()
		end
		Persist.Items[key].Disable = function()
			if callback then callback(false) end
		end
	elseif kind == "Slider" then
		persistSlider(key, element, getter)
	elseif kind == "Dropdown" then
		persistDropdown(key, element, getter, apply)
	elseif kind == "Color" then
		persistColor(key, element, getter, apply)
	end
	return element
end

function Session.Cleanup()
	if Session.Closing or not Session.Active then return end
	Session.Closing = true
	if Persist.Ready then pcall(Persist.Save, true) end
	Persist.Loading = true
	for connection in pairs(Session.Connections) do ConnectionManager.Release(connection) end
	table.clear(Session.Connections)
	for thread in pairs(Session.Threads) do ConnectionManager.Release(thread) end
	table.clear(Session.Threads)
	for index = #Persist.Order, 1, -1 do
		local item = Persist.Items[Persist.Order[index]]
		if item and item.Disable then
			local ok, enabled = pcall(item.Get)
			if ok and enabled == true then pcall(item.Disable) end
		end
	end
	Session.Cleanups:Cleanup()
	for name in pairs(Session.RenderBindings) do pcall(RunService.UnbindFromRenderStep, RunService, name) end
	table.clear(Session.RenderBindings)
	Session.Active = false
	for instance in pairs(Session.Roots) do ConnectionManager.Release(instance) end
	for instance in pairs(Session.Instances) do ConnectionManager.Release(instance) end
	table.clear(Session.Roots)
	table.clear(Session.Instances)
	if Session.DestroyWindow then pcall(Session.DestroyWindow) end
	if env.__NexvyrRuntimeSession == Session then env.__NexvyrRuntimeSession = nil end
end

local nexvyrUpdateTargetFeatures
local nexvyrRefreshTargetMonitor
local nexvyrSetAimTarget
local nexvyrStartAimWorker
local nexvyrStartEquipWorker
local nexvyrStartESPWorker
local nexvyrStartHitboxWorker
local nexvyrEnsureHitbox
local nexvyrStartAnimationWorker
local equipGunEnabled = false
local nexvyrSetInvisibleWorker
local nexvyrInvisRestore
local nexvyrCreadoresPause
local nexvyrInvisSettleUntil = 0
local nexvyrRestoreRealAnims
local FovCfg = { mostrar = false, ocultar = false, radio = 300, forma = "Circle", color = Color3.fromRGB(255, 255, 255) }
local KnifeSK = { on = false, tp = true, wall = true, cache = nil, t = 0, capturado = nil, lanzRemote = nil, at = { on = false, visual = true, cada = 1.2, rafaga = 3, ultimo = 0, ocupado = false, remoto = nil, plantilla = nil, modoRafaga = false, auto = false, autoT = 0 } }
local AimApi = {}

Session.Cleanups:Add(function()
	if nexvyrCreadoresPause then pcall(nexvyrCreadoresPause, true) end
	if Persist.TelaCleanup then pcall(Persist.TelaCleanup) end
	local aimCleanup = env.__NexvyrDmvsAimCleanup
	if type(aimCleanup) == "function" then pcall(aimCleanup) end
	if env.__NexvyrDmvsAimCleanup == aimCleanup then env.__NexvyrDmvsAimCleanup = nil end
	env.NexvyrTargetPart = nil
end)

local screenGui = Session.New("ScreenGui")
screenGui.Name = "NexvyrHub_Overlays"
screenGui.ResetOnSpawn = false
screenGui.IgnoreGuiInset = true
screenGui.DisplayOrder = 999
screenGui.Parent = player:WaitForChild("PlayerGui")
local espFolder = Session.New("Folder")
espFolder.Name = "NexvyrESPFolder"
espFolder.Parent = screenGui
local Library
local XYR_URL = "https://raw.githubusercontent.com/whirlpooI/Window/refs/heads/main/xyr.lua"
local xyrCacheFile = "NexvyrUILib3_Cache.txt"

local ok, result = pcall(function()
	local function tryLibrary(code)
		if type(code) ~= "string" or code == "" then return nil end
		local fn = loadstring(code)
		if not fn then return nil end
		local success, lib = pcall(fn)
		if success and type(lib) == "table" then return lib end
		return nil
	end
	local success, body = pcall(function() return game:HttpGet(XYR_URL) end)
	if success then
		local lib = tryLibrary(body)
		if lib then
			if writefile then pcall(writefile, xyrCacheFile, body) end
			return lib
		end
	end
	if isfile and readfile and isfile(xyrCacheFile) then
		local cached = tryLibrary(readfile(xyrCacheFile))
		if cached then return cached end
	end
	error("Could not load the UI library")
end)

if ok and type(result) == "table" then
	Library = result
else
	warn("Error loading the UI: " .. tostring(result))
	Session.Cleanup()
	return
end

if not Session.Active or Session.Closing then return end

local Window = Library:CreateWindow({
	Title = "NEXVYRHUB | DUELS [v4.2]",
	Author = "By 7.dui🇲🇽",
	Style = "Pegasus",
	Animations = false,
	Transitions = true,
	DeferOpen = true,
	LazyTabs = true,
	ToggleKey = Enum.KeyCode.F15,
	Topbar = { Height = 44, ButtonsType = "Default" } })

if not Session.Active or Session.Closing then
	pcall(function() Window:Destroy() end)
	return
end

do
	local destroyWindow = Window.Destroy
	Session.DestroyWindow = function()
		if type(destroyWindow) == "function" then destroyWindow(Window) end
	end
	Window.Destroy = function() Session.Cleanup() end
	if type(Window.OnDestroy) == "function" then Window:OnDestroy(Session.Cleanup) end
end

local Grupos = {
	Extra = Window:Tab({ Title = "Extra Scripts", Icon = "square-code" }),
	Principal = Window:Tab({ Title = "Main Combat", Icon = "swords" }),
	Farmeo = Window:Tab({ Title = "Farming", Icon = "gift" }),
	Efectos = Window:Tab({ Title = "Effects", Icon = "wand-sparkles" }),
	Creadores = Window:Tab({ Title = "Creators", Icon = "crown" }),
	Config = Window:Tab({ Title = "Settings", Icon = "settings" })
}

local function crearSubTab(grupo, nombre)
	local page = grupo:SubTab(nombre)
	page.IsVisible = function()
		return grupo:IsVisible() and grupo.current == page
	end
	local button = page.Button
	page.Button = function(self, options)
		options.Text = options.Text or "Ejecutar"
		return button(self, options)
	end
	return page
end

local Tabs = {
	ExtrasScripts = crearSubTab(Grupos.Extra, "Extra Scripts"),
	Graficos = crearSubTab(Grupos.Extra, "Graphics"),
	Botones = crearSubTab(Grupos.Extra, "Buttons"),
	Inicio = crearSubTab(Grupos.Principal, "Home"),
	Aim = crearSubTab(Grupos.Principal, "Aim"),
	AimKnife = crearSubTab(Grupos.Principal, "Aim Knife"),
	Vis = crearSubTab(Grupos.Principal, "Visual"),
	KillAll = crearSubTab(Grupos.Principal, "Kill All"),
	Invisible = crearSubTab(Grupos.Principal, "Invisible"),
	Tramposo = crearSubTab(Grupos.Principal, "Cheats"),
	Farm = crearSubTab(Grupos.Farmeo, "Event Farm"),
	RachaFarm = crearSubTab(Grupos.Farmeo, "Streak Farm"),
	Efectos = crearSubTab(Grupos.Efectos, "Effects"),
	Creadores = crearSubTab(Grupos.Creadores, "View Creators"),
	Configuraciones = crearSubTab(Grupos.Config, "Settings"),
	Animaciones = crearSubTab(Grupos.Config, "Real Animations"),
	Sonidos = crearSubTab(Grupos.Config, "Sounds"),
	Music = crearSubTab(Grupos.Config, "Music"),
	Items = crearSubTab(Grupos.Config, "Items"),
	Identidad = crearSubTab(Grupos.Config, "Identity")
}

do
	local methods = { "Button", "Toggle", "Slider", "Dropdown", "Colorpicker", "Gallery", "MusicPlayer", "TrackList", "Paragraph" }
	for _, tab in pairs(Tabs) do
		for _, methodName in ipairs(methods) do
			local method = tab[methodName]
			if type(method) == "function" then
				tab[methodName] = function(self, options, ...)
					if type(options) == "table" then
						for key, callback in pairs(options) do
							if type(callback) == "function" and (key == "Callback" or (type(key) == "string" and key:sub(1, 2) == "On")) then
								local handler = callback
								options[key] = function(...) return Session.Run(handler, ...) end
							end
						end
					end
					return method(self, options, ...)
				end
			end
		end
	end
end

do
	local playerGui = player:WaitForChild("PlayerGui")
	local dmvsInvalidateRedirectSelection
	local dmvsClearTargetParts

	local dmvsIsInfectionMode
	local dmvsReadElfectionState
	local function dmvsIsTargetAlive(target)
		local character = target
		if typeof(target) == "Instance" and target:IsA("Player") then
			character = target.Character
		end

		local humanoid = character and character:FindFirstChildOfClass("Humanoid")
		if not humanoid or humanoid.Health <= 0 then
			return false
		end

		if dmvsReadElfectionState and dmvsReadElfectionState().Active then
			return true
		end

		if dmvsIsInfectionMode and dmvsIsInfectionMode() then
			return character:GetAttribute("InfectionDowned") ~= true
		end

		return humanoid.Health >= 99
	end

	local function dmvsGetInGameScoreboard()
		local gui = player:FindFirstChild("PlayerGui")
		local main = gui and gui:FindFirstChild("Main")
		local frame = main and main:FindFirstChild("MainGameFrame")
		return frame and frame:FindFirstChild("IngameScore") or nil
	end

	local dmvsTeamResolverState = {
		Snapshot = {},
		Scoreboard = nil,
		InGame = false,
		LocalGame = nil,
		LastRefresh = 0,
		RefreshInterval = 2,
		Dirty = true,
		WatchConnections = ConnectionManager.newList()
	}

	local function dmvsInvalidateScoreboard()
		dmvsTeamResolverState.Dirty = true
	end

	local function dmvsWatchScoreboard(score)
		local state = dmvsTeamResolverState
		if state.Scoreboard == score then
			return
		end

		ConnectionManager.CleanupList(state.WatchConnections)
		state.Scoreboard = score
		if not score then
			return
		end

		local watchTeams
		watchTeams = function()
			dmvsInvalidateScoreboard()
			ConnectionManager.CleanupList(state.WatchConnections)
			state.WatchConnections[#state.WatchConnections + 1] = Session.Connect(score.ChildAdded, watchTeams)
			state.WatchConnections[#state.WatchConnections + 1] = Session.Connect(score.ChildRemoved, watchTeams)
			for _, name in ipairs({ "TeamRed", "TeamBlue" }) do
				local folder = score:FindFirstChild(name)
				if folder then
					state.WatchConnections[#state.WatchConnections + 1] = Session.Connect(folder.ChildAdded, dmvsInvalidateScoreboard)
					state.WatchConnections[#state.WatchConnections + 1] = Session.Connect(folder.ChildRemoved, dmvsInvalidateScoreboard)
				end
			end
		end

		watchTeams()
	end

	local function dmvsRefreshScoreboardTeams(force)
		local state = dmvsTeamResolverState
		local now = os.clock()
		local localGame = player:GetAttribute("Game")
		if not force and not state.Dirty and now - state.LastRefresh < state.RefreshInterval and state.LocalGame == localGame and (not state.Scoreboard or state.Scoreboard.Parent) then
			return state.Snapshot
		end

		state.LastRefresh = now
		state.LocalGame = localGame
		local snapshot = {}
		local score = dmvsGetInGameScoreboard()
		if score ~= state.Scoreboard then
			dmvsWatchScoreboard(score)
		end

		for _, teamName in ipairs({ "TeamRed", "TeamBlue" }) do
			local teamFolder = score and score:FindFirstChild(teamName)
			if teamFolder then
				local team = teamName == "TeamRed" and "Red" or "Blue"
				for _, entry in ipairs(teamFolder:GetChildren()) do
					if entry:IsA("GuiObject") then
						snapshot[string.lower(entry.Name)] = team
					end
				end
			end
		end

		state.Snapshot = snapshot
		state.Dirty = false
		state.InGame = score ~= nil and snapshot[string.lower(player.Name)] ~= nil
		return snapshot
	end

	local dmvsInfectionRoleAttributes = { "InfectionInfected", "IsInfected", "Infected", "IsZombie", "Zombie" }
	local dmvsInfectionModeAttributes = { "GameMode", "MatchMode", "Mode" }
	local dmvsInfectionState = {
		Active = false,
		GuiActive = false,
		Roles = {},
		LocalRole = nil,
		LastRefresh = -math.huge,
		RefreshInterval = 0.4,
		RoleTeams = {},
		Inferred = {},
		Targets = {},
		Converted = {},
		ConvertedAt = {},
		Pending = {},
		LateJoiners = {},
		LastLocalGame = nil,
		LastMatchId = nil,
		HasMatchContext = false,
		RoundEnded = false
	}

	local function dmvsInfectionReadMarker(holder)
		if not holder then
			return nil
		end

		if holder:GetAttribute("InfectionPatientZero") == true then
			return true
		end

		local sawSurvivor = false
		for _, name in ipairs(dmvsInfectionRoleAttributes) do
			local value = holder:GetAttribute(name)
			if typeof(value) == "boolean" then
				if value then
					return true
				end

				sawSurvivor = true
			elseif typeof(value) == "string" then
				local normalized = value:lower()
				if normalized == "infected" or normalized == "infection" or normalized == "zombie" or normalized == "true" then
					return true
				end

				if normalized == "survivor" or normalized == "human" or normalized == "false" then
					sawSurvivor = true
				end
			end
		end

		if sawSurvivor then
			return false
		end

		return nil
	end

	local function dmvsInfectionHasPatientZero(other)
		if other:GetAttribute("InfectionPatientZero") == true then
			return true
		end

		local character = other.Character
		if not character then
			return false
		end

		if character:GetAttribute("InfectionPatientZero") == true then
			return true
		end

		local humanoid = character:FindFirstChildOfClass("Humanoid")
		return humanoid ~= nil and humanoid:GetAttribute("InfectionPatientZero") == true
	end

	local function dmvsInfectionAttribute(playerInstance)
		if not playerInstance then
			return nil
		end

		local character = playerInstance.Character
		local characterStatus = dmvsInfectionReadMarker(character)
		local playerStatus = dmvsInfectionReadMarker(playerInstance)
		local humanoid = character and character:FindFirstChildOfClass("Humanoid")
		local humanoidStatus = dmvsInfectionReadMarker(humanoid)
		if characterStatus == true or playerStatus == true or humanoidStatus == true then
			return true
		end

		if characterStatus == false or playerStatus == false or humanoidStatus == false then
			return false
		end

		return nil
	end

	local function dmvsReadInfectionRoster(teams)
		local frame = playerGui:FindFirstChild("Main")
		frame = frame and frame:FindFirstChild("MainGameFrame")
		if not frame then
			return
		end

		local playerFrame = frame:FindFirstChild("PlayersFrame")
		local regularFrame = frame:FindFirstChild("IngameScore")
		local playerNames = {}
		local displayCandidates = {}
		local ambiguousDisplays = {}
		for _, other in ipairs(Session.Players()) do
			playerNames[other.Name:lower()] = other
			playerNames[tostring(other.UserId)] = other
			local displayKey = other.DisplayName:lower()
			if displayCandidates[displayKey] then
				ambiguousDisplays[displayKey] = true
			end

			displayCandidates[displayKey] = other
		end

		for displayKey, other in pairs(displayCandidates) do
			if not ambiguousDisplays[displayKey] and not playerNames[displayKey] then
				playerNames[displayKey] = other
			end
		end

		local function collect(group, team)
			if not group then
				return
			end

			for _, entry in ipairs(group:GetChildren()) do
				if entry:IsA("GuiObject") then
					local other = playerNames[entry.Name:lower():gsub("^@", "")]
					if not other then
						local entryUserId = entry:GetAttribute("UserId")
						if entryUserId then
							other = playerNames[tostring(entryUserId)]
						end
					end

					if not other then
						for _, sub in ipairs(entry:GetDescendants()) do
							if sub:IsA("TextLabel") and (sub.Name == "PlayerName" or sub.Name == "TextLabel") then
								other = playerNames[sub.Text:lower():gsub("^@", "")]
								if other then
									break
								end
							end
						end
					end

					if other then
						teams[other] = team
					end
				end
			end
		end

		if regularFrame then
			collect(regularFrame:FindFirstChild("TeamRed"), "Red")
			collect(regularFrame:FindFirstChild("TeamBlue"), "Blue")
		end

		if playerFrame then
			collect(playerFrame:FindFirstChild("TeamRedFrame"), "Red")
			collect(playerFrame:FindFirstChild("TeamBlueFrame"), "Blue")
		end
	end

	local function dmvsReadInfectionGui()
		local main = playerGui:FindFirstChild("Main")
		local frame = main and main:FindFirstChild("FFATopFrame")
		local list = frame and frame:FindFirstChild("PlrList")
		local label1 = frame and frame:FindFirstChild("Label1")
		local label2 = frame and frame:FindFirstChild("Label2")
		if not (frame and frame:IsA("GuiObject") and frame.Visible and list and list:IsA("Frame") and list.Visible and label2 and label2:IsA("TextLabel") and label2.Text == "Infection") then
			return false, {}, nil
		end

		local roles = {}
		for _, row in ipairs(list:GetChildren()) do
			if row:IsA("Frame") and row.Name:match("^Player%d+$") and row.Visible then
				local headshot = row:FindFirstChild("Headshot")
				local status = row:FindFirstChild("Kills")
				if headshot and headshot:IsA("ImageLabel") and status and status:IsA("TextLabel") then
					local role = status.Text
					if role == "Zombie" or role == "Survivor" then
						local userId = tonumber(headshot.Image:match("[?&]id=(%d+)"))
						local other = userId and Players:GetPlayerByUserId(userId)
						if other then
							roles[other] = role
						end
					end
				end
			end
		end

		local localRole = roles[player]
		if label1 and label1:IsA("TextLabel") then
			local headline = label1.Text
			if headline:find("You're INFECTED!", 1, true) == 1 then
				localRole = "Zombie"
			elseif headline:find("Survive!", 1, true) == 1 then
				localRole = "Survivor"
			end
		end

		return true, roles, localRole
	end

	local dmvsElfectionState = {
		Active = false,
		Panel = nil,
		Roles = {},
		LocalRole = nil,
		LastRefresh = -math.huge,
		RefreshInterval = 0.12
	}

	local function dmvsElfectionRole(text)
		if type(text) ~= "string" then return nil end
		local normalized = text:lower():match("^%s*(.-)%s*$")
		if normalized == "elf" or normalized == "infected" then return "Infected" end
		if normalized == "survivor" or normalized == "survivors" then return "Survivor" end
		return nil
	end

	local function dmvsElfectionPanel()
		local main = playerGui:FindFirstChild("Main")
		local panel = main and main:FindFirstChild("FFATopFrame")
		if not panel or not panel:IsA("GuiObject") or not panel.Visible then return nil end
		local label = panel:FindFirstChild("Label2")
		if not label or not label:IsA("TextLabel") or not label.Text:lower():find("elfection", 1, true) then
			return nil
		end
		return panel
	end

	dmvsReadElfectionState = function(force)
		local state = dmvsElfectionState
		local panel = dmvsElfectionPanel()
		local now = os.clock()
		if not force and panel == state.Panel and now - state.LastRefresh < state.RefreshInterval then
			return state
		end

		local roles = {}
		local localRole
		if panel then
			local list = panel:FindFirstChild("PlrList")
			if list and list:IsA("GuiObject") and list.Visible then
				for _, row in ipairs(list:GetChildren()) do
					if row:IsA("GuiObject") and row.Visible then
						local portrait = row:FindFirstChild("Headshot")
						local status = row:FindFirstChild("Kills")
						if portrait and portrait:IsA("ImageLabel") and status and status:IsA("TextLabel") then
							local userId = tonumber(portrait.Image:match("[?&]id=(%d+)"))
							local role = dmvsElfectionRole(status.Text)
							if userId and role then roles[userId] = role end
						end
					end
				end
			end
			localRole = roles[player.UserId]
			local headline = panel:FindFirstChild("Label1")
			if headline and headline:IsA("TextLabel") then
				local message = headline.Text:lower()
				if message:find("you're an elf", 1, true) or message:find("you're infected", 1, true)
					or message:find("you are an elf", 1, true) or message:find("you are infected", 1, true) then
					localRole = "Infected"
				elseif message:find("survive!", 1, true) or message:find("you're a survivor", 1, true)
					or message:find("you are a survivor", 1, true) then
					localRole = "Survivor"
				end
			end
			if localRole then roles[player.UserId] = localRole end
		end

		state.Active = panel ~= nil
		state.Panel = panel
		state.Roles = roles
		state.LocalRole = localRole
		state.LastRefresh = now
		return state
	end

	local function dmvsElfectionMatchAllowed(other)
		if not other or other == player or other.Parent ~= Players then return false end
		for _, attribute in ipairs({ "Game", "MatchId" }) do
			local mine = player:GetAttribute(attribute)
			local theirs = other:GetAttribute(attribute)
			if mine ~= nil and mine ~= "" and theirs ~= nil and theirs ~= "" and mine ~= theirs then
				return false
			end
		end
		return true
	end

	local function dmvsElfectionMarkDirty()
		dmvsElfectionState.LastRefresh = -math.huge
	end

	local function dmvsClearInfectionRound(ended)
		local state = dmvsInfectionState
		table.clear(state.Converted)
		table.clear(state.ConvertedAt)
		table.clear(state.Pending)
		table.clear(state.LateJoiners)
		table.clear(state.Inferred)
		table.clear(state.Targets)
		table.clear(state.RoleTeams)
		table.clear(state.Roles)
		state.LocalRole = nil
		state.GuiActive = false
		state.Active = false
		state.RoundEnded = ended == true
		state.LastRefresh = -math.huge
		if dmvsInvalidateRedirectSelection then
			dmvsInvalidateRedirectSelection()
		end
	end

	local function dmvsRefreshInfectionState(force)
		local state = dmvsInfectionState
		local now = os.clock()
		local localGame = player:GetAttribute("Game")
		local matchId = player:GetAttribute("MatchId")
		if state.HasMatchContext and (localGame ~= state.LastLocalGame or matchId ~= state.LastMatchId) then
			dmvsClearInfectionRound(false)
		end

		state.HasMatchContext = true
		state.LastLocalGame = localGame
		state.LastMatchId = matchId
		if not force and now - state.LastRefresh < (state.GuiActive and 0.15 or state.RefreshInterval) then
			return state
		end

		state.LastRefresh = now
		local guiActive, guiRoles, guiLocalRole = dmvsReadInfectionGui()
		local regularRoster = dmvsRefreshScoreboardTeams(false)
		local foundPatientZero = false
		local ownCharacter = player.Character
		local myRoot = ownCharacter and ownCharacter:FindFirstChild("HumanoidRootPart")
		local allPlayers = Session.Players()
		for _, other in ipairs(allPlayers) do
			if dmvsInfectionHasPatientZero(other) then
				local compatible = other == player
				if not compatible then
					compatible = true
					local otherGame = other:GetAttribute("Game")
					local otherMatch = other:GetAttribute("MatchId")
					if localGame ~= nil and localGame ~= "" and otherGame ~= nil and otherGame ~= "" and localGame ~= otherGame then
						compatible = false
					end

					if (localGame == nil or localGame == "") and otherGame ~= nil and otherGame ~= "" then
						compatible = false
					end

					if matchId ~= nil and matchId ~= "" and otherMatch ~= nil and otherMatch ~= "" and matchId ~= otherMatch then
						compatible = false
					end

					local theirCharacter = other.Character
					local theirRoot = theirCharacter and theirCharacter:FindFirstChild("HumanoidRootPart")
					if myRoot and theirRoot and (myRoot.Position - theirRoot.Position).Magnitude > 1200 then
						compatible = false
					end
				end

				if compatible then
					foundPatientZero = true
					break
				end
			end
		end

		local modeAttribute
		for _, name in ipairs(dmvsInfectionModeAttributes) do
			local value = player:GetAttribute(name)
			if typeof(value) == "string" and value ~= "" then
				modeAttribute = value:lower()
				break
			end
		end

		if not modeAttribute then
			for _, name in ipairs(dmvsInfectionModeAttributes) do
				local value = workspace:GetAttribute(name)
				if typeof(value) == "string" and value ~= "" then
					modeAttribute = value:lower()
					break
				end
			end
		end

		local active = not state.RoundEnded and (guiActive or (not dmvsTeamResolverState.InGame and (modeAttribute == "infection" or (not modeAttribute and (foundPatientZero or (state.Active and not state.GuiActive))))))
		if not active then
			state.GuiActive = false
			state.LocalRole = nil
			table.clear(state.Roles)
			if modeAttribute and modeAttribute ~= "infection" and next(state.LateJoiners) ~= nil then
				table.clear(state.LateJoiners)
			end

			if state.Active or next(state.Targets) ~= nil then
				if modeAttribute and modeAttribute ~= "infection" then
					dmvsClearInfectionRound(false)
				else
					state.Active = false
					table.clear(state.Targets)
					table.clear(state.Inferred)
					table.clear(state.RoleTeams)
					if dmvsInvalidateRedirectSelection then
						dmvsInvalidateRedirectSelection()
					end
				end
			end

			return state
		end

		state.Active = true
		local teams = {}
		dmvsReadInfectionRoster(teams)
		state.RoleTeams = teams
		local infectedTeam
		local ambiguousTeam = false
		local markers = {}
		for _, other in ipairs(allPlayers) do
			local marker = dmvsInfectionAttribute(other)
			markers[other] = marker
			if marker == true or state.Converted[other] == true then
				local team = teams[other]
				if team then
					if infectedTeam and infectedTeam ~= team then
						ambiguousTeam = true
					end

					infectedTeam = team
				end
			end
		end

		local inferred = {}
		if infectedTeam and not ambiguousTeam then
			for other, team in pairs(teams) do
				if team == infectedTeam and markers[other] ~= false then
					inferred[other] = true
				end
			end
		end

		state.Inferred = inferred
		local function createTargets()
			local targets = {}
			for _, other in ipairs(allPlayers) do
				if markers[other] == true or state.Converted[other] == true or (markers[other] ~= false and inferred[other] == true) then
					targets[other] = true
				end
			end

			return targets
		end

		local targets = createTargets()
		local infectedRoots = {}
		for infectedPlayer in pairs(targets) do
			local infectedCharacter = infectedPlayer.Character
			local infectedRoot = infectedCharacter and infectedCharacter:FindFirstChild("HumanoidRootPart")
			if infectedRoot and infectedRoot:IsA("BasePart") then
				infectedRoots[#infectedRoots + 1] = infectedRoot
			end
		end

		for _, other in ipairs(allPlayers) do
			if other ~= player and state.LateJoiners[other] and markers[other] == nil and not targets[other] and other.Character then
				local rosterTeam = teams[other] or regularRoster[other.Name:lower()]
				local otherGame = other:GetAttribute("Game")
				local otherMatch = other:GetAttribute("MatchId")
				local sameGame = localGame ~= nil and localGame ~= "" and otherGame == localGame
				local sameMatch = matchId ~= nil and matchId ~= "" and otherMatch == matchId
				local differentGame = localGame ~= nil and localGame ~= "" and otherGame ~= nil and otherGame ~= "" and otherGame ~= localGame
				local differentMatch = matchId ~= nil and matchId ~= "" and otherMatch ~= nil and otherMatch ~= "" and otherMatch ~= matchId
				if not differentGame and not differentMatch then
					local sharesInfectedTeam = false
					for infectedPlayer in pairs(targets) do
						local infectedRobloxTeam = infectedPlayer.Team
						if infectedRobloxTeam and other.Team == infectedRobloxTeam and (markers[infectedPlayer] == true or state.Converted[infectedPlayer] == true or inferred[infectedPlayer] == true) then
							sharesInfectedTeam = true
							break
						end
					end

					local nearInfected = false
					if not rosterTeam and not sameGame and not sameMatch and not sharesInfectedTeam then
						local characterRoot = other.Character:FindFirstChild("HumanoidRootPart")
						if characterRoot and characterRoot:IsA("BasePart") then
							local position = characterRoot.Position
							for _, infectedRoot in ipairs(infectedRoots) do
								if (infectedRoot.Position - position).Magnitude <= 300 then
									nearInfected = true
									break
								end
							end
						end
					end

					local participates = rosterTeam ~= nil or sameGame or sameMatch or sharesInfectedTeam or nearInfected
					if participates and (not infectedTeam or ambiguousTeam or not rosterTeam or rosterTeam == infectedTeam) then
						targets[other] = true
					end
				end
			end
		end

		local pending = state.Pending
		local changed = true
		while changed do
			changed = false
			for index = #pending, 1, -1 do
				local entry = pending[index]
				if now - entry.Time > 10 or entry.Killer.Parent ~= Players or entry.Victim.Parent ~= Players then
					table.remove(pending, index)
				elseif targets[entry.Killer] and not targets[entry.Victim] and (not state.ConvertedAt[entry.Killer] or state.ConvertedAt[entry.Killer] <= entry.Time) then
					state.Converted[entry.Victim] = true
					state.ConvertedAt[entry.Victim] = entry.Time
					targets[entry.Victim] = true
					table.remove(pending, index)
					changed = true
				elseif targets[entry.Killer] then
					table.remove(pending, index)
				end
			end
		end

		local previous = state.Targets
		local targetChanged = false
		for other in pairs(previous) do
			if not targets[other] then
				targetChanged = true;
				break
			end
		end

		if not targetChanged then
			for other in pairs(targets) do
				if not previous[other] then
					targetChanged = true;
					break
				end
			end
		end

		state.Targets = targets
		local roles = guiRoles
		for _, other in ipairs(allPlayers) do
			if roles[other] == nil then
				if markers[other] == true or targets[other] then
					roles[other] = "Zombie"
				elseif markers[other] == false then
					roles[other] = "Survivor"
				end
			end
		end

		local localRole = guiLocalRole or roles[player]
		local rolesChanged = state.GuiActive ~= guiActive or state.LocalRole ~= localRole
		if not rolesChanged then
			for other, role in pairs(state.Roles) do
				if roles[other] ~= role then
					rolesChanged = true;
					break
				end
			end
		end

		if not rolesChanged then
			for other, role in pairs(roles) do
				if state.Roles[other] ~= role then
					rolesChanged = true;
					break
				end
			end
		end

		state.GuiActive = guiActive
		state.Roles = roles
		state.LocalRole = localRole
		if (targetChanged or rolesChanged) and dmvsInvalidateRedirectSelection then
			dmvsInvalidateRedirectSelection()
		end

		return state
	end

	dmvsIsInfectionMode = function()
		return dmvsRefreshInfectionState(false).Active
	end

	local function dmvsInfectionMatchAllowed(targetPlayer, allowMissingCharacter)
		if not targetPlayer or targetPlayer == player or not targetPlayer.Parent or (not allowMissingCharacter and not targetPlayer.Character) then
			return false
		end

		local myGame = player:GetAttribute("Game")
		local targetGame = targetPlayer:GetAttribute("Game")
		if myGame ~= nil and myGame ~= "" and targetGame ~= nil and targetGame ~= "" and myGame ~= targetGame then
			return false
		end

		if (myGame == nil or myGame == "") and targetGame ~= nil and targetGame ~= "" then
			return false
		end

		local myMatch = player:GetAttribute("MatchId")
		local targetMatch = targetPlayer:GetAttribute("MatchId")
		if myMatch ~= nil and myMatch ~= "" and targetMatch ~= nil and targetMatch ~= "" and myMatch ~= targetMatch then
			return false
		end

		local myRoot = player.Character and player.Character:FindFirstChild("HumanoidRootPart")
		local otherRoot = targetPlayer.Character and targetPlayer.Character:FindFirstChild("HumanoidRootPart")
		if myRoot and otherRoot and (myRoot.Position - otherRoot.Position).Magnitude > 1200 then
			return false
		end

		return true
	end

	local function dmvsInfectionMarkDirty()
		dmvsInfectionState.LastRefresh = -math.huge
		dmvsElfectionMarkDirty()
	end

	local function dmvsInfectionOnKill(killer, victim)
		if typeof(killer) ~= "Instance" or not killer:IsA("Player") or typeof(victim) ~= "Instance" or not victim:IsA("Player") or killer == victim or not dmvsIsInfectionMode() or (killer ~= player and not dmvsInfectionMatchAllowed(killer, true)) or (victim ~= player and not dmvsInfectionMatchAllowed(victim, true)) then
			return
		end

		local state = dmvsRefreshInfectionState(false)
		if state.Targets[victim] then
			return
		end

		if state.Targets[killer] then
			state.Converted[victim] = true
			state.ConvertedAt[victim] = os.clock()
			state.LastRefresh = -math.huge
			dmvsRefreshInfectionState(true)
		else
			if #state.Pending >= 96 then
				table.remove(state.Pending, 1)
			end

			state.Pending[#state.Pending + 1] = { Killer = killer, Victim = victim, Time = os.clock() }
			state.LastRefresh = -math.huge
		end
	end

	local dmvsIsInSameGame
	dmvsIsInSameGame = function(targetPlayer)
		if not targetPlayer or targetPlayer == player or not targetPlayer.Parent then
			return false
		end

		local roster = dmvsRefreshScoreboardTeams(false)
		if not dmvsTeamResolverState.InGame or not roster[string.lower(targetPlayer.Name)] then
			return false
		end

		local myGame = player:GetAttribute("Game")
		local targetGame = targetPlayer:GetAttribute("Game")
		if myGame ~= nil and myGame ~= "" and targetGame ~= nil and targetGame ~= "" then
			if myGame ~= targetGame then
				return false
			end
		elseif (myGame == nil or myGame == "") and targetGame ~= nil and targetGame ~= "" then
			return false
		end

		local myMatch = player:GetAttribute("MatchId")
		local targetMatch = targetPlayer:GetAttribute("MatchId")
		if myMatch ~= nil and myMatch ~= "" and targetMatch ~= nil and targetMatch ~= "" and myMatch ~= targetMatch then
			return false
		end

		return true
	end

	local function dmvsResolvePlayerTeam(targetPlayer)
		if not targetPlayer then
			return nil
		end

		local snapshot = dmvsRefreshScoreboardTeams(false)
		local byName = snapshot[string.lower(targetPlayer.Name)]
		if not byName and targetPlayer.DisplayName then
			byName = snapshot[string.lower(targetPlayer.DisplayName)]
		end

		if byName then
			return byName
		end

		local attr = targetPlayer:GetAttribute("Team") or targetPlayer:GetAttribute("team")
		if attr ~= nil and tostring(attr) ~= "" then
			return tostring(attr)
		end

		if targetPlayer.Team then
			return targetPlayer.Team.Name
		end

		local teamColor = targetPlayer.TeamColor
		if teamColor and teamColor.Name ~= "White" and teamColor.Name ~= "Medium stone grey" then
			return "Color:" .. teamColor.Name
		end

		return nil
	end

	local function dmvsPlayersAreEnemies(firstPlayer, secondPlayer)
		if not firstPlayer or not secondPlayer or firstPlayer == secondPlayer then
			return false
		end

		local firstTeam = dmvsResolvePlayerTeam(firstPlayer)
		local secondTeam = dmvsResolvePlayerTeam(secondPlayer)
		if firstTeam ~= nil and secondTeam ~= nil then
			return firstTeam ~= secondTeam
		end

		return true
	end

	local function updateMyTeam()
		dmvsElfectionMarkDirty()
		dmvsInvalidateScoreboard()
		if dmvsInvalidateRedirectSelection then
			dmvsInvalidateRedirectSelection()
		end
	end

	local function updateEnemy()
		dmvsElfectionMarkDirty()
		dmvsInvalidateScoreboard()
		dmvsInfectionMarkDirty()
		if dmvsInvalidateRedirectSelection then
			dmvsInvalidateRedirectSelection()
		end
	end

	local dmvsTeamPlayerConnections = {}
	local dmvsInfectionCharacterConnections = {}
	local function disconnectPlayerTeamEvents(p)
		ConnectionManager.CleanupList(dmvsInfectionCharacterConnections[p])
		dmvsInfectionCharacterConnections[p] = nil
		local connections = dmvsTeamPlayerConnections[p]
		if connections then
			ConnectionManager.CleanupList(connections)
			dmvsTeamPlayerConnections[p] = nil
		end
	end

	local function dmvsWatchInfectionCharacter(p, character)
		ConnectionManager.CleanupList(dmvsInfectionCharacterConnections[p])
		dmvsInfectionCharacterConnections[p] = nil
		if not character then
			return
		end

		local connections = ConnectionManager.newList()
		dmvsInfectionCharacterConnections[p] = connections
		local function changed(name)
			if name == "InfectionPatientZero" or name == "InfectionInfected" or name == "IsInfected" or name == "Infected" or name == "IsZombie" or name == "Zombie" then
				dmvsInfectionMarkDirty()
				updateEnemy()
			end
		end

		connections[#connections + 1] = Session.Connect(character.AttributeChanged, changed)
		local function bindHumanoid(humanoid)
			if humanoid and humanoid:IsA("Humanoid") then
				connections[#connections + 1] = Session.Connect(humanoid.AttributeChanged, changed)
			end
		end

		bindHumanoid(character:FindFirstChildOfClass("Humanoid"))
		connections[#connections + 1] = Session.Connect(character.ChildAdded, function(child)
			if child:IsA("Humanoid") then
				bindHumanoid(child)
				dmvsInfectionMarkDirty()
			end
		end)
	end

	local function setupPlayerEvents(p)
		if not p or p == player or not p.Parent then
			return
		end

		disconnectPlayerTeamEvents(p)
		dmvsTeamPlayerConnections[p] = ConnectionManager.newList({
			Session.Connect(p:GetPropertyChangedSignal("Team"), updateEnemy),
			Session.Connect(p:GetPropertyChangedSignal("TeamColor"), updateEnemy),
			Session.Connect(p:GetAttributeChangedSignal("Team"), updateEnemy),
			Session.Connect(p:GetAttributeChangedSignal("team"), updateEnemy),
			Session.Connect(p:GetAttributeChangedSignal("Game"), updateEnemy),
			Session.Connect(p:GetAttributeChangedSignal("MatchId"), updateEnemy),
			Session.Connect(p.AttributeChanged, function(name)
				if name == "InfectionPatientZero" or name == "InfectionInfected" or name == "IsInfected" or name == "Infected" or name == "IsZombie" or name == "Zombie" then
					dmvsInfectionMarkDirty()
					updateEnemy()
				end
			end),
			Session.Connect(p.CharacterAdded, function(character)
				dmvsWatchInfectionCharacter(p, character)
				dmvsInfectionMarkDirty()
				updateEnemy()
			end),
			Session.Connect(p.CharacterRemoving, function(character)
				dmvsWatchInfectionCharacter(p, nil)
				dmvsInfectionMarkDirty()
				if dmvsClearTargetParts then
					dmvsClearTargetParts(character)
				end
			end)
		})

		dmvsWatchInfectionCharacter(p, p.Character)
		updateEnemy()
	end

	local nexvyrTargetConnections = ConnectionManager.newList()
	local nexvyrTargetMonitorActive = false
	local nexvyrTargetMonitorSession = 0
	local function nexvyrMonitorConnection(connection)
		nexvyrTargetConnections[#nexvyrTargetConnections + 1] = connection
		return connection
	end

	local function nexvyrStartTargetMonitor()
		if nexvyrTargetMonitorActive then
			return
		end

		nexvyrTargetMonitorActive = true
		nexvyrTargetMonitorSession += 1
		local session = nexvyrTargetMonitorSession
		local function localChanged()
			updateMyTeam();
			dmvsInfectionMarkDirty()
		end

		for _, name in ipairs({ "Team", "TeamColor" }) do
			nexvyrMonitorConnection(Session.Connect(player:GetPropertyChangedSignal(name), localChanged))
		end

		for _, name in ipairs({ "Team", "team", "Game", "MatchId", "GameMode", "MatchMode", "Mode" }) do
			nexvyrMonitorConnection(Session.Connect(player:GetAttributeChangedSignal(name), localChanged))
		end

		nexvyrMonitorConnection(Session.Connect(player.AttributeChanged, function(name)
			if name == "InfectionPatientZero" or name == "InfectionInfected" or name == "IsInfected" or name == "Infected" or name == "IsZombie" or name == "Zombie" then
				dmvsInfectionMarkDirty()
			end
		end))

		nexvyrMonitorConnection(Session.Connect(player.CharacterAdded, dmvsInfectionMarkDirty))
		local monitoredGuiNodes = {
			IngameScore = true, TeamRed = true, TeamBlue = true, FFATopFrame = true,
			PlrList = true, Label1 = true, Label2 = true, Headshot = true, Kills = true
		}
		local watchedElfectionNodes = setmetatable({}, { __mode = "k" })
		local function watchElfectionNode(instance)
			local name = instance.Name
			if not (name == "FFATopFrame" or name == "PlrList" or name == "Label1"
				or name == "Label2" or name == "Headshot" or name == "Kills"
				or name:match("^Player%d+$")) or watchedElfectionNodes[instance] then
				return
			end
			watchedElfectionNodes[instance] = true
			if (name == "Label1" or name == "Label2" or name == "Kills") and instance:IsA("TextLabel") then
				nexvyrMonitorConnection(Session.Connect(instance:GetPropertyChangedSignal("Text"), dmvsElfectionMarkDirty))
			elseif name == "Headshot" and instance:IsA("ImageLabel") then
				nexvyrMonitorConnection(Session.Connect(instance:GetPropertyChangedSignal("Image"), dmvsElfectionMarkDirty))
			end
			if instance:IsA("GuiObject") then
				nexvyrMonitorConnection(Session.Connect(instance:GetPropertyChangedSignal("Visible"), dmvsElfectionMarkDirty))
			end
		end
		for _, instance in ipairs(playerGui:GetDescendants()) do
			watchElfectionNode(instance)
		end
		nexvyrMonitorConnection(Session.Connect(playerGui.DescendantAdded, function(instance)
			watchElfectionNode(instance)
			if monitoredGuiNodes[instance.Name] then
				dmvsInvalidateScoreboard()
				dmvsInfectionMarkDirty()
			end
		end))

		nexvyrMonitorConnection(Session.Connect(playerGui.DescendantRemoving, function(instance)
			if instance == dmvsTeamResolverState.Scoreboard or monitoredGuiNodes[instance.Name] then
				dmvsInvalidateScoreboard()
				dmvsInfectionMarkDirty()
			end
		end))

		for _, other in ipairs(Session.Players()) do
			if other ~= player then
				setupPlayerEvents(other)
			end
		end

		nexvyrMonitorConnection(Session.Connect(Players.PlayerAdded, function(other)
			dmvsInfectionState.LateJoiners[other] = true
			setupPlayerEvents(other)
			dmvsInfectionMarkDirty()
		end))

		nexvyrMonitorConnection(Session.Connect(Players.PlayerRemoving, function(other)
			disconnectPlayerTeamEvents(other)
			for i = #dmvsInfectionState.Pending, 1, -1 do
				local entry = dmvsInfectionState.Pending[i]
				if entry.Killer == other or entry.Victim == other then
					table.remove(dmvsInfectionState.Pending, i)
				end
			end

			for _, bucket in ipairs({ "Converted", "ConvertedAt", "LateJoiners", "Inferred", "Targets", "RoleTeams" }) do
				dmvsInfectionState[bucket][other] = nil
			end

			updateEnemy()
		end))

		dmvsInvalidateScoreboard()
		dmvsInfectionMarkDirty()
		Session.Spawn(function()
			local registered = {}
			local listeners = {
				["RE/Combat/Killed"] = dmvsInfectionOnKill,
				["RE/Match/PlayerRespawned"] = dmvsInfectionMarkDirty,
				["RE/Match/StartRoundGui"] = function()
					dmvsClearInfectionRound(false)
				end,
				["RE/Match/MatchResults"] = function()
					if dmvsInfectionState.Active then
						dmvsClearInfectionRound(true)
					end
				end
			}

			while nexvyrTargetMonitorActive and session == nexvyrTargetMonitorSession do
				local packages = ReplicatedStorage:FindFirstChild("Packages")
				local networking = packages and packages:FindFirstChild("Networking")
				local finished = true
				for name, callback in pairs(listeners) do
					if not registered[name] then
						local remote = networking and networking:FindFirstChild(name)
						if remote and remote:IsA("RemoteEvent") then
							nexvyrMonitorConnection(Session.Connect(remote.OnClientEvent, callback))
							registered[name] = true
						else
							finished = false
						end
					end
				end

				if finished then
					break
				end

				task.wait(2)
			end
		end)
	end

	local function nexvyrStopTargetMonitor()
		if not nexvyrTargetMonitorActive then
			return
		end

		nexvyrTargetMonitorActive = false
		nexvyrTargetMonitorSession += 1
		ConnectionManager.CleanupList(nexvyrTargetConnections)
		for other in pairs(dmvsTeamPlayerConnections) do
			disconnectPlayerTeamEvents(other)
		end

		ConnectionManager.CleanupList(dmvsTeamResolverState.WatchConnections)
		dmvsTeamResolverState.Scoreboard = nil
		dmvsTeamResolverState.Snapshot = {}
		dmvsTeamResolverState.InGame = false
		dmvsTeamResolverState.Dirty = true
		dmvsClearInfectionRound(false)
		dmvsElfectionState.Active = false
		dmvsElfectionState.Panel = nil
		dmvsElfectionState.Roles = {}
		dmvsElfectionState.LocalRole = nil
		dmvsElfectionMarkDirty()
	end

	Session.Cleanups:Add(nexvyrStopTargetMonitor)
	nexvyrRefreshTargetMonitor = function()
		if autoShootEnabled or autoShootAgresivoEnabled or silentAimManualEnabled or KnifeSK.apuntando() or KnifeSK.at.on or equipGunEnabled or (espEnabled and (espSettings.Glow or espSettings.Box or espSettings.Name)) or hitboxEnabled or KillAllEnabled then
			nexvyrStartTargetMonitor()
		else
			nexvyrStopTargetMonitor()
		end
	end

	isEnemy = function(targetPlayer)
		if not targetPlayer or targetPlayer == player or targetPlayer.Parent ~= Players or not targetPlayer.Character then
			return false
		end

		local elfection = dmvsReadElfectionState()
		if elfection.Active then
			local role = elfection.Roles[targetPlayer.UserId]
			return elfection.LocalRole ~= nil and role ~= nil and role ~= elfection.LocalRole
				and dmvsElfectionMatchAllowed(targetPlayer) and dmvsIsTargetAlive(targetPlayer)
		end

		if not dmvsIsInSameGame(targetPlayer) or not dmvsIsTargetAlive(targetPlayer) then
			return false
		end

		return dmvsPlayersAreEnemies(player, targetPlayer)
	end

	esEnemigoValido = function(other)
		if not isEnemy(other) then
			return false
		end

		local character = other.Character
		return character ~= nil and (dmvsReadElfectionState().Active or not character:FindFirstChildOfClass("ForceField"))
			and dmvsIsTargetAlive(other)
	end

	local SAFE_ZONES = {
		{ Center = Vector3.new(-320.50, 280.82, 16.00), Radius = 500 },
		{ Center = Vector3.new(1564.14, -155.45, 40.04), Radius = 300 }
	}

	estaEnLobby = function()
		local character = player.Character
		if not character then
			return true
		end

		local elfection = dmvsReadElfectionState()
		if elfection.Active then
			return elfection.LocalRole == nil
		end

		dmvsRefreshScoreboardTeams(false)
		if dmvsTeamResolverState.InGame then
			return false
		end

		if character:FindFirstChildOfClass("ForceField") then
			return true
		end

		if player.Team then
			local name = player.Team.Name:lower()
			if name:find("lobby") or name:find("spectat") or name:find("espectador") or name:find("menu") or name:find("dead") then
				return true
			end
		end

		local root = character:FindFirstChild("HumanoidRootPart")
		if root then
			for _, zone in ipairs(SAFE_ZONES) do
				if (root.Position - zone.Center).Magnitude <= zone.Radius then
					return true
				end
			end
		end

		return false
	end

	IsInMatchStrict = function()
		local elfection = dmvsReadElfectionState()
		if elfection.Active then
			return elfection.LocalRole ~= nil
		end

		if estaEnLobby() then
			return false
		end

		dmvsRefreshScoreboardTeams(false)
		return dmvsTeamResolverState.InGame or dmvsIsInfectionMode()
	end

	esCuchillo = function(tool)
		if not tool or not tool:IsA("Tool") then
			return false
		end

		if tool:FindFirstChild("Slash") or tool:FindFirstChild("SlashStart") then
			return true
		end

		local name = tool.Name:lower()
		return name:find("knife", 1, true) ~= nil or name:find("cuchillo", 1, true) ~= nil or name:find("dagger", 1, true) ~= nil
	end

	esPistola = function(tool)
		if not tool or not tool:IsA("Tool") then
			return false
		end

		local beam = tool:FindFirstChild("showBeam")
		return beam ~= nil and beam:IsA("RemoteEvent")
	end

	obtenerPistola = function()
		local character = player.Character
		if character then
			for _, tool in ipairs(character:GetChildren()) do
				if esPistola(tool) then
					return tool
				end
			end
		end

		local backpack = player:FindFirstChildOfClass("Backpack")
		if backpack then
			for _, tool in ipairs(backpack:GetChildren()) do
				if esPistola(tool) then
					return tool
				end
			end
		end

		return nil
	end
end

local function estaRecargando(arma)
	if not arma or not arma:IsA("Tool") then
		return false
	end

	for _, name in ipairs({ "Reloading", "IsReloading", "reloading", "isReloading", "Reload", "reload" }) do
		local v = arma:GetAttribute(name)
		if v == true or v == "true" then
			return true
		end
	end

	for _, child in ipairs(arma:GetChildren()) do
		if child:IsA("BoolValue") and child.Value == true then
			local n = string.lower(child.Name)
			if string.find(n, "reload") or string.find(n, "recarg") then
				return true
			end
		end
	end

	local char = player.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	if hum then
		for _, track in ipairs(hum:GetPlayingAnimationTracks()) do
			local animId = track.Animation and track.Animation.AnimationId or ""
			if string.find(string.lower(animId), "reload") then
				return true
			end
		end
	end

	for _, s in ipairs(arma:GetDescendants()) do
		if s:IsA("Sound") and s.Playing then
			local n = string.lower(s.Name)
			if string.find(n, "reload") or string.find(n, "recarg") then
				return true
			end
		end
	end

	return false
end

local function IsRoundTimerActive()
	local gui = player:FindFirstChild("PlayerGui")
	if not gui then
		return false
	end

	local main = gui:FindFirstChild("Main") or gui
	local gameFrame = main:FindFirstChild("MainGameFrame")
	if not gameFrame or not gameFrame.Visible then
		return false
	end

	local score = gameFrame:FindFirstChild("IngameScore")
	local timer = score and score:FindFirstChild("Timer")
	if not timer then
		return false
	end

	if not (timer:IsA("TextLabel") or timer:IsA("TextButton") or timer:IsA("TextBox")) then
		return false
	end

	local txt = tostring(timer.Text or ""):gsub("%s", "")
	if txt == "" then
		return false
	end

	if string.find(txt, "-") then
		return false
	end

	if txt == "0:00" or txt == "00:00" or txt == "0:0" then
		return false
	end

	return txt:match("^%d+:%d%d$") ~= nil
end


Tabs.ExtrasScripts:Section({ Title = "Extra Scripts", Icon = "code" })

Tabs.ExtrasScripts:Button({
	Title = "Copy avatars",
	Icon = "user-check",
	Variant = "Primary",
	Callback = function()
		pcall(function()
			loadstring(game:HttpGet("https://pastebin.com/raw/5MA88wuB"))()
		end)
	end
})

Tabs.ExtrasScripts:Button({
	Title = "Local tools",
	Icon = "wrench",
	Variant = "Primary",
	Callback = function()
		pcall(function()
			loadstring(game:HttpGet("https://gist.githubusercontent.com/nexvyrr/8ec3390a51af46ab89444a5ee3a5d31b/raw/c8a4a6c3bfdd5cb3a5052cfb22d60bac78e1572c/ToolsLocal.lua"))()
		end)
	end
})

Tabs.ExtrasScripts:Button({
	Title = "Local emotes",
	Icon = "smile",
	Variant = "Primary",
	Callback = function()
		pcall(function()
			loadstring(game:HttpGet("https://gist.githubusercontent.com/nexvyrr/ff097bf92e8e9111c0ab9821fd3c5bb3/raw/eaa9dbf17c9978f3052b06bf35aba77b2acf1fbe/EmotesLocal.lua"))()
		end)
	end
})

do
	Tabs.ExtrasScripts:Note({ Text = "More options will be added in the future; they may have small bugs." })
end


do
	Tabs.Graficos:Section({ Title = "Lighting presets", Icon = "palette" })
	local gfxActive = {}
	local nocheSangrientaEffects = {}
	local atardecerEffects = {}
	local sinVidaEffects = {}
	local nocheSangrientaSkyFolder = nil
	local function SaveLightingOriginal(tag)
		local Lighting = game:GetService("Lighting")
		if Lighting:GetAttribute("OrigSaved_" .. tag) then
			return
		end

		Lighting:SetAttribute("Orig_Ambient_" .. tag, Lighting.Ambient)
		Lighting:SetAttribute("Orig_OutdoorAmbient_" .. tag, Lighting.OutdoorAmbient)
		Lighting:SetAttribute("Orig_Brightness_" .. tag, Lighting.Brightness)
		Lighting:SetAttribute("Orig_ClockTime_" .. tag, Lighting.ClockTime)
		Lighting:SetAttribute("Orig_FogColor_" .. tag, Lighting.FogColor)
		Lighting:SetAttribute("Orig_FogEnd_" .. tag, Lighting.FogEnd)
		Lighting:SetAttribute("Orig_FogStart_" .. tag, Lighting.FogStart)
		Lighting:SetAttribute("Orig_ColorShift_Top_" .. tag, Lighting.ColorShift_Top)
		Lighting:SetAttribute("Orig_ColorShift_Bottom_" .. tag, Lighting.ColorShift_Bottom)
		Lighting:SetAttribute("Orig_ExposureCompensation_" .. tag, Lighting.ExposureCompensation)
		Lighting:SetAttribute("Orig_GlobalShadows_" .. tag, Lighting.GlobalShadows)
		Lighting:SetAttribute("Orig_EnvironmentDiffuseScale_" .. tag, Lighting.EnvironmentDiffuseScale)
		Lighting:SetAttribute("Orig_EnvironmentSpecularScale_" .. tag, Lighting.EnvironmentSpecularScale)
		Lighting:SetAttribute("OrigSaved_" .. tag, true)
	end

	local function RestoreLighting(tag)
		local Lighting = game:GetService("Lighting")
		if not Lighting:GetAttribute("OrigSaved_" .. tag) then
			return
		end

		Lighting.Ambient = Lighting:GetAttribute("Orig_Ambient_" .. tag)
		Lighting.OutdoorAmbient = Lighting:GetAttribute("Orig_OutdoorAmbient_" .. tag)
		Lighting.Brightness = Lighting:GetAttribute("Orig_Brightness_" .. tag)
		Lighting.ClockTime = Lighting:GetAttribute("Orig_ClockTime_" .. tag)
		Lighting.FogColor = Lighting:GetAttribute("Orig_FogColor_" .. tag)
		Lighting.FogEnd = Lighting:GetAttribute("Orig_FogEnd_" .. tag)
		Lighting.FogStart = Lighting:GetAttribute("Orig_FogStart_" .. tag)
		Lighting.ColorShift_Top = Lighting:GetAttribute("Orig_ColorShift_Top_" .. tag)
		Lighting.ColorShift_Bottom = Lighting:GetAttribute("Orig_ColorShift_Bottom_" .. tag)
		Lighting.ExposureCompensation = Lighting:GetAttribute("Orig_ExposureCompensation_" .. tag)
		Lighting.GlobalShadows = Lighting:GetAttribute("Orig_GlobalShadows_" .. tag)
		Lighting.EnvironmentDiffuseScale = Lighting:GetAttribute("Orig_EnvironmentDiffuseScale_" .. tag)
		Lighting.EnvironmentSpecularScale = Lighting:GetAttribute("Orig_EnvironmentSpecularScale_" .. tag)
		Lighting:SetAttribute("OrigSaved_" .. tag, nil)
	end

	local function ClearEffects(list)
		for _, v in ipairs(list) do
			pcall(function()
				v:Destroy()
			end)
		end

		table.clear(list)
	end

	local function ApplyNocheSangrienta(state)
		local Lighting = game:GetService("Lighting")
		if state then
			SaveLightingOriginal("NS")
			ClearEffects(nocheSangrientaEffects)
			if nocheSangrientaSkyFolder then
				nocheSangrientaSkyFolder:Destroy()
			end

			nocheSangrientaSkyFolder = Session.New("Folder")
			nocheSangrientaSkyFolder.Name = "NS_SkyX"
			nocheSangrientaSkyFolder.Parent = workspace
			local function makeBeam(angle)
				local beam = Session.New("Part")
				beam.Anchored = true
				beam.CanCollide = false
				beam.CanQuery = false
				beam.Material = Enum.Material.Neon
				beam.Color = Color3.fromRGB(255, 55, 55)
				beam.Transparency = 0.1
				beam.Size = Vector3.new(2600, 26, 26)
				beam.CFrame = CFrame.new(0, 3200, -2200) * CFrame.Angles(0, 0, math.rad(angle))
				beam.Parent = nocheSangrientaSkyFolder
				table.insert(nocheSangrientaEffects, beam)
			end

			makeBeam(45)
			makeBeam(-45)
			local glowPart = Session.New("Part")
			glowPart.Anchored = true
			glowPart.CanCollide = false
			glowPart.CanQuery = false
			glowPart.Material = Enum.Material.Neon
			glowPart.Color = Color3.fromRGB(255, 110, 110)
			glowPart.Transparency = 0.65
			glowPart.Shape = Enum.PartType.Ball
			glowPart.Size = Vector3.new(420, 420, 420)
			glowPart.CFrame = CFrame.new(0, 3200, -2200)
			glowPart.Parent = nocheSangrientaSkyFolder
			table.insert(nocheSangrientaEffects, glowPart)
			local light1 = Session.New("PointLight")
			light1.Color = Color3.fromRGB(255, 80, 80)
			light1.Range = 300
			light1.Brightness = 3
			light1.Parent = glowPart
			table.insert(nocheSangrientaEffects, light1)
			local sky = Session.New("Sky")
			sky.Name = "NS_Sky"
			sky.StarCount = 9000
			sky.MoonAngularSize = 30
			sky.SunAngularSize = 0
			sky.CelestialBodiesShown = true
			sky.Parent = Lighting
			table.insert(nocheSangrientaEffects, sky)
			local cc = Session.New("ColorCorrectionEffect")
			cc.Name = "NS_CC"
			cc.Brightness = 0.05
			cc.Contrast = 0.32
			cc.Saturation = -0.15
			cc.TintColor = Color3.fromRGB(255, 130, 130)
			cc.Parent = Lighting
			table.insert(nocheSangrientaEffects, cc)
			local bloom = Session.New("BloomEffect")
			bloom.Name = "NS_Bloom"
			bloom.Intensity = 1
			bloom.Size = 90
			bloom.Threshold = 0.45
			bloom.Parent = Lighting
			table.insert(nocheSangrientaEffects, bloom)
			local blur = Session.New("BlurEffect")
			blur.Name = "NS_Blur"
			blur.Size = 3
			blur.Parent = Lighting
			table.insert(nocheSangrientaEffects, blur)
			local atmo = Session.New("Atmosphere")
			atmo.Name = "NS_Atmo"
			atmo.Density = 0.42
			atmo.Offset = 0
			atmo.Color = Color3.fromRGB(60, 12, 12)
			atmo.Decay = Color3.fromRGB(80, 20, 20)
			atmo.Glare = 0.5
			atmo.Haze = 1.6
			atmo.Parent = Lighting
			table.insert(nocheSangrientaEffects, atmo)
			Lighting.ClockTime = 0
			Lighting.Brightness = 1.2
			Lighting.Ambient = Color3.fromRGB(130, 110, 110)
			Lighting.OutdoorAmbient = Color3.fromRGB(180, 140, 140)
			Lighting.FogColor = Color3.fromRGB(22, 5, 5)
			Lighting.FogEnd = 1200
			Lighting.FogStart = 150
			Lighting.ColorShift_Top = Color3.fromRGB(125, 25, 25)
			Lighting.ColorShift_Bottom = Color3.fromRGB(65, 8, 8)
			Lighting.ExposureCompensation = -0.2
			Lighting.GlobalShadows = true
			Lighting.EnvironmentDiffuseScale = 0.5
			Lighting.EnvironmentSpecularScale = 0.5
		else
			ClearEffects(nocheSangrientaEffects)
			if nocheSangrientaSkyFolder then
				nocheSangrientaSkyFolder:Destroy()
				nocheSangrientaSkyFolder = nil
			end

			RestoreLighting("NS")
		end
	end

	local function ApplyAtardecer(state)
		local Lighting = game:GetService("Lighting")
		if state then
			SaveLightingOriginal("AF")
			ClearEffects(atardecerEffects)
			local cc = Session.New("ColorCorrectionEffect")
			cc.Name = "AF_CC"
			cc.Brightness = 0.05
			cc.Contrast = 0.14
			cc.Saturation = 0.22
			cc.TintColor = Color3.fromRGB(255, 205, 165)
			cc.Parent = Lighting
			table.insert(atardecerEffects, cc)
			local bloom = Session.New("BloomEffect")
			bloom.Name = "AF_Bloom"
			bloom.Intensity = 0.32
			bloom.Size = 40
			bloom.Threshold = 0.92
			bloom.Parent = Lighting
			table.insert(atardecerEffects, bloom)
			local rays = Session.New("SunRaysEffect")
			rays.Name = "AF_Rays"
			rays.Intensity = 0.15
			rays.Spread = 0.9
			rays.Parent = Lighting
			table.insert(atardecerEffects, rays)
			local sky = Session.New("Sky")
			sky.Name = "AF_Sky"
			sky.SunAngularSize = 18
			sky.MoonAngularSize = 0
			sky.StarCount = 2000
			sky.Parent = Lighting
			table.insert(atardecerEffects, sky)
			local atmo = Session.New("Atmosphere")
			atmo.Name = "AF_Atmo"
			atmo.Density = 0.36
			atmo.Offset = 0.1
			atmo.Color = Color3.fromRGB(255, 185, 135)
			atmo.Decay = Color3.fromRGB(255, 125, 85)
			atmo.Glare = 0.2
			atmo.Haze = 1.2
			atmo.Parent = Lighting
			table.insert(atardecerEffects, atmo)
			Lighting.ClockTime = 6.3
			Lighting.Brightness = 2.4
			Lighting.Ambient = Color3.fromRGB(85, 62, 55)
			Lighting.OutdoorAmbient = Color3.fromRGB(125, 92, 80)
			Lighting.FogColor = Color3.fromRGB(240, 185, 145)
			Lighting.FogEnd = 2500
			Lighting.FogStart = 200
			Lighting.ColorShift_Top = Color3.fromRGB(255, 185, 105)
			Lighting.ColorShift_Bottom = Color3.fromRGB(205, 105, 85)
			Lighting.ExposureCompensation = 0.08
			Lighting.GlobalShadows = true
			Lighting.EnvironmentDiffuseScale = 0.8
			Lighting.EnvironmentSpecularScale = 0.6
		else
			ClearEffects(atardecerEffects)
			RestoreLighting("AF")
		end
	end

	local function ApplySinVida(state)
		local Lighting = game:GetService("Lighting")
		if state then
			SaveLightingOriginal("SV")
			ClearEffects(sinVidaEffects)
			local cc = Session.New("ColorCorrectionEffect")
			cc.Name = "SV_CC"
			cc.Brightness = 0.05
			cc.Contrast = 0.22
			cc.Saturation = -1
			cc.TintColor = Color3.fromRGB(222, 226, 232)
			cc.Parent = Lighting
			table.insert(sinVidaEffects, cc)
			local bloom = Session.New("BloomEffect")
			bloom.Name = "SV_Bloom"
			bloom.Intensity = 1.25
			bloom.Size = 75
			bloom.Threshold = 0.38
			bloom.Parent = Lighting
			table.insert(sinVidaEffects, bloom)
			local sky = Session.New("Sky")
			sky.Name = "SV_Sky"
			sky.StarCount = 0
			sky.SunAngularSize = 0
			sky.MoonAngularSize = 0
			sky.CelestialBodiesShown = false
			sky.Parent = Lighting
			table.insert(sinVidaEffects, sky)
			local atmo = Session.New("Atmosphere")
			atmo.Name = "SV_Atmo"
			atmo.Density = 0.3
			atmo.Offset = 0.1
			atmo.Color = Color3.fromRGB(180, 185, 190)
			atmo.Decay = Color3.fromRGB(140, 145, 150)
			atmo.Glare = 0
			atmo.Haze = 1.0
			atmo.Parent = Lighting
			table.insert(sinVidaEffects, atmo)
			Lighting.ClockTime = 14
			Lighting.Brightness = 2.2
			Lighting.Ambient = Color3.fromRGB(92, 96, 100)
			Lighting.OutdoorAmbient = Color3.fromRGB(132, 136, 140)
			Lighting.FogColor = Color3.fromRGB(172, 176, 180)
			Lighting.FogEnd = 3000
			Lighting.FogStart = 200
			Lighting.ColorShift_Top = Color3.fromRGB(152, 156, 160)
			Lighting.ColorShift_Bottom = Color3.fromRGB(122, 126, 130)
			Lighting.ExposureCompensation = 0
			Lighting.GlobalShadows = true
			Lighting.EnvironmentDiffuseScale = 0.6
			Lighting.EnvironmentSpecularScale = 0.3
		else
			ClearEffects(sinVidaEffects)
			RestoreLighting("SV")
		end
	end

	local elFinalEffects = {}
	local elFinalClouds = nil
	local elFinalQuality = nil
	local elFinalTech = nil
	local function ApplyElFinal(state)
		local Lighting = game:GetService("Lighting")
		local terrain = workspace:FindFirstChildOfClass("Terrain")
		if state then
			SaveLightingOriginal("EF")
			if Lighting:GetAttribute("Orig_ShadowSoftness_EF") == nil then
				pcall(function()
					Lighting:SetAttribute("Orig_ShadowSoftness_EF", Lighting.ShadowSoftness)
				end)
			end

			ClearEffects(elFinalEffects)
			local function add(inst)
				inst.Parent = Lighting
				table.insert(elFinalEffects, inst)
				return inst
			end

			local cc = Session.New("ColorCorrectionEffect")
			cc.Name = "EF_CC"
			cc.Brightness = -0.01
			cc.Contrast = 0.4
			cc.Saturation = 0.14
			cc.TintColor = Color3.fromRGB(255, 238, 220)
			add(cc)
			local bloom = Session.New("BloomEffect")
			bloom.Name = "EF_Bloom"
			bloom.Intensity = 0.55
			bloom.Size = 28
			bloom.Threshold = 0.9
			add(bloom)
			local rays = Session.New("SunRaysEffect")
			rays.Name = "EF_Rays"
			rays.Intensity = 0.3
			rays.Spread = 1
			add(rays)
			local sky = Session.New("Sky")
			sky.Name = "EF_Sky"
			sky.SunAngularSize = 24
			sky.MoonAngularSize = 11
			sky.StarCount = 3000
			sky.CelestialBodiesShown = true
			add(sky)
			local atmo = Session.New("Atmosphere")
			atmo.Name = "EF_Atmo"
			atmo.Density = 0.32
			atmo.Offset = 0.2
			atmo.Color = Color3.fromRGB(198, 172, 150)
			atmo.Decay = Color3.fromRGB(92, 70, 80)
			atmo.Glare = 0.7
			atmo.Haze = 1.9
			add(atmo)
			if terrain then
				local clouds = terrain:FindFirstChildOfClass("Clouds")
				if clouds then
					elFinalClouds = {
						obj = clouds,
						Enabled = clouds.Enabled,
						Cover = clouds.Cover,
						Density = clouds.Density,
						Color = clouds.Color
					}
				else
					clouds = Session.New("Clouds")
					clouds.Parent = terrain
					elFinalClouds = { created = clouds }
				end

				clouds.Enabled = true
				clouds.Cover = 0.78
				clouds.Density = 0.72
				clouds.Color = Color3.fromRGB(70, 62, 72)
			end

			Lighting.ClockTime = 17.3
			Lighting.Brightness = 3.4
			Lighting.Ambient = Color3.fromRGB(38, 42, 62)
			Lighting.OutdoorAmbient = Color3.fromRGB(78, 82, 108)
			Lighting.ColorShift_Top = Color3.fromRGB(255, 196, 120)
			Lighting.ColorShift_Bottom = Color3.fromRGB(30, 34, 56)
			Lighting.ExposureCompensation = 0.15
			Lighting.FogColor = Color3.fromRGB(52, 48, 60)
			Lighting.FogStart = 250
			Lighting.FogEnd = 2600
			Lighting.GlobalShadows = true
			Lighting.EnvironmentDiffuseScale = 0.9
			Lighting.EnvironmentSpecularScale = 1
			pcall(function()
				Lighting.ShadowSoftness = 0.03
			end)

			pcall(function()
				if gethiddenproperty and sethiddenproperty then
					if elFinalTech == nil then
						elFinalTech = gethiddenproperty(Lighting, "Technology")
					end

					sethiddenproperty(Lighting, "Technology", Enum.Technology.Future)
				end
			end)

			pcall(function()
				local r = settings().Rendering
				if elFinalQuality == nil then
					elFinalQuality = r.QualityLevel
				end

				r.QualityLevel = Enum.QualityLevel.Level21
			end)
		else
			ClearEffects(elFinalEffects)
			if elFinalClouds then
				pcall(function()
					if elFinalClouds.created then
						elFinalClouds.created:Destroy()
					elseif elFinalClouds.obj then
						local o = elFinalClouds.obj
						o.Enabled = elFinalClouds.Enabled
						o.Cover = elFinalClouds.Cover
						o.Density = elFinalClouds.Density
						o.Color = elFinalClouds.Color
					end
				end)

				elFinalClouds = nil
			end

			RestoreLighting("EF")
			local softness = Lighting:GetAttribute("Orig_ShadowSoftness_EF")
			if softness ~= nil then
				pcall(function()
					Lighting.ShadowSoftness = softness
				end)

				Lighting:SetAttribute("Orig_ShadowSoftness_EF", nil)
			end

			if elFinalTech ~= nil then
				pcall(function()
					if sethiddenproperty then
						sethiddenproperty(Lighting, "Technology", elFinalTech)
					end
				end)

				elFinalTech = nil
			end

			if elFinalQuality ~= nil then
				pcall(function()
					settings().Rendering.QualityLevel = elFinalQuality
				end)

				elFinalQuality = nil
			end
		end
	end

	local skypeEffects = {}
	local skypeStash = {}
	local skypeClouds = nil
	local skypeWater = nil
	local skypeQuality = nil
	local skypeTech = nil
	local function ApplySkype(state)
		local Lighting = game:GetService("Lighting")
		local terrain = workspace:FindFirstChildOfClass("Terrain")
		if state then
			SaveLightingOriginal("SK")
			if Lighting:GetAttribute("Orig_ShadowSoftness_SK") == nil then
				pcall(function()
					Lighting:SetAttribute("Orig_ShadowSoftness_SK", Lighting.ShadowSoftness)
				end)
			end

			ClearEffects(skypeEffects)
			table.clear(skypeStash)
			for _, child in ipairs(Lighting:GetChildren()) do
				if child:IsA("Sky") or child:IsA("Atmosphere") then
					table.insert(skypeStash, child)
				end
			end

			for _, inst in ipairs(skypeStash) do
				pcall(function()
					inst.Parent = nil
				end)
			end

			local function add(inst)
				inst.Parent = Lighting
				table.insert(skypeEffects, inst)
				return inst
			end

			local sky = Session.New("Sky")
			sky.Name = "SK_Sky"
			sky.SunAngularSize = 21
			sky.MoonAngularSize = 11
			sky.StarCount = 3000
			sky.CelestialBodiesShown = true
			add(sky)
			local atmo = Session.New("Atmosphere")
			atmo.Name = "SK_Atmo"
			atmo.Density = 0.34
			atmo.Offset = 0.25
			atmo.Color = Color3.fromRGB(170, 197, 232)
			atmo.Decay = Color3.fromRGB(255, 196, 148)
			atmo.Glare = 0.45
			atmo.Haze = 1.8
			add(atmo)
			local cc = Session.New("ColorCorrectionEffect")
			cc.Name = "SK_CC"
			cc.Brightness = 0
			cc.Contrast = 0.2
			cc.Saturation = 0.28
			cc.TintColor = Color3.fromRGB(255, 249, 242)
			add(cc)
			local bloom = Session.New("BloomEffect")
			bloom.Name = "SK_Bloom"
			bloom.Intensity = 0.45
			bloom.Size = 36
			bloom.Threshold = 0.95
			add(bloom)
			local rays = Session.New("SunRaysEffect")
			rays.Name = "SK_Rays"
			rays.Intensity = 0.2
			rays.Spread = 0.85
			add(rays)
			local dof = Session.New("DepthOfFieldEffect")
			dof.Name = "SK_DOF"
			dof.FarIntensity = 0.12
			dof.NearIntensity = 0
			dof.FocusDistance = 120
			dof.InFocusRadius = 90
			add(dof)
			if terrain then
				local clouds = terrain:FindFirstChildOfClass("Clouds")
				if clouds then
					skypeClouds = {
						obj = clouds,
						Enabled = clouds.Enabled,
						Cover = clouds.Cover,
						Density = clouds.Density,
						Color = clouds.Color
					}
				else
					clouds = Session.New("Clouds")
					clouds.Parent = terrain
					skypeClouds = { created = clouds }
				end

				clouds.Enabled = true
				clouds.Cover = 0.6
				clouds.Density = 0.65
				clouds.Color = Color3.fromRGB(255, 255, 255)
				if not skypeWater then
					skypeWater = {
						WaterColor = terrain.WaterColor,
						WaterReflectance = terrain.WaterReflectance,
						WaterTransparency = terrain.WaterTransparency,
						WaterWaveSize = terrain.WaterWaveSize,
						WaterWaveSpeed = terrain.WaterWaveSpeed,
					}
				end

				pcall(function()
					terrain.WaterColor = Color3.fromRGB(28, 128, 158)
					terrain.WaterReflectance = 0.9
					terrain.WaterTransparency = 0.85
					terrain.WaterWaveSize = 0.35
					terrain.WaterWaveSpeed = 14
				end)
			end

			Lighting.ClockTime = 16.2
			Lighting.Brightness = 3
			Lighting.Ambient = Color3.fromRGB(70, 76, 98)
			Lighting.OutdoorAmbient = Color3.fromRGB(112, 122, 148)
			Lighting.ColorShift_Top = Color3.fromRGB(255, 236, 205)
			Lighting.ColorShift_Bottom = Color3.fromRGB(60, 70, 100)
			Lighting.ExposureCompensation = 0.2
			Lighting.FogColor = Color3.fromRGB(190, 205, 226)
			Lighting.FogStart = 400
			Lighting.FogEnd = 4500
			Lighting.GlobalShadows = true
			Lighting.EnvironmentDiffuseScale = 1
			Lighting.EnvironmentSpecularScale = 1
			pcall(function()
				Lighting.ShadowSoftness = 0.12
			end)

			pcall(function()
				if gethiddenproperty and sethiddenproperty then
					if skypeTech == nil then
						skypeTech = gethiddenproperty(Lighting, "Technology")
					end

					sethiddenproperty(Lighting, "Technology", Enum.Technology.Future)
				end
			end)

			pcall(function()
				local r = settings().Rendering
				if skypeQuality == nil then
					skypeQuality = r.QualityLevel
				end

				r.QualityLevel = Enum.QualityLevel.Level21
			end)
		else
			ClearEffects(skypeEffects)
			for _, inst in ipairs(skypeStash) do
				pcall(function()
					inst.Parent = Lighting
				end)
			end

			table.clear(skypeStash)
			if skypeClouds then
				pcall(function()
					if skypeClouds.created then
						skypeClouds.created:Destroy()
					elseif skypeClouds.obj then
						local o = skypeClouds.obj
						o.Enabled = skypeClouds.Enabled
						o.Cover = skypeClouds.Cover
						o.Density = skypeClouds.Density
						o.Color = skypeClouds.Color
					end
				end)

				skypeClouds = nil
			end

			if skypeWater and terrain then
				pcall(function()
					for k, v in pairs(skypeWater) do
						terrain[k] = v
					end
				end)

				skypeWater = nil
			end

			RestoreLighting("SK")
			local softness = Lighting:GetAttribute("Orig_ShadowSoftness_SK")
			if softness ~= nil then
				pcall(function()
					Lighting.ShadowSoftness = softness
				end)

				Lighting:SetAttribute("Orig_ShadowSoftness_SK", nil)
			end

			if skypeTech ~= nil then
				pcall(function()
					if sethiddenproperty then
						sethiddenproperty(Lighting, "Technology", skypeTech)
					end
				end)

				skypeTech = nil
			end

			if skypeQuality ~= nil then
				pcall(function()
					settings().Rendering.QualityLevel = skypeQuality
				end)

				skypeQuality = nil
			end
		end
	end

	local presets = {
		{ Key = "Noche", Title = "Bloody Night", Apply = ApplyNocheSangrienta },
		{ Key = "Atardecer", Title = "Fantasy Sunset", Apply = ApplyAtardecer },
		{ Key = "SinVida", Title = "Lifeless", Apply = ApplySinVida },
		{ Key = "Final", Title = "The End", Apply = ApplyElFinal },
		{ Key = "Skype", Title = "skype", Apply = ApplySkype },
	}
	local activePreset
	local changing = false
	local function selectPreset(preset, enabled)
		if changing then return end
		enabled = enabled == true
		if (gfxActive[preset.Key] == true) == enabled then return end
		changing = true
		local ok, err = pcall(function()
			if enabled and activePreset and activePreset ~= preset then
				local previous = activePreset
				gfxActive[previous.Key] = false
				activePreset = nil
				previous.Apply(false)
				previous.Control:Set(false, true)
			end
			gfxActive[preset.Key] = enabled
			if enabled then activePreset = preset elseif activePreset == preset then activePreset = nil end
			preset.Apply(enabled)
		end)
		changing = false
		if not ok then error(err, 0) end
	end
	for _, preset in ipairs(presets) do
		local entry = preset
		entry.Control = Persist.Control(Tabs.Graficos, "Toggle", "Gfx" .. entry.Key, {
			Title = entry.Title,
			Value = false,
			Callback = function(state) selectPreset(entry, state) end,
		}, function() return gfxActive[entry.Key] == true end)
	end
end

do
	Tabs.Graficos:Section({ Title = "Anti Lag", Icon = "zap" })
	local Lighting = game:GetService("Lighting")
	local BATCH = 300
	local RESTORE_BATCH = 1500
	local active = false
	local restoring = false
	local pendingRestores = {}
	local session = 0
	local connections = ConnectionManager.newList()
	local saved = setmetatable({}, { __mode = "k" })
	local strongSaved = {}
	local pinned = {}
	local COMPARABLE = { number = true, boolean = true, string = true, EnumItem = true, Instance = true }
	local TOGGLE_CLASSES = {
		ParticleEmitter = true,
		Trail = true,
		Beam = true,
		Fire = true,
		Smoke = true,
		Sparkles = true,
		PointLight = true,
		SpotLight = true,
		SurfaceLight = true,
		Highlight = true,
		BloomEffect = true,
		BlurEffect = true,
		ColorCorrectionEffect = true,
		DepthOfFieldEffect = true,
		SunRaysEffect = true,
		Clouds = true
	}
	local MAP_PROPS = { "ColorMap", "MetalnessMap", "NormalMap", "RoughnessMap" }
	local LIGHTING_TARGETS = {
		GlobalShadows = false,
		ShadowSoftness = 0,
		ExposureCompensation = 0,
		EnvironmentDiffuseScale = 0,
		EnvironmentSpecularScale = 0
	}

	local function get(inst, prop)
		return inst[prop]
	end

	local function set(inst, prop, value)
		inst[prop] = value
	end

	local function put(inst, prop, value)
		local store = pinned[inst] and strongSaved or saved
		local rec = store[inst]
		if not rec then
			rec = {}
			store[inst] = rec
		end

		if rec[prop] == nil then
			local okGet, current = pcall(get, inst, prop)
			if not okGet then
				return false
			end

			rec[prop] = current
		end

		return (pcall(set, inst, prop, value))
	end

	local function strip(inst)
		local class = inst.ClassName
		if TOGGLE_CLASSES[class] then
			put(inst, "Enabled", false)
			if class == "ParticleEmitter" then
				put(inst, "Rate", 0)
				put(inst, "LightEmission", 0)
				put(inst, "Transparency", NumberSequence.new(1))
			elseif class == "Trail" or class == "Beam" then
				put(inst, "LightEmission", 0)
				put(inst, "Transparency", NumberSequence.new(1))
			end
		elseif class == "Explosion" or class == "ForceField" then
			put(inst, "Visible", false)
		elseif class == "Decal" or class == "Texture" then
			put(inst, "Transparency", 1)
		elseif class == "SurfaceAppearance" then
			local cleared = true
			for _, prop in ipairs(MAP_PROPS) do
				if not put(inst, prop, "") then
					cleared = false
				end
			end

			if not cleared then
				put(inst, "Parent", nil)
			end
		elseif class == "SpecialMesh" then
			put(inst, "TextureId", "")
		elseif class == "Atmosphere" then
			put(inst, "Density", 0)
			put(inst, "Offset", 0)
			put(inst, "Glare", 0)
			put(inst, "Haze", 0)
		elseif class == "Sky" then
			put(inst, "StarCount", 0)
			put(inst, "CelestialBodiesShown", false)
		elseif class == "Terrain" then
			put(inst, "WaterWaveSize", 0)
			put(inst, "WaterWaveSpeed", 0)
			put(inst, "WaterReflectance", 0)
			put(inst, "Decoration", false)
		elseif inst:IsA("BasePart") then
			put(inst, "Material", Enum.Material.SmoothPlastic)
			put(inst, "Reflectance", 0)
			put(inst, "CastShadow", false)
			if class == "MeshPart" then
				put(inst, "TextureID", "")
			end
		end
	end

	local function sweep(container, mySession)
		local list = container:GetDescendants()
		for index = 1, #list do
			if session ~= mySession or not active then
				return
			end

			pcall(strip, list[index])
			if index % BATCH == 0 then
				task.wait()
			end
		end
	end

	local function applyGlobals()
		pinned[Lighting] = true
		for prop, value in pairs(LIGHTING_TARGETS) do
			put(Lighting, prop, value)
		end

		local okRender, rendering = pcall(function()
			return settings().Rendering
		end)

		if okRender and rendering then
			pinned[rendering] = true
			put(rendering, "QualityLevel", Enum.QualityLevel.Level01)
		end
	end

	local function enable()
		session += 1
		local mySession = session
		active = true
		Session.Spawn(function()
			while restoring do
				task.wait()
			end

			if session ~= mySession or not active then
				return
			end

			applyGlobals()
			for _, container in ipairs({ Lighting, workspace }) do
				connections[#connections + 1] = Session.Connect(container.DescendantAdded, function(inst)
					if active then
						pcall(strip, inst)
					end
				end)
			end

			sweep(Lighting, mySession)
			sweep(workspace, mySession)
		end)
	end

	local function restoreStore(store)
		local count = 0
		for inst, rec in pairs(store) do
			for prop, value in pairs(rec) do
				pcall(set, inst, prop, value)
			end

			count += 1
			if count % RESTORE_BATCH == 0 then
				task.wait()
			end
		end

		for _ = 1, 3 do
			local pending = 0
			for inst, rec in pairs(store) do
				for prop, value in pairs(rec) do
					if COMPARABLE[typeof(value)] then
						local okGet, current = pcall(get, inst, prop)
						if okGet and current ~= value then
							pending += 1
							pcall(set, inst, prop, value)
						end
					end
				end
			end

			if pending == 0 then
				break
			end

			task.wait()
		end
	end

	local function disable()
		session += 1
		active = false
		connections:Cleanup()
		local snapshot = saved
		local strongSnapshot = strongSaved
		saved = setmetatable({}, { __mode = "k" })
		strongSaved = {}
		pinned = {}
		restoring = true
		local record = { Weak = snapshot, Strong = strongSnapshot }
		pendingRestores[#pendingRestores + 1] = record
		local function restoreNow()
			pcall(restoreStore, record.Weak)
			pcall(restoreStore, record.Strong)
			local index = table.find(pendingRestores, record)
			if index then table.remove(pendingRestores, index) end
			restoring = #pendingRestores > 0
		end
		if not Session.Closing then Session.Spawn(restoreNow) end
	end

	Session.Cleanups:Add(function()
		if active then disable() end
		for _, record in ipairs(pendingRestores) do
			pcall(restoreStore, record.Weak)
			pcall(restoreStore, record.Strong)
		end
		table.clear(pendingRestores)
		restoring = false
	end)
	UIElements.TogAntiLag = Persist.Control(Tabs.Graficos, "Toggle", "GfxAntiLag", {
		Title = "Anti Lag",
		Value = false,
		Callback = function(state)
			if state == active then
				return
			end

			if state then
				enable()
			else
				disable()
			end
		end
	}, function()
		return active
	end)

	Tabs.Graficos:Section({ Title = "Select", Icon = "gauge" })
	local fpsSeleccionado
	local function aplicarFps(valor)
		local fps = tonumber(string.match(valor or "", "%d+"))
		if fps and typeof(setfpscap) == "function" then
			pcall(setfpscap, fps)
		end
	end
	UIElements.DropFpsCap = Persist.Control(Tabs.Graficos, "Dropdown", "DropFpsCap", {
		Title = "FPS",
		Values = { "60fps", "120fps", "150fps" },
		Callback = function(Value)
			fpsSeleccionado = Value
			aplicarFps(Value)
		end
	}, function()
		return fpsSeleccionado
	end, function(v)
		fpsSeleccionado = v
		aplicarFps(v)
	end)
end


do
	local TweenService = game:GetService("TweenService")
	local emoteSpamEnabled = false
	local emoteSpamSelected = nil
	local emoteSpamRunning = false
	local EMOTE_SPAM_INTERVAL = 0.2
	local function listarEmotes()
		local char = player.Character
		local hum = char and char:FindFirstChildOfClass("Humanoid")
		if not hum then
			return {}
		end

		local ok, desc = pcall(function()
			return hum:GetAppliedDescription()
		end)

		if not ok or not desc then
			return {}
		end

		local names, seen = {}, {}
		local okEq, equipped = pcall(function()
			return desc:GetEquippedEmotes()
		end)

		if okEq and equipped then
			table.sort(equipped, function(a, b)
				return a.Slot < b.Slot
			end)

			for _, e in ipairs(equipped) do
				if not seen[e.Name] then
					seen[e.Name] = true;
					names[#names + 1] = e.Name
				end
			end
		end

		local okAll, all = pcall(function()
			return desc:GetEmotes()
		end)

		if okAll and all then
			local rest = {}
			for name in pairs(all) do
				if not seen[name] then
					rest[#rest + 1] = name
				end
			end

			table.sort(rest)
			for _, n in ipairs(rest) do
				names[#names + 1] = n
			end
		end

		return names
	end

	local function detenerEmote()
		local char = player.Character
		local hum = char and char:FindFirstChildOfClass("Humanoid")
		if not hum then
			return
		end

		local animator = hum:FindFirstChildOfClass("Animator")
		local animate = char:FindFirstChild("Animate")
		local base = {}
		if animate then
			for _, d in ipairs(animate:GetDescendants()) do
				if d:IsA("Animation") then
					base[d.AnimationId] = true
				end
			end
		end

		local function addTool(tool)
			for _, d in ipairs(tool:GetDescendants()) do
				if d:IsA("Animation") then
					base[d.AnimationId] = true
				end
			end
		end

		for _, child in ipairs(char:GetChildren()) do
			if child:IsA("Tool") then
				addTool(child)
			end
		end

		local backpack = player:FindFirstChildOfClass("Backpack")
		if backpack then
			for _, child in ipairs(backpack:GetChildren()) do
				if child:IsA("Tool") then
					addTool(child)
				end
			end
		end

		if animator then
			for _, track in ipairs(animator:GetPlayingAnimationTracks()) do
				local anim = track.Animation
				if not (anim and base[anim.AnimationId]) then
					pcall(function()
						track:Stop(0.1)
					end)
				end
			end
		end

		if animate and not animacionActualActiva then
			Session.Spawn(function()
				pcall(function()
					animate.Disabled = true
					task.wait()
					animate.Disabled = false
				end)
			end)
		end
	end

	local function iniciarEmoteSpam()
		if emoteSpamRunning or not emoteSpamEnabled then
			return
		end

		emoteSpamRunning = true
		Session.Spawn(function()
			while emoteSpamEnabled do
				local char = player.Character
				local hum = char and char:FindFirstChildOfClass("Humanoid")
				local sel = emoteSpamSelected
				if hum and hum.Health > 0 and sel then
					pcall(function()
						hum:PlayEmote(sel.Name)
					end)
				end

				task.wait(EMOTE_SPAM_INTERVAL)
			end

			emoteSpamRunning = false
		end)
	end

	local function setEmoteSpam(state)
		emoteSpamEnabled = state
		if state then
			iniciarEmoteSpam()
		else
			detenerEmote()
		end
	end

	local BTN_SIZE = 56
	local LT = (type(Library) == "table" and type(Library.Theme) == "table") and Library.Theme or {}
	local GREEN = LT.Accent or Color3.fromHex("#f4f5f7")
	local TEXT_ON = LT.Text or Color3.fromHex("#f4f5f7")
	local ICON_OFF = LT.Sub or Color3.fromHex("#9298a5")
	local BG_APP = LT.Bg or Color3.fromHex("#000000")
	local BG_OFF = LT.Element or Color3.fromHex("#0a0a0b")
	local BG_HOVER = LT.ElementHover or Color3.fromHex("#111113")
	local BG_PRESS = Color3.fromHex("#26272c")
	local TRACK_OFF = LT.Off or Color3.fromHex("#24262b")
	local BORDER = LT.Border or Color3.fromHex("#9298a5")
	local DANGER = LT.Danger or Color3.fromRGB(214, 112, 104)
	local BTN_RADIUS = 16
	local TI = TweenInfo.new(0.18, Enum.EasingStyle.Quint, Enum.EasingDirection.Out)
	local floatGui = Session.New("ScreenGui")
	floatGui.Name = "NexvyrHub_FloatingButtons"
	floatGui.ResetOnSpawn = false
	floatGui.IgnoreGuiInset = true
	floatGui.DisplayOrder = 1000
	floatGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	floatGui.Enabled = false
	floatGui.Parent = player:WaitForChild("PlayerGui")
	local function tween(obj, props, info)
		TweenService:Create(obj, info or TI, props):Play()
	end

	local function viewport()
		local vp = floatGui.AbsoluteSize
		if vp.X < 10 then
			local cam = workspace.CurrentCamera
			vp = cam and cam.ViewportSize or Vector2.new(800, 600)
		end

		return vp
	end

	local function clampPos(x, y)
		local vp = viewport()
		return math.clamp(x, 0, math.max(0, vp.X - BTN_SIZE)), math.clamp(y, 0, math.max(0, vp.Y - BTN_SIZE))
	end

	local function makeIconKit(holder, paints)
		local function F(x, y, w, h, round, noPaint)
			local f = Session.New("Frame")
			f.BorderSizePixel = 0
			f.BackgroundColor3 = ICON_OFF
			f.Position = UDim2.fromOffset(x, y)
			f.Size = UDim2.fromOffset(w, h)
			if round then
				local c = Session.New("UICorner")
				c.CornerRadius = round == true and UDim.new(1, 0) or UDim.new(0, round)
				c.Parent = f
			end

			f.Parent = holder
			if not noPaint then
				paints[#paints + 1] = { f, "BackgroundColor3" }
			end

			return f
		end

		local function R(x, y, w, h, thick)
			local f = Session.New("Frame")
			f.BorderSizePixel = 0
			f.BackgroundTransparency = 1
			f.Position = UDim2.fromOffset(x, y)
			f.Size = UDim2.fromOffset(w, h)
			local c = Session.New("UICorner")
			c.CornerRadius = UDim.new(1, 0)
			c.Parent = f
			local s = Session.New("UIStroke")
			s.Color = ICON_OFF
			s.Thickness = thick
			s.Parent = f
			f.Parent = holder
			paints[#paints + 1] = { s, "Color" }
			return f
		end

		return F, R
	end

	local Icons = {
		ESP = function(F, R)
			R(0, 6, 30, 18, 2.2)
			F(11, 11, 8, 8, true)
		end,
		AutoShoot = function(F, R)
			R(5, 5, 20, 20, 2)
			F(14, 0, 2, 8)
			F(14, 22, 2, 8)
			F(0, 14, 8, 2)
			F(22, 14, 8, 2)
			F(13.5, 13.5, 3, 3, true)
		end,
		SilentAim = function(F, R)
			R(1, 1, 28, 28, 2)
			R(8, 8, 14, 14, 2)
			F(12.5, 12.5, 5, 5, true)
			local l = F(0, 0, 2.4, 16)
			l.AnchorPoint = Vector2.new(0.5, 0.5)
			l.Position = UDim2.fromOffset(22, 8)
			l.Rotation = 45
		end,
		Invisible = function(F, R)
			F(5, 3, 20, 20, true)
			F(5, 13, 20, 9)
			F(5, 18, 6.6, 6.6, true)
			F(11.7, 18, 6.6, 6.6, true)
			F(18.4, 18, 6.6, 6.6, true)
			local e1 = F(10, 10, 3, 5, true, true)
			local e2 = F(17, 10, 3, 5, true, true)
			e1.BackgroundColor3 = BG_OFF
			e2.BackgroundColor3 = BG_OFF
		end,
		Emote = function(F, R)
			F(10, 1, 10, 10, true)
			F(5, 14, 20, 15, 7)
		end,
	}
	local defs = {
		{
			Name = "ESP",
			Ui = "TogEsp",
			Get = function()
				return espEnabled
			end
		},
		{
			Name = "AutoShoot",
			Ui = "TogAutoShootAgr",
			Get = function()
				return autoShootAgresivoEnabled
			end
		},
		{
			Name = "SilentAim",
			Ui = "TogSilentAimManual",
			Get = function()
				return silentAimManualEnabled
			end
		},
		{
			Name = "Invisible",
			Ui = "TogInvisible",
			Get = function()
				return InvisibilityActive
			end
		},
	}

	local buttons = {}
	local function createButton(def, index, parent)
		local accent = def.OnColor or GREEN
		local onColor = def.OnColor or TEXT_ON
		local offColor = def.OffColor or ICON_OFF
		local INSTANT = TweenInfo.new(0)
		local function fast(t)
			return TweenInfo.new(t, Enum.EasingStyle.Quint, Enum.EasingDirection.Out)
		end

		local root = Session.New("Frame")
		root.Name = def.Name
		root.BackgroundTransparency = 1
		root.BorderSizePixel = 0
		root.AnchorPoint = Vector2.new(0.5, 0.5)
		root.Size = UDim2.fromOffset(BTN_SIZE, BTN_SIZE)
		root.Parent = parent or floatGui
		local scale = Session.New("UIScale")
		scale.Scale = 1
		scale.Parent = root

		local btn = Session.New("TextButton")
		btn.Name = "Body"
		btn.Text = ""
		btn.AutoButtonColor = false
		btn.Active = true
		btn.BorderSizePixel = 0
		btn.BackgroundColor3 = Color3.fromRGB(38, 40, 46)
		btn.BackgroundTransparency = 0.35
		btn.ClipsDescendants = false
		btn.Size = UDim2.fromScale(1, 1)
		btn.ZIndex = 1
		btn.Parent = root
		local corner = Session.New("UICorner")
		corner.CornerRadius = UDim.new(0, BTN_RADIUS)
		corner.Parent = btn
		local stroke = Session.New("UIStroke")
		stroke.Color = Color3.fromRGB(255, 255, 255)
		stroke.Transparency = 0.55
		stroke.Thickness = 1
		stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
		stroke.Parent = btn
		local bodyGrad = Session.New("UIGradient")
		bodyGrad.Rotation = 90
		bodyGrad.Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0),
			NumberSequenceKeypoint.new(1, 0.4),
		})
		bodyGrad.Parent = btn

		local glow = Session.New("Frame")
		glow.Name = "TabBg"
		glow.BorderSizePixel = 0
		glow.BackgroundColor3 = accent
		glow.BackgroundTransparency = 1
		glow.Size = UDim2.fromScale(1, 1)
		glow.ZIndex = 0
		glow.Parent = btn
		local glowCorner = Session.New("UICorner")
		glowCorner.CornerRadius = UDim.new(0, BTN_RADIUS)
		glowCorner.Parent = glow
		local glowGrad = Session.New("UIGradient")
		glowGrad.Rotation = 0
		glowGrad.Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0),
			NumberSequenceKeypoint.new(0.45, 0.35),
			NumberSequenceKeypoint.new(1, 1),
		})
		glowGrad.Parent = glow

		local ring = Session.New("Frame")
		ring.Name = "Ring"
		ring.BackgroundTransparency = 1
		ring.BorderSizePixel = 0
		ring.Size = UDim2.fromScale(1, 1)
		ring.ZIndex = 4
		ring.Parent = btn
		local ringCorner = Session.New("UICorner")
		ringCorner.CornerRadius = UDim.new(0, BTN_RADIUS)
		ringCorner.Parent = ring
		local ringStroke = Session.New("UIStroke")
		ringStroke.Color = accent
		ringStroke.Thickness = 1.2
		ringStroke.Transparency = 1
		ringStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
		ringStroke.Parent = ring
		local ringGrad = Session.New("UIGradient")
		ringGrad.Rotation = 45
		ringGrad.Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0.1),
			NumberSequenceKeypoint.new(0.35, 0.9),
			NumberSequenceKeypoint.new(0.65, 0.92),
			NumberSequenceKeypoint.new(1, 0.1),
		})
		ringGrad.Parent = ringStroke
		local ringTween = TweenService:Create(
			ringGrad,
			TweenInfo.new(7, Enum.EasingStyle.Linear, Enum.EasingDirection.In, -1, false, 0),
			{ Rotation = 405 }
		)

		local holder = Session.New("Frame")
		holder.BackgroundTransparency = 1
		holder.AnchorPoint = Vector2.new(0.5, 0.5)
		holder.Position = UDim2.fromScale(0.5, 0.5)
		holder.Size = UDim2.fromOffset(30, 30)
		holder.ZIndex = 2
		holder.Parent = btn
		local paints = {}
		local F, R = makeIconKit(holder, paints)
		Icons[def.Name](F, R)

		local function setPos(x, y)
			root.Position = UDim2.fromOffset(x + BTN_SIZE / 2, y + BTN_SIZE / 2)
		end

		local function getPos()
			return root.Position.X.Offset - BTN_SIZE / 2, root.Position.Y.Offset - BTN_SIZE / 2
		end

		local function homePos()
			local vp = viewport()
			return clampPos(vp.X - BTN_SIZE - 16, vp.Y * 0.28 + (index - 1) * (BTN_SIZE + 10))
		end

		local function goHome()
			setPos(homePos())
		end

		goHome()
		local isOn = nil
		local hovering = false
		local pressed = false
		local function applyState(info)
			local on = isOn == true
			tween(btn, { BackgroundTransparency = hovering and 0.25 or 0.35 }, info)
			tween(stroke, {
				Color = on and accent or Color3.fromRGB(255, 255, 255),
				Transparency = (on or hovering) and 0.4 or 0.55,
			}, info)
			tween(glow, {
				BackgroundTransparency = on and (hovering and 0.82 or 0.86) or (hovering and 0.95 or 1),
			}, info)
			tween(ringStroke, { Transparency = on and 0.35 or 1 }, info)
			local ic = on and onColor or (hovering and TEXT_ON or offColor)
			for _, p in ipairs(paints) do
				tween(p[1], { [p[2]] = ic }, info)
			end
		end

		local function setVisual(on, instant)
			if isOn == on then
				return
			end

			local first = isOn == nil
			isOn = on
			applyState((instant or first) and INSTANT or fast(0.18))
			if on then
				ringTween:Play()
			else
				ringTween:Pause()
			end

			if not instant and not first then
				tween(scale, { Scale = 1.08 }, TweenInfo.new(0.1, Enum.EasingStyle.Quad, Enum.EasingDirection.Out))
				Session.Delay(0.1, function()
					tween(scale, { Scale = 1 }, TweenInfo.new(0.18, Enum.EasingStyle.Back, Enum.EasingDirection.Out))
				end)
			end
		end

		Session.Connect(btn.MouseEnter, function()
			hovering = true
			applyState(fast(0.14))
		end)
		Session.Connect(btn.MouseLeave, function()
			hovering = false
			applyState(fast(0.18))
		end)

		local dragging, moved = false, false
		local dragInput, startMouse, startPos
		Session.Connect(btn.InputBegan, function(input)
			if input.UserInputType ~= Enum.UserInputType.MouseButton1 and input.UserInputType ~= Enum.UserInputType.Touch then
				return
			end

			dragging, moved = true, false
			pressed = true
			dragInput = input
			startMouse = Vector2.new(input.Position.X, input.Position.Y)
			startPos = Vector2.new(getPos())
			tween(scale, { Scale = 0.94 }, TweenInfo.new(0.06, Enum.EasingStyle.Quint, Enum.EasingDirection.Out))
			applyState(fast(0.12))
		end)

		Session.Connect(UserInputService.InputChanged, function(input)
			if not dragging then
				return
			end

			if input ~= dragInput and input.UserInputType ~= Enum.UserInputType.MouseMovement then
				return
			end

			local delta = Vector2.new(input.Position.X, input.Position.Y) - startMouse
			if not moved and delta.Magnitude > 7 then
				moved = true
				tween(scale, { Scale = 1.08 }, TweenInfo.new(0.12))
			end

			if moved then
				setPos(clampPos(startPos.X + delta.X, startPos.Y + delta.Y))
			end
		end)

		Session.Connect(UserInputService.InputEnded, function(input)
			if not dragging or input ~= dragInput then
				return
			end

			dragging = false
			pressed = false
			tween(scale, { Scale = 1 }, TweenInfo.new(0.18, Enum.EasingStyle.Back, Enum.EasingDirection.Out))
			if not moved then
				btn.BackgroundTransparency = 0.15
				applyState(fast(0.22))
				if def.OnClick then
					def.OnClick()
				else
					local newState = not def.Get()
					local el = UIElements[def.Ui]
					if el then
						pcall(function()
							el:Set(newState)
						end)
					end
				end

				setVisual(def.Get() == true)
			else
				applyState(fast(0.18))
			end
		end)

		return {
			Sync = function()
				setVisual(def.Get() == true)
			end,
			Reclamp = function()
				setPos(clampPos(getPos()))
			end,
			Home = goHome,
			SetVisible = function(v)
				root.Visible = v
			end,
		}
	end

	for i, def in ipairs(defs) do
		buttons[#buttons + 1] = createButton(def, i)
	end

	local emoteGui = Session.New("ScreenGui")
	emoteGui.Name = "NexvyrHub_EmoteButton"
	emoteGui.ResetOnSpawn = false
	emoteGui.IgnoreGuiInset = true
	emoteGui.DisplayOrder = 1000
	emoteGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	emoteGui.Enabled = false
	emoteGui.Parent = player:WaitForChild("PlayerGui")
	local emoteButton = createButton({
		Name = "Emote",
		Get = function()
			return emoteSpamEnabled
		end,
		OnClick = function()
			setEmoteSpam(not emoteSpamEnabled)
		end,
		OnColor = DANGER,
	}, 5, emoteGui)
	Session.Connect(floatGui:GetPropertyChangedSignal("AbsoluteSize"), function()
		for _, b in ipairs(buttons) do
			b.Reclamp()
		end

		emoteButton.Reclamp()
	end)

	Session.Spawn(function()
		while Session.Active and not Session.Closing do
			task.wait(0.2)
			if floatGui.Enabled then
				for _, b in ipairs(buttons) do
					b.Sync()
				end
			end

			if emoteGui.Enabled then
				emoteButton.Sync()
			end
		end
	end)

	Tabs.Botones:Section({ Title = "Floating buttons", Icon = "gamepad-2" })
	UIElements.TogFloatButtons = Persist.Control(Tabs.Botones, "Toggle", "TogFloatButtons", {
		Title = "Show floating buttons",
		Value = false,
		Callback = function(v)
			floatGui.Enabled = v
			if v then
				for _, b in ipairs(buttons) do
					b.Sync()
				end
			end
		end
	}, function()
		return floatGui.Enabled
	end)

	local floatLabels = {
		ESP = "ESP",
		AutoShoot = "Auto Shoot",
		SilentAim = "Silent Aim",
		Invisible = "Invisible"
	}

	local floatSelected = { "Todos" }
	local function normalizeFloatSelection(list)
		local result = {}
		if type(list) == "string" then
			result[1] = list
		elseif type(list) == "table" then
			for _, entry in ipairs(list) do
				if type(entry) == "string" then
					result[#result + 1] = entry
				elseif type(entry) == "table" and type(entry.Title) == "string" then
					result[#result + 1] = entry.Title
				end
			end
		end

		return result
	end

	local function applyFloatSelection(list)
		local normalized = normalizeFloatSelection(list)
		floatSelected = normalized
		Persist.MarkDirty()
		local set = {}
		for _, name in ipairs(normalized) do
			set[name] = true
		end

		local all = set["Todos"] == true
		for i, def in ipairs(defs) do
			local label = floatLabels[def.Name]
			if buttons[i] then
				buttons[i].SetVisible(all or set[label] == true)
			end
		end
	end

	UIElements.DropFloatButtons = Tabs.Botones:Dropdown({
		Title = "Buttons to show",
		Values = { "Todos", "ESP", "Auto Shoot", "Silent Aim", "Invisible" },
		Value = { "Todos" },
		Multi = true,
		AllowNone = true,
		Callback = function(Value)
			applyFloatSelection(Value)
		end
	})

	Tabs.Botones:Button({
		Title = "Reset positions",
		Icon = "refresh-cw",
		Variant = "Secondary",
		Callback = function()
			for _, b in ipairs(buttons) do
				b.Home()
			end

			emoteButton.Home()
		end
	})

	Tabs.Botones:Section({ Title = "Emote spam", Icon = "smile" })
	UIElements.TogEmoteSpam = Persist.Control(Tabs.Botones, "Toggle", "TogEmoteSpam", {
		Title = "Emote spam (floating button)",
		Value = false,
		Callback = function(v)
			emoteGui.Enabled = v
			if v then
				emoteButton.Sync()
			else
				setEmoteSpam(false)
			end
		end
	}, function()
		return emoteGui.Enabled
	end)

	local emoteDropdown = Tabs.Botones:Dropdown({
		Title = "My equipped emotes",
		Values = { "Ninguno" },
		Value = "Ninguno",
		Callback = function(Value)
			if Value ~= "Ninguno" then
				emoteSpamSelected = { Kind = "equipped", Name = Value }
				Persist.MarkDirty()
			end
		end
	})

	local function refrescarEmotes()
		local list = listarEmotes()
		if #list == 0 then
			list = { "Ninguno" }
		end

		pcall(function()
			emoteDropdown:Refresh(list)
		end)

		if list[1] ~= "Ninguno" and not emoteSpamSelected then
			emoteSpamSelected = { Kind = "equipped", Name = list[1] }
			Persist.MarkDirty()
		end
	end

	Tabs.Botones:Button({
		Title = "Refresh emotes",
		Icon = "refresh-cw",
		Variant = "Secondary",
		Callback = refrescarEmotes
	})

	Session.Spawn(function()
		task.wait(1.5)
		refrescarEmotes()
	end)

	persist("DropFloatButtons", function()
		return floatSelected
	end, function(v)
		applyFloatSelection(v)
		if UIElements.DropFloatButtons then
			UIElements.DropFloatButtons:Select(normalizeFloatSelection(v))
		end
	end)

	persist("EmoteSelected", function()
		return emoteSpamSelected and emoteSpamSelected.Name or nil
	end, function(v)
		if type(v) == "string" and v ~= "" and v ~= "Ninguno" then
			emoteSpamSelected = { Kind = "equipped", Name = v }
			Persist.MarkDirty()
			Session.Spawn(function()
				task.wait(1.4)
				pcall(function()
					emoteDropdown:Select(v)
				end)
			end)
		end
	end)
end

task.wait()


local nexvyrSetServerUsers

do
	local Stats = game:GetService("Stats")
	local WORKER_URL = "https://usuarios-activos.theluxzgod.workers.dev"
	local REFRESH_SECONDS = 360
	local PING_REFRESH_SECONDS = 30
	local ACTIVE_COLOR = "#30ff6a"
	local SERVER_COLOR = "#4cc9f0"
	local levels = {
		{ Max = 80, Color = "#30ff6a" },
		{ Max = 150, Color = "#ffd23f" },
		{ Max = 250, Color = "#ff9f1c" },
		{ Max = math.huge, Color = "#ff3b3b" },
	}
	local pingTag
	local activeTag
	local serverTag
	local currentLevel = 1
	local pingText = "-- ms"
	local lastActive
	local serverCount = 1

	local function fetchActive()
		local url = WORKER_URL .. "/ping?id=" .. tostring(player.UserId)
		local body = httpGet(url)
		if not body then
			return nil
		end

		local okDecode, data = pcall(function()
			return HttpService:JSONDecode(body)
		end)

		if okDecode and type(data) == "table" and type(data.active) == "number" then
			return math.floor(data.active)
		end

		return nil
	end

	local function formatCount(n)
		local s = tostring(n)
		local formatted = s:reverse():gsub("(%d%d%d)", "%1,"):reverse()
		return (formatted:gsub("^,", ""))
	end

	local function readPing()
		local value
		pcall(function()
			local network = Stats:FindFirstChild("Network")
			local items = network and network:FindFirstChild("ServerStatsItem")
			local item = items and items:FindFirstChild("Data Ping")
			if item then
				value = item:GetValue()
			end
		end)

		if type(value) ~= "number" then
			pcall(function()
				value = player:GetNetworkPing() * 1000
			end)
		end

		if type(value) ~= "number" then
			return nil
		end

		return math.max(0, math.floor(value + 0.5))
	end

	local function levelFor(ms)
		for index, level in ipairs(levels) do
			if ms <= level.Max then
				return index
			end
		end

		return #levels
	end

	local function destroyTag(tag)
		if tag then
			pcall(function()
				tag:Destroy()
			end)
		end
	end

	local function makeTag(title, color, icon)
		local okTag, tag = pcall(function()
			return Window:Tag({ Title = title, Icon = icon, Color = Color3.fromHex(color) })
		end)

		if okTag then
			return tag
		end

		return nil
	end

	local function setTag(tag, text)
		if tag then
			pcall(function()
				tag:Set(text)
			end)
		end
	end

	local function buildTags()
		destroyTag(pingTag)
		destroyTag(activeTag)
		destroyTag(serverTag)
		pingTag = makeTag(pingText, levels[currentLevel].Color)
		activeTag = makeTag(lastActive and formatCount(lastActive) or "--", ACTIVE_COLOR, "radio")
		serverTag = makeTag(formatCount(serverCount), SERVER_COLOR, "users")
	end

	nexvyrSetServerUsers = function(count)
		if type(count) ~= "number" then
			return
		end

		serverCount = math.max(1, math.floor(count))
		setTag(serverTag, formatCount(serverCount))
	end

	buildTags()

	Session.Spawn(function()
		while Session.Active and not Session.Closing do
			local count = fetchActive()
			if count then
				lastActive = count
			end

			setTag(activeTag, lastActive and formatCount(lastActive) or "--")
			task.wait(REFRESH_SECONDS)
		end
	end)

	Session.Spawn(function()
		while Session.Active and not Session.Closing do
			local ms = readPing()
			if ms then
				local levelIndex = levelFor(ms)
				pingText = tostring(ms) .. " ms"
				if levelIndex ~= currentLevel then
					currentLevel = levelIndex
					local color = Color3.fromHex(levels[currentLevel].Color)
					local updated = pingTag and type(pingTag.SetColor) == "function" and pcall(pingTag.SetColor, pingTag, color)
					if not updated then
						destroyTag(pingTag)
						pingTag = makeTag(pingText, levels[currentLevel].Color)
					end
					setTag(pingTag, pingText)
				else
					setTag(pingTag, pingText)
				end
			end

			task.wait(PING_REFRESH_SECONDS)
		end
	end)
end

do
	local DISCORD_LINK = "https://discord.gg/xw3Rr2W7v"
	local function new(class, props, parent)
		local o = Session.New(class)
		for k, v in pairs(props) do
			o[k] = v
		end

		o.Parent = parent
		return o
	end

	local function formatUseTime(total)
		total = math.max(0, math.floor(total))
		local h = math.floor(total / 3600)
		local m = math.floor( (total % 3600) / 60)
		local s = total % 60
		return string.format("%dh %02dm %02ds", h, m, s)
	end

	local executorName = "Desconocido"
	pcall(function()
		local identify = identifyexecutor or getexecutorname
		if identify then
			local name, version = identify()
			if name then
				executorName = tostring(name) .. (version and (" " .. tostring(version)) or "")
			end
		end
	end)

	local LTheme = type(Library.Theme) == "table" and Library.Theme or {}
	local LFonts = type(Library.Fonts) == "table" and Library.Fonts or {}
	local cuerpo = Tabs.Inicio:_body()
	local orden = Tabs.Inicio:_count() + 1
	Tabs.Inicio:_reserve(orden)
	local card = new("Frame", {
		Name = "NexvyrPerfil",
		Size = UDim2.new(1, 0, 0, 88),
		BackgroundColor3 = LTheme.Element or Color3.fromRGB(10, 10, 11),
		BackgroundTransparency = 0.3,
		BorderSizePixel = 0,
		LayoutOrder = orden,
	}, cuerpo)
	new("UICorner", { CornerRadius = UDim.new(0, 12) }, card)
	new("UIStroke", { Color = LTheme.Border or Color3.fromHex("#9298a5"), Transparency = 0.84, Thickness = 1 }, card)
	local avatar = new("ImageLabel", {
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.new(0, 14, 0.5, 0),
		Size = UDim2.fromOffset(64, 64),
		BackgroundColor3 = LTheme.Panel or Color3.fromRGB(20, 20, 24),
		BorderSizePixel = 0,
		Image = "rbxthumb://type=AvatarHeadShot&id=" .. player.UserId .. "&w=150&h=150",
		ScaleType = Enum.ScaleType.Crop,
	}, card)
	new("UICorner", { CornerRadius = UDim.new(1, 0) }, avatar)
	new("UIStroke", { Color = LTheme.Text or Color3.new(1, 1, 1), Transparency = 0.7, Thickness = 2 }, avatar)
	new("TextLabel", {
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0, 92, 0.5, 1),
		Size = UDim2.new(1, -106, 0, 26),
		BackgroundTransparency = 1,
		Font = LFonts.Bold or Enum.Font.GothamBold,
		Text = player.DisplayName,
		TextColor3 = LTheme.Text or Color3.new(1, 1, 1),
		TextSize = 18,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
	}, card)
	new("TextLabel", {
		AnchorPoint = Vector2.new(0, 0),
		Position = UDim2.new(0, 92, 0.5, 3),
		Size = UDim2.new(1, -106, 0, 22),
		BackgroundTransparency = 1,
		Font = LFonts.Body or Enum.Font.Gotham,
		Text = "@" .. player.Name,
		TextColor3 = LTheme.Sub or Color3.fromRGB(146, 152, 165),
		TextSize = 14,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
	}, card)

	local timePara = Tabs.Inicio:Paragraph({
		Title = "Time using script",
		Desc = formatUseTime(Persist.Total()),
		Icon = "clock",
	})
	Tabs.Inicio:Paragraph({ Title = "Executor", Desc = executorName, Icon = "settings", })
	Session.Spawn(function()
		while Session.Active and not Session.Closing do
			task.wait(1)
			pcall(function()
				timePara:SetDesc(formatUseTime(Persist.Total()))
			end)
		end
	end)

	Tabs.Inicio:Section({ Title = "Discord", Icon = "message-circle" })
	Tabs.Inicio:Discord({ Title = "Join the Discord", Link = DISCORD_LINK })
end


Tabs.Aim:Section({ Title = "Autoshoot", Icon = "target" })

UIElements.TogAutoShoot = Persist.Control(Tabs.Aim, "Toggle", "TogAutoShoot", {
	Title = "Autoshoot (Normal)",
	Callback = function(Value)
		autoShootEnabled = Value
		if not Value and not autoShootEnabled and not autoShootAgresivoEnabled and nexvyrSetAimTarget then
			nexvyrSetAimTarget("Auto", nil)
		end

		if nexvyrUpdateTargetFeatures then
			nexvyrUpdateTargetFeatures()
		end
	end
}, function()
	return autoShootEnabled
end)

UIElements.TogAutoShootAgr = Persist.Control(Tabs.Aim, "Toggle", "TogAutoShootAgr", {
	Title = "Autoshoot (agresivo)",
	Callback = function(Value)
		autoShootAgresivoEnabled = Value
		if not Value and not autoShootEnabled and not autoShootAgresivoEnabled and nexvyrSetAimTarget then
			nexvyrSetAimTarget("Auto", nil)
		end

		if nexvyrUpdateTargetFeatures then
			nexvyrUpdateTargetFeatures()
		end
	end
}, function()
	return autoShootAgresivoEnabled
end)

UIElements.DropAutoShootPart = Persist.Control(Tabs.Aim, "Dropdown", "DropAutoShootPart", {
	Title = "Target: Body part",
	Values = { "Head", "Torso", "Full Body" },
	Value = "Head",
	Callback = function(Value)
		autoShootTargetPart = Value
	end
}, function()
	return autoShootTargetPart
end, function(v)
	autoShootTargetPart = v
end)

UIElements.TogEquipGun = Persist.Control(Tabs.Aim, "Toggle", "TogEquipGun", {
	Title = "Equip gun",
	Value = false,
	Callback = function(Value)
		equipGunEnabled = Value
		if nexvyrUpdateTargetFeatures then
			nexvyrUpdateTargetFeatures()
		end
	end
}, function()
	return equipGunEnabled
end)

do
	local nexvyrEquipWorkerRunning = false
	nexvyrStartEquipWorker = function()
		if nexvyrEquipWorkerRunning or not equipGunEnabled then
			return
		end

		nexvyrEquipWorkerRunning = true
		Session.Spawn(function()
			local gunRayParams = RaycastParams.new()
			gunRayParams.FilterType = Enum.RaycastFilterType.Exclude
			while equipGunEnabled do
				task.wait(0.1)
				if not equipGunEnabled then
					break
				end

				if not IsInMatchStrict() then
					continue
				end

				local char = player.Character
				local hum = char and char:FindFirstChildOfClass("Humanoid")
				if not char or not hum then
					continue
				end

				if hum.Health <= 0 then
					continue
				end

				local hrp = char:FindFirstChild("HumanoidRootPart")
				local head = char:FindFirstChild("Head")
				if not hrp then
					continue
				end

				local originPos = head and head.Position or hrp.Position
				local hayEnemigoVisible = false
				for _, p in ipairs(Session.Players()) do
					if p ~= player and esEnemigoValido(p) then
						local pChar = p.Character
						if pChar then
							local targetPart = pChar:FindFirstChild("Head") or pChar:FindFirstChild("UpperTorso") or pChar:FindFirstChild("Torso") or pChar:FindFirstChild("HumanoidRootPart")
							if targetPart and targetPart:IsA("BasePart") then
								gunRayParams.FilterDescendantsInstances = { char, pChar }
								local result = workspace:Raycast(originPos, targetPart.Position - originPos, gunRayParams)
								if not result and IsInMatchStrict() then
									hayEnemigoVisible = true
									break
								end
							end
						end
					end
				end

				if not hayEnemigoVisible then
					continue
				end

				local pistola = obtenerPistola()
				if not pistola then
					continue
				end

				char = player.Character
				hum = char and char:FindFirstChildOfClass("Humanoid")
				if not char or not hum then
					continue
				end

				pistola = obtenerPistola()
				if not pistola then
					continue
				end

				if pistola.Parent ~= char then
					pcall(function()
						hum:EquipTool(pistola)
					end)
				end

				task.wait(0.35)
				if not equipGunEnabled then
					break
				end

				char = player.Character
				hum = char and char:FindFirstChildOfClass("Humanoid")
				if char and hum then
					pcall(function()
						hum:UnequipTools()
					end)
				end

				task.wait(1.9)
			end

			nexvyrEquipWorkerRunning = false
		end)
	end
end

Tabs.Aim:Section({ Title = "Silent Aim", Icon = "radar" })

UIElements.TogSilentAimManual = Persist.Control(Tabs.Aim, "Toggle", "TogSilentAimManual", {
	Title = "Silent Aim",
	Callback = function(Value)
		silentAimManualEnabled = Value
		if not Value and nexvyrSetAimTarget then
			nexvyrSetAimTarget("Silent", nil)
		end

		if nexvyrUpdateTargetFeatures then
			nexvyrUpdateTargetFeatures()
		end
	end
}, function()
	return silentAimManualEnabled
end)

UIElements.DropSilentAimPart = Persist.Control(Tabs.Aim, "Dropdown", "DropSilentAimPart", {
	Title = "Target: Body part",
	Values = { "Head", "Torso", "Full Body" },
	Value = "Head",
	Callback = function(Value)
		silentAimTargetPart = Value
	end
}, function()
	return silentAimTargetPart
end, function(v)
	silentAimTargetPart = v
end)

Tabs.Aim:Section({ Title = "Silent Aim + FOV", Icon = "target" })

UIElements.TogMostrarFov = Persist.Control(Tabs.Aim, "Toggle", "TogMostrarFov", {
	Title = "Show FOV",
	Callback = function(Value)
		FovCfg.mostrar = Value == true
		FovCfg.refrescar()
	end
}, function()
	return FovCfg.mostrar
end)

UIElements.TogNoMostrarFov = Persist.Control(Tabs.Aim, "Toggle", "TogNoMostrarFov", {
	Title = "Hide FOV",
	Callback = function(Value)
		FovCfg.ocultar = Value == true
		FovCfg.refrescar()
	end
}, function()
	return FovCfg.ocultar
end)

UIElements.SliFovRadio = Persist.Control(Tabs.Aim, "Slider", "SliFovRadio", {
	Title = "FOV size",
	Step = 1,
	Value = { Min = 50, Max = 800, Default = 300 },
	Callback = function(v)
		FovCfg.radio = math.clamp(tonumber(v) or 300, 50, 800)
		FovCfg.refrescar()
	end
}, function()
	return FovCfg.radio
end)

UIElements.DropFovForma = Persist.Control(Tabs.Aim, "Dropdown", "DropFovForma", {
	Title = "FOV shape",
	Values = { "Circle", "Star", "Heart", "Ghost", "Skull" },
	Value = "Circle",
	Callback = function(Value)
		FovCfg.forma = Value
		FovCfg.refrescar()
	end
}, function()
	return FovCfg.forma
end, function(v)
	FovCfg.forma = v
end)

UIElements.ColFov = Persist.Control(Tabs.Aim, "Color", "ColFov", {
	Title = "FOV color",
	Default = Color3.fromRGB(255, 255, 255),
	Callback = function(c)
		FovCfg.color = c
		FovCfg.refrescar()
	end
}, function()
	return FovCfg.color
end, function(c)
	FovCfg.color = c
end)

do
	local fovGui = Session.New("ScreenGui")
	fovGui.Name = "NexvyrFovOverlay"
	fovGui.ResetOnSpawn = false
	fovGui.IgnoreGuiInset = true
	fovGui.DisplayOrder = 998
	fovGui.Enabled = false
	fovGui.Parent = player:WaitForChild("PlayerGui")

	local raizFov = Session.New("Frame", fovGui)
	raizFov.Name = "FovRaiz"
	raizFov.AnchorPoint = Vector2.new(0.5, 0.5)
	raizFov.Position = UDim2.fromScale(0.5, 0.5)
	raizFov.Size = UDim2.fromOffset(0, 0)
	raizFov.BackgroundTransparency = 1
	raizFov.BorderSizePixel = 0
	raizFov.ZIndex = 10

	local segmentosFov = {}

	local function limpiarFov()
		for i = #segmentosFov, 1, -1 do
			segmentosFov[i]:Destroy()
			segmentosFov[i] = nil
		end
	end

	local function segmentoFov(a, b)
		local dx, dy = b.X - a.X, b.Y - a.Y
		local f = Instance.new("Frame")
		f.AnchorPoint = Vector2.new(0.5, 0.5)
		f.BorderSizePixel = 0
		f.BackgroundColor3 = FovCfg.color
		f.Size = UDim2.fromOffset(math.sqrt(dx * dx + dy * dy) + 1, 2)
		f.Position = UDim2.fromOffset((a.X + b.X) / 2, (a.Y + b.Y) / 2)
		f.Rotation = math.deg(math.atan2(dy, dx))
		f.ZIndex = 10
		f.Parent = raizFov
		segmentosFov[#segmentosFov + 1] = f
	end

	local function poligonoFov(pts, cerrado)
		local ultimo = cerrado and #pts or #pts - 1
		for i = 1, ultimo do
			segmentoFov(pts[i], pts[i % #pts + 1])
		end
	end

	local function formasFov(R)
		local lista = {}
		if FovCfg.forma == "Star" then
			local pts = {}
			for i = 0, 9 do
				local ang = -math.pi / 2 + i * math.pi / 5
				local r = i % 2 == 0 and R or R * 0.45
				pts[#pts + 1] = Vector2.new(math.cos(ang) * r, math.sin(ang) * r)
			end
			lista[1] = { pts = pts, cerrado = true }
		elseif FovCfg.forma == "Heart" then
			local k = R / 16
			local pts = {}
			for i = 0, 63 do
				local t = i * math.pi * 2 / 64
				local x = 16 * math.sin(t) ^ 3
				local y = 13 * math.cos(t) - 5 * math.cos(2 * t) - 2 * math.cos(3 * t) - math.cos(4 * t)
				pts[#pts + 1] = Vector2.new(x * k, (-y - 2.5) * k)
			end
			lista[1] = { pts = pts, cerrado = true }
		elseif FovCfg.forma == "Ghost" then
			local k = R / 18
			local pts = {}
			for i = 0, 24 do
				local a = math.pi - math.pi * i / 24
				pts[#pts + 1] = Vector2.new(18 * math.cos(a) * k, (-3.5 - 18 * math.sin(a)) * k)
			end
			for _, cx in ipairs({ 13.5, 4.5, -4.5, -13.5 }) do
				for j = 0, 6 do
					local phi = math.pi * j / 6
					pts[#pts + 1] = Vector2.new((cx + 4.5 * math.cos(phi)) * k, (17 + 4.5 * math.sin(phi)) * k)
				end
			end
			lista[1] = { pts = pts, cerrado = true }
		elseif FovCfg.forma == "Skull" then
			local pts = {}
			for i = 0, 16 do
				local a = math.pi - math.pi * i / 16
				pts[#pts + 1] = Vector2.new(0.8 * math.cos(a) * R, (-0.2 - 0.8 * math.sin(a)) * R)
			end
			for _, p in ipairs({ { 0.8, 0.1 }, { 0.6, 0.45 }, { 0.6, 0.85 }, { -0.6, 0.85 }, { -0.6, 0.45 }, { -0.8, 0.1 } }) do
				pts[#pts + 1] = Vector2.new(p[1] * R, p[2] * R)
			end
			lista[1] = { pts = pts, cerrado = true }
			for _, cx in ipairs({ -0.36, 0.36 }) do
				local ojo = {}
				for j = 0, 11 do
					local a = j * math.pi * 2 / 12
					ojo[#ojo + 1] = Vector2.new((cx + 0.22 * math.cos(a)) * R, (-0.1 + 0.22 * math.sin(a)) * R)
				end
				lista[#lista + 1] = { pts = ojo, cerrado = true }
			end
			lista[#lista + 1] = { pts = { Vector2.new(0, 0.12 * R), Vector2.new(-0.1 * R, 0.34 * R), Vector2.new(0.1 * R, 0.34 * R) }, cerrado = true }
			for _, x in ipairs({ -0.3, 0, 0.3 }) do
				lista[#lista + 1] = { pts = { Vector2.new(x * R, 0.6 * R), Vector2.new(x * R, 0.85 * R) }, cerrado = false }
			end
		else
			local pts = {}
			for i = 0, 71 do
				local a = i * math.pi * 2 / 72
				pts[#pts + 1] = Vector2.new(math.cos(a) * R, math.sin(a) * R)
			end
			lista[1] = { pts = pts, cerrado = true }
		end
		return lista
	end

	local function refrescarFov()
		limpiarFov()
		local visible = FovCfg.mostrar == true and FovCfg.ocultar ~= true
		fovGui.Enabled = visible
		if not visible then
			return
		end
		for _, linea in ipairs(formasFov(FovCfg.radio)) do
			poligonoFov(linea.pts, linea.cerrado)
		end
	end
	FovCfg.refrescar = refrescarFov
end


do
	local AT = KnifeSK.at
	local clParamsCuchillo = RaycastParams.new()
	clParamsCuchillo.FilterType = Enum.RaycastFilterType.Exclude
	local KILL_ID = "bb15e94b-1af0-48fe-be2b-b2f9e007565a"

	local function vivo()
		local ch = player.Character
		local hum = ch and ch:FindFirstChildOfClass("Humanoid")
		return ch, (hum ~= nil and hum.Health > 0)
	end

	local function parteZona(modelo)
		if silentAimTargetPart == "Head" then return modelo:FindFirstChild("Head") end
		return modelo:FindFirstChild("UpperTorso") or modelo:FindFirstChild("Torso") or modelo:FindFirstChild("HumanoidRootPart")
	end

	function KnifeSK.esCuch(tool)
		if not (tool and tool:IsA("Tool")) then return false end
		if tool:FindFirstChild("fire") or tool:FindFirstChild("showBeam") then return false end
		return tool:FindFirstChild("Slash") ~= nil or tool:FindFirstChild("SlashStart") ~= nil
	end

	function KnifeSK.apuntando()
		return KnifeSK.on or AT.auto
	end

	function KnifeSK.log(msg) end

	local killRemote
	local ultimoGolpe = 0
	function KnifeSK.matar(pt)
		task.wait(0.1)
		if os.clock() - ultimoGolpe < 0.25 then return end
		if not (pt and pt.Parent) then return end
		local pl = Players:GetPlayerFromCharacter(pt.Parent)
		local hum = pt.Parent:FindFirstChildOfClass("Humanoid")
		if not (pl and pl ~= player and hum and hum.Health > 0) then return end
		if not (killRemote and killRemote.Parent) and KnifeSK.capturado and KnifeSK.capturado.Parent then killRemote = KnifeSK.capturado end
		if not (killRemote and killRemote.Parent) and getgc and debug and debug.getconstants and debug.getupvalues then
			pcall(function()
				for _, f in ipairs(getgc(true)) do
					if type(f) == "function" and not (isexecutorclosure and isexecutorclosure(f)) then
						local okc, consts = pcall(debug.getconstants, f)
						if okc and type(consts) == "table" then
							local tiene = false
							for _, c in pairs(consts) do if c == KILL_ID then tiene = true break end end
							if tiene then
								local oku, ups = pcall(debug.getupvalues, f)
								if oku and type(ups) == "table" then
									for _, u in pairs(ups) do
										if typeof(u) == "Instance" and u:IsA("RemoteEvent") then
											killRemote = u
											KnifeSK.capturado = u
											return
										end
									end
								end
							end
						end
					end
				end
			end)
		end
		if not (killRemote and killRemote.Parent) then
			pcall(function()
				local net = require(ReplicatedStorage:WaitForChild("Packages"):WaitForChild("Net"))
				killRemote = net:RemoteEvent("KnifeKill")
			end)
		end
		if not killRemote then return end
		ultimoGolpe = os.clock()
		pcall(function() killRemote:FireServer(KILL_ID, pl, pt.Position) end)
	end

	function KnifeSK.pick(libre)
		local ahora = os.clock()
		if not libre and ahora - KnifeSK.t < 0.05 then return KnifeSK.cache end
		if not libre then KnifeSK.t = ahora KnifeSK.cache = nil end
		local ch, ok = vivo()
		local cam = workspace.CurrentCamera
		if not (ok and cam) then return nil end
		local raiz = ch:FindFirstChild("HumanoidRootPart")
		if not raiz then return nil end
		local mejorVisible, dv, mejorAny, da = nil, math.huge, nil, math.huge
		for _, pl in ipairs(Players:GetPlayers()) do
			if pl ~= player and esEnemigoValido(pl) then
				local m = pl.Character
				local hum = m and m:FindFirstChildOfClass("Humanoid")
				local parte = m and parteZona(m)
				if hum and hum.Health > 0 and parte then
					local d = (parte.Position - raiz.Position).Magnitude
					if d < da then mejorAny, da = parte, d end
					if d < dv then
						clParamsCuchillo.FilterDescendantsInstances = { ch, m }
						if not workspace:Raycast(cam.CFrame.Position, parte.Position - cam.CFrame.Position, clParamsCuchillo) then
							mejorVisible, dv = parte, d
						end
					end
				end
			end
		end
		if libre then return mejorVisible or mejorAny end
		if KnifeSK.wall then KnifeSK.cache = mejorVisible else KnifeSK.cache = mejorVisible or mejorAny end
		return KnifeSK.cache
	end

	local function carpetaCuchillo()
		local ch = player.Character
		if not ch then return nil end
		return ch:FindFirstChild("KnifePartsFolder")
	end
	local function guardarPlantilla(f)
		if not f then return end
		local ok, c = pcall(function() return f:Clone() end)
		if not ok or not c then return end
		for _, d in ipairs(c:GetDescendants()) do
			if d:IsA("Script") or d:IsA("LocalScript") or d:IsA("ModuleScript") or d:IsA("BindableEvent") or d:IsA("RemoteEvent") or d:IsA("RemoteFunction") or d:IsA("Animation") or d:IsA("Sound") or d:IsA("ParticleEmitter") or d:IsA("Trail") or d:IsA("Beam")
				or d:IsA("JointInstance") or d:IsA("WeldConstraint") or d:IsA("Constraint") or d:IsA("BodyMover") or d:IsA("ForceField") then
				pcall(function() d:Destroy() end)
			end
		end
		AT.plantilla = c
	end
	local activos = {}
	local lazoVisual
	local function origenActual()
		local ch = player.Character
		local tool = ch and ch:FindFirstChildOfClass("Tool")
		local h = tool and tool:FindFirstChild("Handle")
		local r = ch and ch:FindFirstChild("HumanoidRootPart")
		return (h and h.Position) or (r and r.Position)
	end
	local function iniciarLazo()
		if lazoVisual then return end
		lazoVisual = Session.Connect(RunService.Heartbeat, function(dt)
			local ahora = os.clock()
			for i = #activos, 1, -1 do
				local k = activos[i]
				local m, pt = k.m, k.pt
				local fin = not m.Parent or (pt and not pt.Parent) or ahora - k.t0 > 12
				if not fin then
					local meta = k.punto
					if not meta then
						local hrp = pt.Parent:FindFirstChild("HumanoidRootPart")
						meta = hrp and hrp.Position or pt.Position
					end
					local falta = meta - k.pos
					local paso = 140 * dt
					if falta.Magnitude <= paso then
						fin = true
					else
						k.pos = k.pos + falta.Unit * paso
						k.giro = k.giro + dt * 25
						m:PivotTo(CFrame.lookAt(k.pos, k.pos + falta.Unit) * CFrame.Angles(0, 0, k.giro))
					end
				end
				if fin then
					pcall(function() m:Destroy() end)
					table.remove(activos, i)
				end
			end
			if #activos == 0 and lazoVisual then lazoVisual:Disconnect() lazoVisual = nil end
		end)
	end
	local function volarVisual(pt, espera, punto)
		if espera > 0 then task.wait(espera) end
		if not AT.plantilla then return end
		if not punto and not (pt and pt.Parent) then return end
		if #activos >= 100 then return end
		local origen = origenActual()
		if not origen then return end
		local clon = AT.plantilla:Clone()
		local m = Instance.new("Model")
		local raiz
		for _, d in ipairs(clon:GetDescendants()) do
			if d:IsA("BasePart") then
				d.Anchored = true
				d.CanCollide = false
				d.CanQuery = false
				d.CanTouch = false
				if not raiz and (d.Name == "Center" or d.Name == "Root") then raiz = d end
			end
		end
		if not raiz then raiz = clon:FindFirstChildWhichIsA("BasePart", true) end
		if not raiz then clon:Destroy() m:Destroy() return end
		clon.Parent = m
		m.PrimaryPart = raiz
		m.Parent = workspace
		activos[#activos + 1] = { m = m, pt = pt, punto = punto, pos = origen, giro = 0, t0 = os.clock() }
		iniciarLazo()
	end
	function AT.rafagaVisual(pt, cuantos, punto)
		task.spawn(function()
			local limite = os.clock() + 0.6
			local f = carpetaCuchillo()
			while not f and os.clock() < limite do task.wait(0.03) f = carpetaCuchillo() end
			if f then guardarPlantilla(f) end
			if not AT.plantilla then
				local ch0 = player.Character
				local t0 = ch0 and ch0:FindFirstChildOfClass("Tool")
				if t0 and KnifeSK.esCuch(t0) then guardarPlantilla(t0) end
			end
			local n = math.min(100, math.floor(cuantos))
			local sep = math.min(0.08, 2 / math.max(1, n))
			for i = 1, n - 1 do
				task.spawn(volarVisual, pt, sep * i, punto)
			end
		end)
	end
	local function lanzarRafaga()
		if AT.ocupado then return end
		local ch = player.Character
		local hum = ch and ch:FindFirstChildOfClass("Humanoid")
		local tool = ch and ch:FindFirstChildOfClass("Tool")
		if not (hum and hum.Health > 0 and tool and KnifeSK.esCuch(tool)) then return end
		if not firesignal then return end
		local pt = KnifeSK.pick()
		if not (pt and pt.Parent) then return end
		AT.ocupado = true
		task.spawn(function()
			local cam = workspace.CurrentCamera
			local v = cam and cam.ViewportSize or Vector2.new(800, 400)
			AT.auto = true
			local marca = os.clock()
			AT.autoT = marca
			task.delay(1.2, function() if AT.autoT == marca then AT.auto = false end end)
			pcall(firesignal, game:GetService("UserInputService").TouchTapInWorld, Vector2.new(v.X * 0.5, v.Y * 0.5), false)
			task.wait(0.5)
			AT.ocupado = false
		end)
	end
	Session.Connect(RunService.Heartbeat, function()
		if not AT.on then return end
		if os.clock() - AT.ultimo < AT.cada then return end
		AT.ultimo = os.clock()
		pcall(lanzarRafaga)
	end)

	Tabs.AimKnife:Section({ Title = "Silent Aim with knife", Icon = "sword" })
	UIElements.TogSilentCuchillo = Persist.Control(Tabs.AimKnife, "Toggle", "TogSilentCuchillo", {
		Title = "Silent Aim with knife",
		Value = false,
		Callback = function(Value)
			KnifeSK.on = Value == true
			KnifeSK.cache, KnifeSK.t = nil, 0
			if nexvyrRefreshTargetMonitor then nexvyrRefreshTargetMonitor() end
		end
	}, function()
		return KnifeSK.on
	end)
	UIElements.TogCuchilloTp = Persist.Control(Tabs.AimKnife, "Toggle", "TogCuchilloTp", {
		Title = "Knife direct to enemy",
		Value = true,
		Callback = function(Value) KnifeSK.tp = Value == true end
	}, function()
		return KnifeSK.tp
	end)
	UIElements.TogWallCuchillo = Persist.Control(Tabs.AimKnife, "Toggle", "TogWallCuchillo", {
		Title = "Wall check",
		Value = true,
		Callback = function(Value) KnifeSK.wall = Value == true KnifeSK.cache, KnifeSK.t = nil, 0 end
	}, function()
		return KnifeSK.wall
	end)

	Tabs.AimKnife:Section({ Title = "Auto throw", Icon = "sword" })
	UIElements.TogRafagaVisual = Persist.Control(Tabs.AimKnife, "Toggle", "TogRafagaVisual", {
		Title = "Visual burst when throwing manually",
		Value = true,
		Callback = function(Value)
			AT.visual = Value == true
			if nexvyrRefreshTargetMonitor then nexvyrRefreshTargetMonitor() end
		end
	}, function()
		return AT.visual
	end)
	UIElements.TogAutoLanzar = Persist.Control(Tabs.AimKnife, "Toggle", "TogAutoLanzar", {
		Title = "Auto throw knife",
		Value = false,
		Callback = function(Value)
			AT.on = Value == true
			AT.ultimo = 0
			if nexvyrRefreshTargetMonitor then nexvyrRefreshTargetMonitor() end
			KnifeSK.cache, KnifeSK.t = nil, 0
		end
	}, function()
		return AT.on
	end)
	UIElements.DropModoAuto = Persist.Control(Tabs.AimKnife, "Dropdown", "DropModoAuto", {
		Title = "Auto throw mode (Normal / Burst)",
		Values = { "Normal", "Burst" },
		Value = "Normal",
		Callback = function(Value)
			if type(Value) == "table" then Value = Value[1] end
			AT.modoRafaga = (Value == "Burst")
		end
	}, function()
		return AT.modoRafaga and "Burst" or "Normal"
	end)
	UIElements.SliRafaga = Persist.Control(Tabs.AimKnife, "Slider", "SliRafaga", {
		Title = "Burst knives (max 100, visual on your screen)",
		Step = 1,
		Value = { Min = 1, Max = 100, Default = 3 },
		Callback = function(v) AT.rafaga = tonumber(v) or 3 end
	}, function()
		return AT.rafaga
	end)
	UIElements.SliCadaRafaga = Persist.Control(Tabs.AimKnife, "Slider", "SliCadaRafaga", {
		Title = "Seconds between bursts",
		Step = 0.1,
		Value = { Min = 0.3, Max = 5, Default = 1.2 },
		Callback = function(v) AT.cada = tonumber(v) or 1.2 end
	}, function()
		return AT.cada
	end)
end


do
	getgenv().NexvyrTargetPart = nil
	local oldNexvyrHook = getgenv().__NexvyrDeferredNamecall
	if oldNexvyrHook then
		oldNexvyrHook.Enabled = false
	end

	local nexvyrMouse = player:GetMouse()
	local nexvyrAimTargets = { Auto = nil, Silent = nil }
	local priorNexvyrAimCleanup = getgenv().__NexvyrDmvsAimCleanup
	if type(priorNexvyrAimCleanup) == "function" then
		pcall(priorNexvyrAimCleanup)
	end
	getgenv().__NexvyrDmvsAimCleanup = nil

	local nexvyrHooks = { Enabled = false, Installed = false, Patches = {} }
	local nexvyrIsMadium = false
	do
		local identify = type(getexecutorname) == "function" and getexecutorname or identifyexecutor
		if type(identify) == "function" then
			local ok, name = pcall(identify)
			nexvyrIsMadium = ok and tostring(name):lower():find("madium", 1, true) ~= nil or false
		end
	end

	local nexvyrDirectCalls = {}
	pcall(function()
		nexvyrDirectCalls.Raycast = workspace.Raycast
	end)
	pcall(function()
		nexvyrDirectCalls.FindPartOnRay = workspace.FindPartOnRay
	end)
	pcall(function()
		nexvyrDirectCalls.FindPartOnRayWithIgnoreList = workspace.FindPartOnRayWithIgnoreList
	end)
	pcall(function()
		nexvyrDirectCalls.FindPartOnRayWithWhitelist = workspace.FindPartOnRayWithWhitelist
	end)

	local function nexvyrAimActive()
		return autoShootEnabled or autoShootAgresivoEnabled or silentAimManualEnabled or KnifeSK.apuntando()
	end

	local function nexvyrWantsRedirect()
		return autoShootEnabled or autoShootAgresivoEnabled or silentAimManualEnabled
	end

	local function nexvyrValidTarget(target)
		if typeof(target) ~= "Instance" or not target:IsA("BasePart") or not target.Parent then
			return false
		end

		local character = target:FindFirstAncestorOfClass("Model")
		local hum = character and character:FindFirstChildOfClass("Humanoid")
		if not hum or hum.Health <= 0 then return false end
		local targetPlayer = Players:GetPlayerFromCharacter(character)
		return targetPlayer ~= nil and isEnemy(targetPlayer)
	end

	local function nexvyrSelectedAimTarget()
		if (autoShootEnabled or autoShootAgresivoEnabled) and nexvyrValidTarget(nexvyrAimTargets.Auto) then
			return nexvyrAimTargets.Auto
		end

		if silentAimManualEnabled and nexvyrValidTarget(nexvyrAimTargets.Silent) then
			return nexvyrAimTargets.Silent
		end

		return nil
	end

	nexvyrSetAimTarget = function(source, target)
		if source ~= "Auto" and source ~= "Silent" then
			return
		end

		nexvyrAimTargets[source] = nexvyrValidTarget(target) and target or nil
		getgenv().NexvyrTargetPart = nexvyrSelectedAimTarget()
	end

	local function nexvyrGetAimPoint()
		if not nexvyrHooks.Enabled or not nexvyrWantsRedirect() then
			return nil
		end

		local char = player.Character
		if not char then
			return nil
		end

		local equipped = char:FindFirstChildOfClass("Tool")
		if KnifeSK.on and equipped and KnifeSK.esCuch(equipped) then
			local pt = KnifeSK.pick()
			if pt then return pt.Position, pt end
			return nil
		end
		if not (esPistola(equipped) or (autoShootAgresivoEnabled and equipped and not esCuchillo(equipped))) then
			return nil
		end

		if estaEnLobby() then
			return nil
		end

		local target = nexvyrSelectedAimTarget()
		if not target then
			return nil
		end

		return target.Position, target
	end

	local function nexvyrLikelyWeaponOrigin(origin)
		if typeof(origin) ~= "Vector3" then
			return false
		end

		local currentCamera = workspace.CurrentCamera
		if currentCamera and (origin - currentCamera.CFrame.Position).Magnitude <= 3 then
			return true
		end

		local character = player.Character
		if not character then
			return false
		end

		local tool = character:FindFirstChildOfClass("Tool")
		local handle = tool and tool:FindFirstChild("Handle")
		if handle and handle:IsA("BasePart") and (origin - handle.Position).Magnitude <= 18 then
			return true
		end

		local head = character:FindFirstChild("Head")
		return head and (origin - head.Position).Magnitude <= 8 or false
	end

	local function nexvyrShotOrigin()
		local cam = workspace.CurrentCamera
		local cameraOrigin = cam and cam.CFrame.Position
		local char = player.Character
		local head = char and char:FindFirstChild("Head")
		if cameraOrigin and head and (cameraOrigin - head.Position).Magnitude <= 1.75 then
			return cameraOrigin
		end

		local tool = char and char:FindFirstChildOfClass("Tool")
		local handle = tool and tool:FindFirstChild("Handle")
		if handle and handle:IsA("BasePart") then
			return handle.Position
		end

		if head then
			return head.Position
		end

		return cameraOrigin
	end

	local function nexvyrPatch(mt, key, hook)
		local original = mt[key]
		local wasReadonly = true
		if type(isreadonly) == "function" then
			local okRead, readonly = pcall(isreadonly, mt)
			if okRead and type(readonly) == "boolean" then
				wasReadonly = readonly
			end
		end

		if not pcall(setreadonly, mt, false) then
			return nil
		end

		local okSet = pcall(function()
			mt[key] = hook
		end)
		pcall(setreadonly, mt, wasReadonly)

		if not okSet then
			return nil
		end

		return { Mt = mt, Key = key, Original = original, Hook = hook, WasReadonly = wasReadonly }
	end

	local function nexvyrUnpatch(patch)
		pcall(setreadonly, patch.Mt, false)
		pcall(function()
			if patch.Mt[patch.Key] == patch.Hook then
				patch.Mt[patch.Key] = patch.Original
			end
		end)
		pcall(setreadonly, patch.Mt, patch.WasReadonly)
	end

	local function nexvyrRestoreHooks()
		nexvyrHooks.Enabled = false
		nexvyrAimTargets.Auto = nil
		nexvyrAimTargets.Silent = nil
		getgenv().NexvyrTargetPart = nil

		for i = #nexvyrHooks.Patches, 1, -1 do
			nexvyrUnpatch(nexvyrHooks.Patches[i])
			nexvyrHooks.Patches[i] = nil
		end

		nexvyrHooks.Installed = false
	end

	getgenv().__NexvyrDmvsAimCleanup = nexvyrRestoreHooks

	local function nexvyrInstallHooks()
		if nexvyrHooks.Installed then
			return true
		end

		if type(getrawmetatable) ~= "function" or type(setreadonly) ~= "function" then
			warn("Nexvyr: this executor does not allow installing the mouse redirect.")
			return false
		end

		local okIndex, indexMt = pcall(getrawmetatable, nexvyrIsMadium and game or nexvyrMouse)
		if not okIndex or type(indexMt) ~= "table" then
			return false
		end

		local originalIndex = indexMt.__index
		if type(originalIndex) ~= "function" and type(originalIndex) ~= "table" then
			return false
		end

		local function originalLookup(self, key)
			if type(originalIndex) == "function" then
				return originalIndex(self, key)
			end

			return originalIndex[key]
		end

		local indexHook = function(self, key)
			if self == nexvyrMouse and nexvyrHooks.Enabled and (key == "Hit" or key == "Target" or key == "UnitRay" or (nexvyrIsMadium and key == "TargetSurface")) and (nexvyrIsMadium or type(checkcaller) ~= "function" or not checkcaller()) then
				local ok, point, target = pcall(nexvyrGetAimPoint)
				if ok and point and target then
					if key == "Target" then
						return target
					end

					if key == "TargetSurface" then
						return Enum.NormalId.Front
					end

					if key == "Hit" then
						if nexvyrIsMadium then
							return CFrame.new(point)
						end

						local origin = nexvyrShotOrigin()
						local direction = origin and point - origin
						if direction and direction.Magnitude > 0.001 then
							return CFrame.lookAt(point, point + direction.Unit)
						end

						return CFrame.new(point)
					end

					local originalRay = originalLookup(self, key)
					local origin = typeof(originalRay) == "Ray" and originalRay.Origin or nil
					if not origin then
						local cam = workspace.CurrentCamera
						origin = cam and cam.CFrame.Position or nexvyrShotOrigin()
					end

					local direction = origin and point - origin
					if direction and direction.Magnitude > 0.001 then
						return Ray.new(origin, direction.Unit)
					end
				end
			end

			return originalLookup(self, key)
		end

		local namecallMt = nil
		local originalNamecall = nil
		if not nexvyrIsMadium and type(getnamecallmethod) == "function" and type(checkcaller) == "function" then
			local okGame, gameMt = pcall(getrawmetatable, game)
			if okGame and type(gameMt) == "table" and type(gameMt.__namecall) == "function" then
				namecallMt = gameMt
				originalNamecall = gameMt.__namecall
			end
		end

		local namecallHook = nil
		if namecallMt then
						local KNIFE_SWING_ID = "959d5e90-231d-4f6e-8861-050e2c22b938"
			local WORKSPACE_METHODS = {
				Raycast = true,
				FindPartOnRay = true,
				FindPartOnRayWithIgnoreList = true,
				FindPartOnRayWithWhitelist = true,
			}
			namecallHook = function(self, ...)
				if not nexvyrHooks.Enabled then
					return originalNamecall(self, ...)
				end

				local method = getnamecallmethod()
				if method == "FireServer" then
					if self == workspace then
						return originalNamecall(self, ...)
					end
					if checkcaller() then
						return originalNamecall(self, ...)
					end
					local a = table.pack(...)
					if a[1] == "bb15e94b-1af0-48fe-be2b-b2f9e007565a" and typeof(self) == "Instance" then
						KnifeSK.capturado = self
					end
					if a[1] == KNIFE_SWING_ID and typeof(a[2]) == "CFrame" and typeof(self) == "Instance" then
						KnifeSK.lanzRemote = self
					end
					local at = KnifeSK.at
					if (KnifeSK.on or at.visual or at.auto) and a[1] == KNIFE_SWING_ID and typeof(a[2]) == "CFrame" and typeof(a[3]) == "Vector3" then
						local puntoOrig = a[2].Position
						nexvyrHooks.ResolvingRay = true
						local okp, pt = pcall(KnifeSK.pick)
						nexvyrHooks.ResolvingRay = false
						local fs = self.FireServer
						local redir = KnifeSK.on or at.auto
						if redir and okp and pt and pt.Parent then
							local objetivo = pt.Position
							local hrp = pt.Parent:FindFirstChild("HumanoidRootPart")
							if hrp then objetivo = hrp.Position end
							a[2] = CFrame.new(objetivo)
						end
						fs(self, table.unpack(a, 1, a.n))
						if redir and KnifeSK.tp and okp and pt and pt.Parent then task.spawn(KnifeSK.matar, pt) end
						if ((at.auto and at.modoRafaga) or (not at.auto and at.visual)) and at.rafaga > 1 then
							if okp and pt and pt.Parent then
								pcall(at.rafagaVisual, pt, at.rafaga)
							else
								pcall(at.rafagaVisual, nil, at.rafaga, puntoOrig)
							end
						end
						return
					end
					return originalNamecall(self, ...)
				end

				if self ~= workspace or nexvyrHooks.ResolvingRay or not WORKSPACE_METHODS[method] then
					return originalNamecall(self, ...)
				end

				if checkcaller() then
					return originalNamecall(self, ...)
				end

				if (KnifeSK.on or KnifeSK.at.auto) and method == "FindPartOnRayWithIgnoreList" then
					local ray = (...)
					local rayoOk = typeof(ray) == "Ray" and math.abs(ray.Direction.Magnitude - 1000) < 1
					if rayoOk then
						local ch = player.Character
						local eq = ch and ch:FindFirstChildOfClass("Tool")
						if eq and KnifeSK.esCuch(eq) then
							nexvyrHooks.ResolvingRay = true
							local okp, pt = pcall(KnifeSK.pick)
							nexvyrHooks.ResolvingRay = false
							if okp and pt and pt.Parent then
								local hrp = pt.Parent:FindFirstChild("HumanoidRootPart") or pt
								local visible = pt
								if visible.Transparency >= 1 then
									visible = pt.Parent:FindFirstChild("UpperTorso") or pt.Parent:FindFirstChild("Torso") or pt.Parent:FindFirstChild("Head") or pt
								end
								if visible.Transparency < 1 then
									return visible, hrp.Position, Vector3.new(0, 1, 0), visible.Material
								end
							end
						end
					end
				end

				local direct = nexvyrDirectCalls[method]
				if not direct then
					return originalNamecall(self, ...)
				end

				local a1, a2 = ...
				local origin, length
				if method == "Raycast" then
					if typeof(a1) == "Vector3" and typeof(a2) == "Vector3" then
						origin, length = a1, a2.Magnitude
					end
				elseif typeof(a1) == "Ray" then
					origin, length = a1.Origin, a1.Direction.Magnitude
				end

				if origin and length and length >= 50 and nexvyrWantsRedirect() and nexvyrLikelyWeaponOrigin(origin) then
					local args = table.pack(...)
					nexvyrHooks.ResolvingRay = true
					local success, point = pcall(nexvyrGetAimPoint)
					nexvyrHooks.ResolvingRay = false
					if success and point then
						local toward = point - origin
						if toward.Magnitude > 0.001 then
							if method == "Raycast" then
								args[2] = toward.Unit * length
							else
								args[1] = Ray.new(origin, toward.Unit * length)
							end
						end
					end

					return direct(self, table.unpack(args, 1, args.n))
				end

				return direct(self, ...)
			end
		end

		local patches = {}
		local indexPatch = nexvyrPatch(indexMt, "__index", indexHook)
		if not indexPatch then
			return false
		end
		patches[#patches + 1] = indexPatch

		if namecallHook then
			local namecallPatch = nexvyrPatch(namecallMt, "__namecall", namecallHook)
			if not namecallPatch then
				nexvyrUnpatch(indexPatch)
				return false
			end
			patches[#patches + 1] = namecallPatch
		end

		nexvyrHooks.Patches = patches
		nexvyrHooks.Installed = true
		return true
	end

	local function nexvyrUpdateHook()
		if nexvyrAimActive() then
			nexvyrHooks.Enabled = nexvyrInstallHooks()
		else
			nexvyrRestoreHooks()
		end
	end

	local nexvyrUpdateTargetWorkers
	nexvyrUpdateTargetFeatures = function()
		nexvyrRefreshTargetMonitor()
		nexvyrUpdateHook()
		if nexvyrUpdateTargetWorkers then
			nexvyrUpdateTargetWorkers()
		end
	end

	local function nexvyrPartesEnemigo(enemyCharacter, parteElegida)
		local partes = {}
		if parteElegida == "Head" then
			local head = enemyCharacter:FindFirstChild("Head")
			if head then
				partes[#partes + 1] = head
			end
		elseif parteElegida == "Torso" then
			for _, nombre in ipairs({ "UpperTorso", "Torso", "HumanoidRootPart" }) do
				local parte = enemyCharacter:FindFirstChild(nombre)
				if parte and parte:IsA("BasePart") then
					partes[#partes + 1] = parte
				end
			end
		else
			for _, parte in ipairs(enemyCharacter:GetChildren()) do
				if parte:IsA("BasePart") and parte.Name ~= "HumanoidRootPart" then
					partes[#partes + 1] = parte
				end
			end
		end

		return partes
	end

	local function nexvyrEnemigosOrdenados(myPos)
		local lista = {}
		for _, other in ipairs(Session.Players()) do
			if other ~= player and isEnemy(other) and other.Character then
				local hum = other.Character:FindFirstChildOfClass("Humanoid")
				if hum and hum.Health > 0 then
					local root = other.Character:FindFirstChild("HumanoidRootPart")
					lista[#lista + 1] = {
						Character = other.Character,
						Distance = root and (root.Position - myPos).Magnitude or math.huge
					}
				end
			end
		end

		table.sort(lista, function(a, b)
			return a.Distance < b.Distance
		end)

		return lista
	end

	local function nexvyrMejorParte(char, myPos, enemigos, parteElegida, params)
		local head = char:FindFirstChild("Head")
		local origen = head and head.Position or myPos
		local mejor = nil
		local mejorDist = math.huge
		local presupuesto = 192

		for _, enemigo in ipairs(enemigos) do
			if presupuesto <= 0 then
				break
			end

			params.FilterDescendantsInstances = { char, enemigo.Character }
			for _, parte in ipairs(nexvyrPartesEnemigo(enemigo.Character, parteElegida)) do
				local dist = (parte.Position - myPos).Magnitude
				if dist < mejorDist and presupuesto > 0 then
					local mitadY = parte.Size.Y / 2.1
					local cf = parte.CFrame
					local puntos = {
						parte.Position,
						cf * Vector3.new(0, mitadY, 0),
						cf * Vector3.new(0, -mitadY, 0)
					}

					for _, punto in ipairs(puntos) do
						if presupuesto <= 0 then
							break
						end

						presupuesto -= 1
						if not workspace:Raycast(origen, punto - origen, params) then
							mejor = parte
							mejorDist = dist
							break
						end
					end
				end
			end
		end

		return mejor
	end

	AimApi.mejorParte = nexvyrMejorParte
		AimApi.enemigos = nexvyrEnemigosOrdenados

		local nexvyrAimWorkerRunning = false
	nexvyrStartAimWorker = function()
		if nexvyrAimWorkerRunning or not nexvyrWantsRedirect() then
			return
		end

		nexvyrAimWorkerRunning = true
		Session.Spawn(function()
			local params = RaycastParams.new()
			params.FilterType = Enum.RaycastFilterType.Exclude

			while nexvyrWantsRedirect() do
				task.wait(0.1)
				if not nexvyrWantsRedirect() then
					break
				end

				local char = player.Character
				local root = char and char:FindFirstChild("HumanoidRootPart")
				if nexvyrHooks.Enabled and root and not estaEnLobby() then
					local enemigos = nexvyrEnemigosOrdenados(root.Position)

					if autoShootEnabled or autoShootAgresivoEnabled then
						local arma = char:FindFirstChildOfClass("Tool")
						local armaValida = false
						if arma and arma:FindFirstChild("Handle") then
							if autoShootAgresivoEnabled then
								armaValida = not esCuchillo(arma)
							else
								armaValida = esPistola(arma)
							end
						end

						local parte = nil
						if armaValida then
							local parteAuto = autoShootTargetPart
							if autoShootAgresivoEnabled then
								parteAuto = "Full Body"
							end
							parte = nexvyrMejorParte(char, root.Position, enemigos, parteAuto, params)
						end

						if parte then
							if os.clock() < nexvyrInvisSettleUntil then
								task.wait(nexvyrInvisSettleUntil - os.clock())
							end

							nexvyrSetAimTarget("Auto", parte)
							pcall(function()
								arma:Activate()
								Session.Delay(0.05, function()
									if arma.Parent == char then
										arma:Deactivate()
									end
								end)
							end)
							task.wait(0.2)
						else
							nexvyrSetAimTarget("Auto", nil)
						end
					end

					if silentAimManualEnabled then
						nexvyrSetAimTarget("Silent", nexvyrMejorParte(char, root.Position, enemigos, silentAimTargetPart, params))
					end
				end
			end

			nexvyrSetAimTarget("Auto", nil)
			nexvyrSetAimTarget("Silent", nil)
			nexvyrAimWorkerRunning = false
		end)
	end

	nexvyrUpdateTargetWorkers = function()
		if nexvyrWantsRedirect() then
			nexvyrStartAimWorker()
		end

		if equipGunEnabled then
			nexvyrStartEquipWorker()
		end
	end
end



do
	Tabs.Vis:Section({ Title = "ESP settings", Icon = "eye" })
	local activeESPs = {}
	local MAX_ESP_DISTANCE = 1500
	local function espAnyActive()
		return espEnabled and (espSettings.Glow or espSettings.Box or espSettings.Name)
	end

	local function cleanESP(targetPlayer)
		local current = activeESPs[targetPlayer]
		if not current then
			return
		end

		if current.Highlight then
			current.Highlight:Destroy()
		end

		if current.Box then
			current.Box:Destroy()
		end

		if current.NameGui then
			current.NameGui:Destroy()
		end

		activeESPs[targetPlayer] = nil
	end

	local function cleanAllESPs()
		for other in pairs(activeESPs) do
			cleanESP(other)
		end
	end

	local function refreshESP()
		if nexvyrRefreshTargetMonitor then
			nexvyrRefreshTargetMonitor()
		end

		if espAnyActive() then
			nexvyrStartESPWorker()
		else
			cleanAllESPs()
		end
	end

	UIElements.TogEsp = Persist.Control(Tabs.Vis, "Toggle", "TogEsp", {
		Title = "ESP Players",
		Callback = function(s)
			espEnabled = s
			refreshESP()
		end
	}, function()
		return espEnabled
	end)

	UIElements.ColEsp = Persist.Control(Tabs.Vis, "Color", "ColEsp", {
		Title = "ESP color",
		Default = Color3.fromRGB(255, 182, 193),
		Callback = function(c)
			espColor = c
		end
	}, function()
		return espColor
	end, function(c)
		espColor = c
	end)

	UIElements.TogEspBox = Persist.Control(Tabs.Vis, "Toggle", "TogEspBox", {
		Title = "ESP with box",
		Value = false,
		Callback = function(s)
			espSettings.Box = s
			refreshESP()
		end
	}, function()
		return espSettings.Box
	end)

	UIElements.TogEspName = Persist.Control(Tabs.Vis, "Toggle", "TogEspName", {
		Title = "ESP with name",
		Value = false,
		Callback = function(s)
			espSettings.Name = s
			refreshESP()
		end
	}, function()
		return espSettings.Name
	end)

	Tabs.Vis:Section({ Title = "ESP filters", Icon = "filter" })
	UIElements.TogEspGl = Persist.Control(Tabs.Vis, "Toggle", "TogEspGl", {
		Title = "Show glow",
		Value = true,
		Callback = function(s)
			espSettings.Glow = s
			refreshESP()
		end
	}, function()
		return espSettings.Glow
	end)

	local nexvyrESPWorkerRunning = false
	nexvyrStartESPWorker = function()
		if nexvyrESPWorkerRunning or not espAnyActive() then
			return
		end

		nexvyrESPWorkerRunning = true
		Session.Spawn(function()
			local removingConnection = Session.Connect(Players.PlayerRemoving, cleanESP)
			while espAnyActive() do
				task.wait(0.2)
				if not espAnyActive() then
					break
				end

				if IsInMatchStrict() then
					local own = player.Character
					local head = own and own:FindFirstChild("Head")
					local pos = head and head.Position
					for _, other in ipairs(Session.Players()) do
						if other ~= player then
							local character = other.Character
							local enemyHead = character and character:FindFirstChild("Head")
							if enemyHead and isEnemy(other) and (not pos or (enemyHead.Position - pos).Magnitude <= MAX_ESP_DISTANCE) then
								local entry = activeESPs[other]
								if entry and entry.Char ~= character then
									cleanESP(other)
									entry = nil
								end

								if not entry then
									entry = { Char = character }
									activeESPs[other] = entry
								end

								if espSettings.Glow then
									if entry.Highlight and entry.Highlight.Parent ~= espFolder then
										entry.Highlight:Destroy()
										entry.Highlight = nil
									end

									if not entry.Highlight then
										local glow = Session.New("Highlight")
										glow.Name = other.Name .. "_Glow"
										glow.FillTransparency = 1
										glow.OutlineTransparency = 0
										glow.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
										glow.Adornee = character
										glow.Parent = espFolder
										entry.Highlight = glow
									end

									local current = entry.Highlight
									if current.Enabled ~= true then
										current.Enabled = true
									end

									if current.OutlineColor ~= espColor then
										current.OutlineColor = espColor
									end
								elseif entry.Highlight then
									entry.Highlight:Destroy()
									entry.Highlight = nil
								end

								if espSettings.Box then
									if entry.Box and (entry.Box.Parent ~= espFolder or entry.Box.Adornee ~= character) then
										entry.Box:Destroy()
										entry.Box = nil
									end

									if not entry.Box then
										local box = Session.New("SelectionBox")
										box.Name = other.Name .. "_Box"
										box.Adornee = character
										box.LineThickness = 0.05
										box.SurfaceTransparency = 1
										box.Color3 = espColor
										box.SurfaceColor3 = espColor
										box.Parent = espFolder
										entry.Box = box
									end

									if entry.Box.Color3 ~= espColor then
										entry.Box.Color3 = espColor
										entry.Box.SurfaceColor3 = espColor
									end
								elseif entry.Box then
									entry.Box:Destroy()
									entry.Box = nil
								end

								if espSettings.Name then
									if entry.NameGui and (entry.NameGui.Parent ~= espFolder or entry.NameGui.Adornee ~= enemyHead) then
										entry.NameGui:Destroy()
										entry.NameGui = nil
										entry.NameLabel = nil
									end

									if not entry.NameGui then
										local billboard = Session.New("BillboardGui")
										billboard.Name = other.Name .. "_Name"
										billboard.Adornee = enemyHead
										billboard.AlwaysOnTop = true
										billboard.Size = UDim2.fromOffset(200, 24)
										billboard.StudsOffset = Vector3.new(0, 2.6, 0)
										billboard.MaxDistance = MAX_ESP_DISTANCE
										billboard.Parent = espFolder
										local label = Session.New("TextLabel")
										label.Name = "Label"
										label.BackgroundTransparency = 1
										label.Size = UDim2.fromScale(1, 1)
										label.Font = Enum.Font.GothamBold
										label.TextSize = 14
										label.TextColor3 = espColor
										label.TextStrokeTransparency = 0.3
										label.TextStrokeColor3 = Color3.new(0, 0, 0)
										label.Text = other.DisplayName
										label.Parent = billboard
										entry.NameGui = billboard
										entry.NameLabel = label
									end

									if entry.NameLabel then
										if entry.NameLabel.Text ~= other.DisplayName then
											entry.NameLabel.Text = other.DisplayName
										end

										if entry.NameLabel.TextColor3 ~= espColor then
											entry.NameLabel.TextColor3 = espColor
										end
									end
								elseif entry.NameGui then
									entry.NameGui:Destroy()
									entry.NameGui = nil
									entry.NameLabel = nil
								end
							else
								cleanESP(other)
							end
						end
					end
				else
					cleanAllESPs()
				end
			end

			removingConnection:Disconnect()
			cleanAllESPs()
			nexvyrESPWorkerRunning = false
		end)
	end
end


local function limpiarHitboxes()
	for _, targetPlayer in ipairs(Session.Players()) do
		local character = targetPlayer.Character
		if character then
			local hitbox = character:FindFirstChild("GhostHitbox")
			if hitbox then
				hitbox:Destroy()
			end
		end
	end
end

do
	local nexvyrHitboxWorkerRunning = false
	local HITBOX_GRIS = Color3.fromRGB(128, 128, 128)

	nexvyrEnsureHitbox = function(character)
		if not character then
			return nil
		end

		local rootPart = character:FindFirstChild("HumanoidRootPart")
		local humanoid = character:FindFirstChildOfClass("Humanoid")
		if not (rootPart and humanoid and humanoid.Health > 0) then
			return nil
		end

		local tamanoLado = math.clamp(hitboxSize, 3, 32.5)
		local tamanoObjetivo = Vector3.new(tamanoLado, tamanoLado, tamanoLado)
		local transObjetivo = hitboxInvisible and 1 or 0.6
		local colorObjetivo = hitboxColor
		local hitbox = character:FindFirstChild("GhostHitbox")
		if not hitbox then
			hitbox = Session.New("Part")
			hitbox.Name = "GhostHitbox"
			hitbox.Size = tamanoObjetivo
			hitbox.Transparency = transObjetivo
			hitbox.Color = colorObjetivo
			hitbox.CanCollide = false
			hitbox.Massless = true
			hitbox.CanQuery = true
			hitbox.CFrame = rootPart.CFrame
			hitbox.Parent = character
			local weld = Session.New("WeldConstraint")
			weld.Part0 = rootPart
			weld.Part1 = hitbox
			weld.Parent = hitbox
		else
			if hitbox.Size ~= tamanoObjetivo then
				hitbox.Size = tamanoObjetivo
			end

			if hitbox.Transparency ~= transObjetivo then
				hitbox.Transparency = transObjetivo
			end

			if hitbox.Color ~= colorObjetivo then
				hitbox.Color = colorObjetivo
			end

			if not hitbox.CanQuery then
				hitbox.CanQuery = true
			end
		end

		return hitbox
	end

	nexvyrStartHitboxWorker = function()
		if nexvyrHitboxWorkerRunning or not hitboxEnabled then
			return
		end

		nexvyrHitboxWorkerRunning = true
		Session.Spawn(function()
			while hitboxEnabled do
				task.wait(0.2)
				if not hitboxEnabled then
					break
				end

				if not IsInMatchStrict() then
					limpiarHitboxes()
					continue
				end

				for _, targetPlayer in ipairs(Session.Players()) do
					local character = targetPlayer.Character
					if targetPlayer ~= player and isEnemy(targetPlayer) then
						if character then
							local rootPart = character:FindFirstChild("HumanoidRootPart")
							local humanoid = character:FindFirstChildOfClass("Humanoid")
							if rootPart and humanoid and humanoid.Health > 0 then
								nexvyrEnsureHitbox(character)
							else
								local hitbox = character:FindFirstChild("GhostHitbox")
								if hitbox then
									hitbox:Destroy()
								end
							end
						end
					elseif character then
						local hb = character:FindFirstChild("GhostHitbox")
						if hb then
							hb:Destroy()
						end
					end
				end
			end

			nexvyrHitboxWorkerRunning = false
			if not hitboxEnabled then
				limpiarHitboxes()
			end
		end)
	end
end

do
	local KILLALL_MOVE_SPEED = 38.9
	local KILLALL_APPROACH_DISTANCE = 1.2
	local KILLALL_APPROACH_TOLERANCE = 0.6
	local KILLALL_SWING_INTERVAL = 0.5
	local KILLALL_SAFE_GROUND_THRESHOLD = 3
	local KILLALL_STICK_MAX_TIME = 2.5
	local KILLALL_STICK_MAX_DISTANCE = 20
	local KILLALL_VOID_PROTECTION = 15
	local KILLALL_HEALTH_STALL_TIME = 1.5
	local KILLALL_TARGET_GRACE_TIME = 1.2
	local KILLALL_PITCH_DEGREES = 90
	local KILLALL_HEIGHT_OFFSET = 2.5
	local KILLALL_HIDE_DEPTH = 6
	local KILLALL_HIDE_DURATION = 0.5
	local KILLALL_KNIFE_RANGE_Y = 7.5
	local KILLALL_JITTER_AMPLITUDE = 0.012
	local KILLALL_JITTER_SWITCH_MIN = 0.08
	local KILLALL_JITTER_SWITCH_MAX = 0.16
	local KILLALL_JITTER_LERP_SPEED = 25
	local KILLALL_UNDERGROUND_DEPTH = 6
	local KILLALL_UNDERGROUND_TOLERANCE = 1.5
	local KILLALL_TRIGGER_RADIUS = 6.0
	local KILLALL_TRIGGER_TIMEOUT = 0.6
	local KILLALL_FLOOR_REFRESH = 0.25
	local KILLALL_VALIDATION_TOLERANCE = 1.0
	local KILLALL_VALIDATION_FRAMES = 3
	local KILLALL_PREDICT_TIME = 0.06
	local KILLALL_STICK_LERP_SPEED = 40
	local KILLALL_BOB_SPEED = 20
	local KILLALL_BOB_UP = 2.5
	local KILLALL_BOB_DOWN = 1.5
	local KILLALL_SUBSTEP = 1 / 240
	local KILLALL_MAX_SUBSTEPS = 24
	local KILLALL_MAX_DT = 1 / 20
	local KILLALL_COLLISION_INTERVAL = 1 / 20
	local KILLALL_VALIDATION_TIME = KILLALL_VALIDATION_FRAMES / 20
	local KILLALL_VERTICAL_SPEED = 160

	local KillAll = {}
	KillAll.__index = KillAll
	function KillAll.new()
		return setmetatable({
			running = false,
			connections = ConnectionManager.new(),
			savedCollisions = {},
			swingAccumulator = 0,
			safePosition = nil,
			sticking = false,
			stickingStartTime = 0,
			lastEnemyHealth = nil,
			lastHealthChangeTime = 0,
			lastTargetSeenTime = 0,
			currentTarget = nil,
			lockedTargetPlayer = nil,
			lastStickTarget = nil,
			lastStickTargetHum = nil,
			hiding = false,
			hidingUntil = 0,
			targetFloor = nil,
			targetFloorY = nil,
			lastFloorTarget = nil,
			floorCheckTime = 0,
			triggerStart = nil,
			inKnifeRangeNow = false,
			forceDescent = false,
			jitterSide = 1,
			jitterCurrent = 0,
			jitterNextSwitch = 0,
			lastSetCFrame = nil,
			validFrames = 0,
			killActivated = false,
			bobTime = 0,
			auraAccumulator = 0,
		}, KillAll)
	end

	function KillAll:DisableCollisions()
		local char = player.Character
		if not char then
			return
		end

		local nowC = os.clock()
		if self.collisionChar == char and nowC - (self.collisionT or 0) < KILLALL_COLLISION_INTERVAL then
			return
		end

		self.collisionChar = char
		self.collisionT = nowC

		for _, part in ipairs(char:GetDescendants()) do
			if part:IsA("BasePart") and part.CanCollide then
				if self.savedCollisions[part] == nil then
					self.savedCollisions[part] = part.CanCollide
				end

				part.CanCollide = false
			end
		end
	end

	function KillAll:RestoreCollisions()
		for part, value in pairs(self.savedCollisions) do
			if part.Parent then
				pcall(function()
					part.CanCollide = value
				end)
			end
		end

		table.clear(self.savedCollisions)
	end

	function KillAll:GetRoot(p)
		local char = p and p.Character
		if not char then
			return nil
		end

		local root = char:FindFirstChild("HumanoidRootPart")
		if root and root:IsA("BasePart") then
			return root
		end

		return nil
	end

	function KillAll:GetHumanoid(p)
		local char = p and p.Character
		return char and char:FindFirstChildOfClass("Humanoid") or nil
	end

	function KillAll:GetFloorY(targetRoot)
		local hum = targetRoot.Parent and targetRoot.Parent:FindFirstChildOfClass("Humanoid")
		local hip = hum and tonumber(hum.HipHeight) or 2
		return targetRoot.Position.Y - hip - targetRoot.Size.Y / 2
	end

	function KillAll:GetPlatformFloorY(targetRoot)
		if not targetRoot then
			return nil
		end

		local now = os.clock()
		if self.lastFloorTarget == targetRoot and self.targetFloorY and (now - (self.floorCheckTime or 0)) < KILLALL_FLOOR_REFRESH then
			return self.targetFloorY
		end

		local params = RaycastParams.new()
		params.FilterType = Enum.RaycastFilterType.Exclude
		params.FilterDescendantsInstances = { player.Character, targetRoot.Parent }
		local origin = targetRoot.Position + Vector3.new(0, 3, 0)
		local result = workspace:Raycast(origin, Vector3.new(0, -500, 0), params)
		self.floorCheckTime = now
		if result then
			self.targetFloorY = result.Position.Y
			self.lastFloorTarget = targetRoot
			return self.targetFloorY
		end

		self.targetFloorY = self:GetFloorY(targetRoot)
		self.lastFloorTarget = targetRoot
		return self.targetFloorY
	end

	function KillAll:IsInKnifeRange(myRoot, targetRoot)
		if not myRoot or not targetRoot then
			return false
		end

		local delta = targetRoot.Position - myRoot.Position
		local horizontal = Vector3.new(delta.X, 0, delta.Z).Magnitude
		local vertical = math.abs(delta.Y)
		return horizontal <= (KILLALL_APPROACH_DISTANCE + KILLALL_APPROACH_TOLERANCE) and vertical <= KILLALL_KNIFE_RANGE_Y
	end

	function KillAll:IsLockedTargetValid()
		local lp = self.lockedTargetPlayer
		if not lp then
			return false
		end

		if not lp.Parent then
			return false
		end

		if not esEnemigoValido(lp) then
			return false
		end

		local char = lp.Character
		if not char then
			return false
		end

		local root = char:FindFirstChild("HumanoidRootPart")
		local hum = char:FindFirstChildOfClass("Humanoid")
		if not root or not hum then
			return false
		end

		if hum.Health <= 0 then
			return false
		end

		return root
	end

	function KillAll:GetClosestEnemy()
		local myRoot = self:GetRoot(player)
		if not myRoot then
			return nil
		end

		local lockedRoot = self:IsLockedTargetValid()
		if lockedRoot then
			return lockedRoot
		end

		self.lockedTargetPlayer = nil
		self.currentTarget = nil
		local best, bestDist, bestPlayer = nil, nil, nil
		for _, other in ipairs(Session.Players()) do
			if other ~= player and esEnemigoValido(other) then
				local hum = self:GetHumanoid(other)
				local root = self:GetRoot(other)
				if root and hum and hum.Health > 0 then
					local dist = (root.Position - myRoot.Position).Magnitude
					if not bestDist or dist < bestDist then
						best, bestDist, bestPlayer = root, dist, other
					end
				end
			end
		end

		if bestPlayer then
			self.lockedTargetPlayer = bestPlayer
		end

		return best
	end

	function KillAll:IsInMatch()
		local now = os.clock()
		if now - (self.matchT or 0) >= 0.1 then
			self.matchT = now
			self.matchCache = IsRoundTimerActive()
		end

		return self.matchCache
	end

	function KillAll:ResetState()
		self.sticking = false
		self.stickingStartTime = 0
		self.lastEnemyHealth = nil
		self.lastHealthChangeTime = 0
		self.targetFloor = nil
		self.inKnifeRangeNow = false
		self.forceDescent = false
		self.jitterSide = 1
		self.jitterCurrent = 0
		self.jitterNextSwitch = 0
		self.lastSetCFrame = nil
		self.validFrames = 0
		self.killActivated = false
		self.triggerStart = nil
		self.bobTime = 0
		self:RestoreCollisions()
		local hum = self:GetHumanoid(player)
		if hum and hum.PlatformStand then
			pcall(function()
				hum.PlatformStand = false
			end)
		end
	end

	function KillAll:ReturnToSafePosition(myRoot)
		if not self.safePosition or not myRoot then
			return
		end

		local currentY = myRoot.Position.Y
		if currentY < (self.safePosition.Y - KILLALL_SAFE_GROUND_THRESHOLD) then
			pcall(function()
				myRoot.CFrame = CFrame.new(self.safePosition)
				myRoot.AssemblyLinearVelocity = Vector3.zero
				myRoot.AssemblyAngularVelocity = Vector3.zero
			end)
		end
	end

	function KillAll:ForceReturnToSafe(myRoot)
		if not self.safePosition or not myRoot then
			return
		end

		pcall(function()
			myRoot.CFrame = CFrame.new(self.safePosition)
			myRoot.AssemblyLinearVelocity = Vector3.zero
			myRoot.AssemblyAngularVelocity = Vector3.zero
		end)
	end

	function KillAll:IsFallingIntoVoid(myRoot)
		if not self.safePosition or not myRoot then
			return false
		end

		local limit = self.safePosition.Y - KILLALL_VOID_PROTECTION
		if self.targetFloorY and self.lastFloorTarget and self.lastFloorTarget.Parent then
			limit = math.min(limit, self.targetFloorY - KILLALL_UNDERGROUND_DEPTH - KILLALL_VOID_PROTECTION)
		end

		return myRoot.Position.Y < limit
	end

	function KillAll:HideBelowMap()
		local myRoot = self:GetRoot(player)
		if not myRoot then
			return
		end

		local baseY = self.safePosition and self.safePosition.Y or myRoot.Position.Y
		local hideY = baseY - KILLALL_HIDE_DEPTH
		local currentX, currentZ = myRoot.Position.X, myRoot.Position.Z
		pcall(function()
			myRoot.CFrame = CFrame.new(currentX, hideY, currentZ)
			myRoot.AssemblyLinearVelocity = Vector3.zero
			myRoot.AssemblyAngularVelocity = Vector3.zero
		end)

		self.hiding = true
		self.hidingUntil = os.clock() + KILLALL_HIDE_DURATION
	end

	function KillAll:IsKnife(tool)
		if not (tool and tool:IsA("Tool")) then
			return false
		end

		if tool:FindFirstChild("fire") or tool:FindFirstChild("showBeam") then
			return false
		end

		return tool:FindFirstChild("Slash") ~= nil or tool:FindFirstChild("SlashStart") ~= nil
	end

	function KillAll:FindKnife()
		local char = player.Character
		if char then
			for _, child in ipairs(char:GetChildren()) do
				if self:IsKnife(child) then
					return child, true
				end
			end
		end

		local backpack = player:FindFirstChildOfClass("Backpack")
		if backpack then
			for _, child in ipairs(backpack:GetChildren()) do
				if self:IsKnife(child) then
					return child, false
				end
			end
		end

		return nil, false
	end

	function KillAll:SwingKnife(dt)


		self.swingAccumulator = self.swingAccumulator + dt
		if self.swingAccumulator < KILLALL_SWING_INTERVAL then
			return
		end

		self.swingAccumulator = 0
		local tool, equipped = self:FindKnife()
		if not tool then
			return
		end

		if not equipped then
			local hum = self:GetHumanoid(player)
			if not hum then
				return
			end

			pcall(function()
				hum:EquipTool(tool)
			end)

			if tool.Parent ~= player.Character then
				return
			end
		end

		pcall(function()
			tool:Activate()
		end)
	end

	KillAll.AuraRange = 90
	KillAll.AuraTick = 0.05
	KillAll.AuraParts = { "HumanoidRootPart", "Head", "UpperTorso", "Torso", "LowerTorso" }

	function KillAll:GetAuraHandle()
		local tool, equipped = self:FindKnife()
		if not (tool and equipped) then
			return nil
		end

		local handle = tool:FindFirstChild("Handle")
		if handle and handle:IsA("BasePart") then
			return handle
		end

		for _, child in ipairs(tool:GetChildren()) do
			if child:IsA("BasePart") then
				return child
			end
		end

		return nil
	end

	function KillAll:KnifeAura(myRoot, dt)


		self.auraAccumulator = (self.auraAccumulator or 0) + dt
		if self.auraAccumulator < KillAll.AuraTick then
			return
		end

		self.auraAccumulator = 0
		local touch = firetouchinterest
		if type(touch) ~= "function" or not (myRoot and myRoot.Parent) then
			return
		end

		local handle = self:GetAuraHandle()
		if not handle then
			return
		end

		local origin = myRoot.Position
		for _, other in ipairs(Session.Players()) do
			if other ~= player and esEnemigoValido(other) then
				local otherChar = other.Character
				local otherRoot = self:GetRoot(other)
				if otherChar and otherRoot and (otherRoot.Position - origin).Magnitude <= KillAll.AuraRange then
					for _, partName in ipairs(KillAll.AuraParts) do
						local part = otherChar:FindFirstChild(partName)
						if part and part:IsA("BasePart") then
							pcall(touch, handle, part, 0)
							pcall(touch, handle, part, 1)
						end
					end
				end
			end
		end
	end

	function KillAll:UpdateJitter(dt)
		local now = os.clock()
		if now >= self.jitterNextSwitch then
			self.jitterSide = (math.random() < 0.5) and 1 or -1
			self.jitterNextSwitch = now + KILLALL_JITTER_SWITCH_MIN + math.random() * (KILLALL_JITTER_SWITCH_MAX - KILLALL_JITTER_SWITCH_MIN)
		end

		local targetOffset = self.jitterSide * KILLALL_JITTER_AMPLITUDE
		self.jitterCurrent = self.jitterCurrent + (targetOffset - self.jitterCurrent) * math.clamp(dt * KILLALL_JITTER_LERP_SPEED, 0, 1)
	end

	function KillAll:CheckServerValidation(myRoot)
		if self.killActivated then
			return true
		end

		if not self.lastSetCFrame then
			return false
		end

		local desiredPos = self.lastSetCFrame.Position
		local actualPos = myRoot.Position
		local diff = (actualPos - desiredPos).Magnitude
		if diff <= KILLALL_VALIDATION_TOLERANCE then
			self.validFrames = self.validFrames + (self.lastDt or KILLALL_SUBSTEP)
			if self.validFrames >= KILLALL_VALIDATION_TIME then
				self.killActivated = true
				self.swingAccumulator = KILLALL_SWING_INTERVAL
				return true
			end
		else
			self.validFrames = 0
		end

		return false
	end

	function KillAll:ForceUnderground(myRoot, targetRoot)
		if not myRoot or not targetRoot then
			return
		end

		local floorY = self:GetPlatformFloorY(targetRoot)
		if not floorY then
			return
		end

		local targetY = floorY - KILLALL_UNDERGROUND_DEPTH
		if myRoot.Position.Y > targetY + KILLALL_UNDERGROUND_TOLERANCE then
			local stepY = KILLALL_VERTICAL_SPEED * (self.lastDt or KILLALL_SUBSTEP)
			local nextY = math.max(targetY, myRoot.Position.Y - stepY)
			pcall(function()
				myRoot.CFrame = CFrame.new(myRoot.Position.X, nextY, myRoot.Position.Z)
				myRoot.AssemblyLinearVelocity = Vector3.zero
				myRoot.AssemblyAngularVelocity = Vector3.zero
			end)
		end
	end

	function KillAll:ApproachTarget(myRoot, targetRoot, dt)
		dt = dt or 0
		local myPos = myRoot.Position
		local targetPos = targetRoot.Position
		local deltaXZ = Vector3.new(targetPos.X - myPos.X, 0, targetPos.Z - myPos.Z)
		local hDist = deltaXZ.Magnitude
		if hDist <= KILLALL_TRIGGER_RADIUS then
			if not self.sticking then
				local nowT = os.clock()
				if not self.triggerStart then
					self.triggerStart = nowT
				end

				local lookTarget = Vector3.new(targetPos.X, myPos.Y, targetPos.Z)
				local targetCF = CFrame.lookAt(myPos, lookTarget)
				self.lastSetCFrame = targetCF
				pcall(function()
					myRoot.CFrame = targetCF
					myRoot.AssemblyLinearVelocity = Vector3.zero
					myRoot.AssemblyAngularVelocity = Vector3.zero
				end)

				local validated = self:CheckServerValidation(myRoot)
				if validated or (nowT - self.triggerStart) >= KILLALL_TRIGGER_TIMEOUT then
					self.killActivated = true
					self.swingAccumulator = KILLALL_SWING_INTERVAL
					self.triggerStart = nil
					self.sticking = true
					self.stickingStartTime = os.clock()
					self.lastStickTarget = targetRoot
					self.targetFloor = nil
					self.forceDescent = true
					self.bobTime = 0
					local hum = self:GetHumanoid(targetRoot.Parent)
					self.lastEnemyHealth = hum and hum.Health or nil
					self.lastHealthChangeTime = os.clock()
					self.lastStickTargetHum = hum
					self.jitterCurrent = 0
				end
			end

			return
		end

		self.lastSetCFrame = nil
		self.validFrames = 0
		self.triggerStart = nil
		local dir = deltaXZ.Unit
		local perp = Vector3.new(-dir.Z, 0, dir.X)
		self:UpdateJitter(dt)
		local step = KILLALL_MOVE_SPEED * dt
		local travel = math.min(step, math.max(0, hDist - KILLALL_TRIGGER_RADIUS))
		local maxJitterByDistance = math.sqrt(math.max(0, travel * (2 * hDist - travel))) * 0.85
		local jitterFactor = math.clamp( (hDist - KILLALL_TRIGGER_RADIUS) / 8, 0, 1)
		local desiredJitter = self.jitterCurrent * jitterFactor
		local actualJitter = math.clamp(desiredJitter, -maxJitterByDistance, maxJitterByDistance)
		local baseX = myPos.X + dir.X * travel
		local baseZ = myPos.Z + dir.Z * travel
		local newX = baseX + perp.X * actualJitter
		local newZ = baseZ + perp.Z * actualJitter
		local floorY = self:GetPlatformFloorY(targetRoot)
		local newY
		if floorY then
			local goalY = floorY - KILLALL_UNDERGROUND_DEPTH
			local maxV = dt > 0 and KILLALL_VERTICAL_SPEED * dt or math.huge
			newY = myPos.Y + math.clamp(goalY - myPos.Y, -maxV, maxV)
		else
			newY = myPos.Y
		end

		local newPos = Vector3.new(newX, newY, newZ)
		local lookTarget = Vector3.new(targetPos.X, newPos.Y, targetPos.Z)
		local newCFrame = CFrame.lookAt(newPos, lookTarget)
		pcall(function()
			myRoot.CFrame = newCFrame
			myRoot.AssemblyLinearVelocity = Vector3.zero
			myRoot.AssemblyAngularVelocity = Vector3.zero
		end)
	end

	function KillAll:CanStickToTarget(myRoot, targetRoot)
		if not targetRoot or not targetRoot.Parent then
			return false
		end

		local targetPlayer = Players:GetPlayerFromCharacter(targetRoot.Parent)
		if not targetPlayer or not esEnemigoValido(targetPlayer) then
			return false
		end

		local targetHum = targetRoot.Parent:FindFirstChildOfClass("Humanoid")
		if not targetHum or targetHum.Health <= 0 then
			return false
		end

		local distHorizontal = (Vector3.new(myRoot.Position.X, 0, myRoot.Position.Z) - Vector3.new(targetRoot.Position.X, 0, targetRoot.Position.Z)).Magnitude
		if distHorizontal > KILLALL_STICK_MAX_DISTANCE then
			return false
		end

		return true
	end

	function KillAll:StickToTarget(myRoot, targetRoot, dt)
		dt = dt or 0.016
		local targetPos = targetRoot.Position
		local targetHum = targetRoot.Parent and targetRoot.Parent:FindFirstChildOfClass("Humanoid")
		local onGround = targetHum and targetHum.FloorMaterial ~= Enum.Material.Air
		if targetRoot ~= self.lastStickTarget then
			self.lastStickTarget = targetRoot
			self.targetFloor = nil
		end

		if onGround or not self.targetFloor then
			self.targetFloor = self:GetFloorY(targetRoot)
		end

		local myPos = myRoot.Position
		local vel = targetRoot.AssemblyLinearVelocity
		local predX = targetPos.X + vel.X * KILLALL_PREDICT_TIME
		local predZ = targetPos.Z + vel.Z * KILLALL_PREDICT_TIME
		local look = targetRoot.CFrame.LookVector
		local back = Vector3.new(-look.X, 0, -look.Z)
		if back.Magnitude < 0.05 then
			back = Vector3.new(0, 0, 1)
		else
			back = back.Unit
		end

		local x = predX + back.X * KILLALL_APPROACH_DISTANCE
		local z = predZ + back.Z * KILLALL_APPROACH_DISTANCE
		local inRange = self:IsInKnifeRange(myRoot, targetRoot)
		local baseY = self.targetFloor - KILLALL_HEIGHT_OFFSET
		local y
		if inRange and not self.forceDescent then
			self.bobTime = (self.bobTime or 0) + dt
			local wave = math.sin(self.bobTime * KILLALL_BOB_SPEED)
			local bob = wave >= 0 and wave * KILLALL_BOB_UP or wave * KILLALL_BOB_DOWN
			y = baseY + bob
		else
			y = baseY
			if inRange then
				self.forceDescent = false
			end
		end

		local alpha = math.clamp(dt * KILLALL_STICK_LERP_SPEED, 0, 1)
		local newPos = myPos:Lerp(Vector3.new(x, y, z), alpha)
		pcall(function()
			myRoot.CFrame = CFrame.new(newPos) * CFrame.Angles(math.rad(KILLALL_PITCH_DEGREES), 0, 0)
			myRoot.AssemblyLinearVelocity = Vector3.zero
			myRoot.AssemblyAngularVelocity = Vector3.zero
		end)
	end

	function KillAll:CheckEnemyHealth(targetRoot)
		local targetHum = targetRoot.Parent and targetRoot.Parent:FindFirstChildOfClass("Humanoid")
		if not targetHum then
			return false
		end

		local currentHealth = targetHum.Health
		if self.lastEnemyHealth == nil then
			self.lastEnemyHealth = currentHealth
			self.lastHealthChangeTime = os.clock()
			return false
		end

		if currentHealth < self.lastEnemyHealth then
			self.lastEnemyHealth = currentHealth
			self.lastHealthChangeTime = os.clock()
			return false
		end

		if (os.clock() - self.lastHealthChangeTime) >= KILLALL_HEALTH_STALL_TIME then
			return true
		end

		return false
	end

	function KillAll:Update(dt)
		self.lastDt = dt or KILLALL_SUBSTEP
		if not self:IsInMatch() then
			self:ResetState()
			self.currentTarget = nil
			self.lockedTargetPlayer = nil
			self.lastStickTarget = nil
			self.lastFloorTarget = nil
			self.targetFloorY = nil
			return
		end

		local myRoot = self:GetRoot(player)
		if not myRoot then
			self:ResetState()
			self.currentTarget = nil
			self.lockedTargetPlayer = nil
			return
		end

		if self.lastStickTargetHum then
			local hum = self.lastStickTargetHum
			if not hum.Parent or hum.Health <= 0 then
				self:HideBelowMap()
				self.inKnifeRangeNow = false
				self.forceDescent = false
				self.lastStickTargetHum = nil
				self.lastStickTarget = nil
				self.sticking = false
				self.stickingStartTime = 0
				self.lastEnemyHealth = nil
				self.lastHealthChangeTime = 0
				self.targetFloor = nil
				self.killActivated = false
				self.validFrames = 0
				self.lastSetCFrame = nil
				self.triggerStart = nil
				self.bobTime = 0
				return
			end
		end

		if self.hiding then
			if os.clock() >= self.hidingUntil then
				self.hiding = false
			else
				self:SwingKnife(dt or 0)
				pcall(self.KnifeAura, self, myRoot, dt or 0)
				pcall(function()
					myRoot.AssemblyLinearVelocity = Vector3.zero
					myRoot.AssemblyAngularVelocity = Vector3.zero
				end)

				return
			end
		end

		if self:IsFallingIntoVoid(myRoot) then
			self:ForceReturnToSafe(myRoot)
			self:ResetState()
			self.currentTarget = nil
			self.lockedTargetPlayer = nil
			self.lastStickTarget = nil
			self.lastFloorTarget = nil
			self.targetFloorY = nil
			local hum = self:GetHumanoid(player)
			if hum then
				pcall(function()
					hum.PlatformStand = false
				end)
			end

			return
		end

		local target = self:GetClosestEnemy()
		if target then
			self.currentTarget = target
			self.lastTargetSeenTime = os.clock()
		end

		if not target then
			local justLostTarget = (os.clock() - (self.lastTargetSeenTime or 0)) < KILLALL_TARGET_GRACE_TIME
			local isUnderground = self.safePosition and myRoot.Position.Y < (self.safePosition.Y - 2)
			if justLostTarget and isUnderground then
				pcall(function()
					myRoot.AssemblyLinearVelocity = Vector3.zero
					myRoot.AssemblyAngularVelocity = Vector3.zero
				end)

				return
			end

			self:ReturnToSafePosition(myRoot)
			self:ResetState()
			self.currentTarget = nil
			self.lockedTargetPlayer = nil
			self.lastStickTarget = nil
			self.lastFloorTarget = nil
			self.targetFloorY = nil
			if self.safePosition then
				local hum = self:GetHumanoid(player)
				if hum then
					pcall(function()
						hum.PlatformStand = false
					end)
				end
			end

			return
		end

		self:DisableCollisions()
		if self.lastStickTarget then
			local inRange = self:IsInKnifeRange(myRoot, self.lastStickTarget)
			if inRange and not self.inKnifeRangeNow then
				self.swingAccumulator = KILLALL_SWING_INTERVAL
				self.inKnifeRangeNow = true
			elseif not inRange then
				self.inKnifeRangeNow = false
			end
		end

		self:SwingKnife(dt or 0)
		pcall(self.KnifeAura, self, myRoot, dt or 0)
		local hum = self:GetHumanoid(player)
		if hum and not hum.PlatformStand then
			pcall(function()
				hum.PlatformStand = true
			end)
		end

		if self.safePosition and myRoot.Position.Y >= (self.safePosition.Y - KILLALL_SAFE_GROUND_THRESHOLD) then
			self.safePosition = Vector3.new(myRoot.Position.X, self.safePosition.Y, myRoot.Position.Z)
		end

		if not self.sticking then
			self:ForceUnderground(myRoot, target)
		end

		if self.sticking then
			local lostTarget = (target ~= self.lastStickTarget)
			local timedOut = (os.clock() - self.stickingStartTime) > KILLALL_STICK_MAX_TIME
			local cannotStick = not self:CanStickToTarget(myRoot, target)
			local cannotKill = self:CheckEnemyHealth(target)
			if lostTarget or timedOut or cannotStick or cannotKill then
				self.sticking = false
				self.stickingStartTime = 0
				self.lastEnemyHealth = nil
				self.lastHealthChangeTime = 0
				self.targetFloor = nil
				self.inKnifeRangeNow = false
				self.forceDescent = false
				self.killActivated = false
				self.validFrames = 0
				self.lastSetCFrame = nil
				self.triggerStart = nil
				self.bobTime = 0
				if lostTarget then
					self.lastStickTarget = nil
				end
			else
				self:StickToTarget(myRoot, target, dt or 0)
				return
			end
		end

		self:ApproachTarget(myRoot, target, dt or 0)
	end

	function KillAll:Start()
		if self.running then
			return
		end

		self.running = true
		self.swingAccumulator = 0
		self.auraAccumulator = 0
		self.sticking = false
		self.stickingStartTime = 0
		self.lastEnemyHealth = nil
		self.lastHealthChangeTime = 0
		self.lastTargetSeenTime = 0
		self.currentTarget = nil
		self.lockedTargetPlayer = nil
		self.lastStickTarget = nil
		self.lastStickTargetHum = nil
		self.hiding = false
		self.hidingUntil = 0
		self.targetFloor = nil
		self.targetFloorY = nil
		self.lastFloorTarget = nil
		self.floorCheckTime = 0
		self.triggerStart = nil
		self.inKnifeRangeNow = false
		self.forceDescent = false
		self.jitterSide = 1
		self.jitterCurrent = 0
		self.jitterNextSwitch = 0
		self.lastSetCFrame = nil
		self.validFrames = 0
		self.killActivated = false
		self.bobTime = 0
		local myRoot = self:GetRoot(player)
		if myRoot then
			local params = RaycastParams.new()
			params.FilterType = Enum.RaycastFilterType.Exclude
			params.FilterDescendantsInstances = { player.Character }
			local origin = myRoot.Position + Vector3.new(0, 5, 0)
			local result = workspace:Raycast(origin, Vector3.new(0, -500, 0), params)
			if result then
				self.safePosition = Vector3.new(myRoot.Position.X, result.Position.Y + 3, myRoot.Position.Z)
			else
				self.safePosition = myRoot.Position
			end
		else
			self.safePosition = nil
		end

		self.stepAcc = 0
		self.connections:Add(Session.Connect(RunService.Stepped, function(_, dt)
			if not self.running then
				return
			end

			if dt > KILLALL_MAX_DT then
				dt = KILLALL_MAX_DT
			end

			self.stepAcc = math.min((self.stepAcc or 0) + dt, KILLALL_MAX_DT)
			local steps = 0
			while self.running and self.stepAcc >= KILLALL_SUBSTEP and steps < KILLALL_MAX_SUBSTEPS do
				self.stepAcc = self.stepAcc - KILLALL_SUBSTEP
				steps = steps + 1
				self:Update(KILLALL_SUBSTEP)
			end
		end))

		self.connections:Add(Session.Connect(player.CharacterAdded, function()
			table.clear(self.savedCollisions)
			self.sticking = false
			self.safePosition = nil
			self.stickingStartTime = 0
			self.lastEnemyHealth = nil
			self.lastHealthChangeTime = 0
			self.lastTargetSeenTime = 0
			self.currentTarget = nil
			self.lockedTargetPlayer = nil
			self.lastStickTarget = nil
			self.lastStickTargetHum = nil
			self.hiding = false
			self.hidingUntil = 0
			self.targetFloor = nil
			self.targetFloorY = nil
			self.lastFloorTarget = nil
			self.floorCheckTime = 0
			self.triggerStart = nil
			self.inKnifeRangeNow = false
			self.forceDescent = false
			self.jitterSide = 1
			self.jitterCurrent = 0
			self.jitterNextSwitch = 0
			self.lastSetCFrame = nil
			self.validFrames = 0
			self.killActivated = false
			self.bobTime = 0
		end))
	end

	function KillAll:Stop()
		if not self.running then
			return
		end

		local myRoot = self:GetRoot(player)
		if myRoot and self.safePosition then
			pcall(function()
				myRoot.CFrame = CFrame.new(self.safePosition)
				myRoot.AssemblyLinearVelocity = Vector3.zero
				myRoot.AssemblyAngularVelocity = Vector3.zero
			end)
		end

		self.running = false
		self.connections:Cleanup()
		self.connections = ConnectionManager.new()


		self:ResetState()
		self.currentTarget = nil
		self.lockedTargetPlayer = nil
		self.lastStickTarget = nil
		self.lastStickTargetHum = nil
		self.hiding = false
		self.hidingUntil = 0
		self.inKnifeRangeNow = false
		self.forceDescent = false
		self.killActivated = false
		self.targetFloorY = nil
		self.lastFloorTarget = nil
	end

KillAllInstance = KillAll.new()

end

Tabs.KillAll:Section({ Title = "Kill All", Icon = "triangle-alert" })

UIElements.TogKillAll = Persist.Control(Tabs.KillAll, "Toggle", "TogKillAll", {
	Title = "Kill All",
	Value = false,
	Callback = function(Value)
		KillAllEnabled = Value
		if nexvyrRefreshTargetMonitor then
			nexvyrRefreshTargetMonitor()
		end

		if Value then
			KillAllInstance:Start()
		else
			KillAllInstance:Stop()
		end
	end
}, function()
	return KillAllEnabled
end)

Tabs.KillAll:Section({ Title = "Hitbox Expander", Icon = "package" })

UIElements.TogHitbox = Persist.Control(Tabs.KillAll, "Toggle", "TogHitbox", {
	Title = "Enable hitbox",
	Value = false,
	Callback = function(Value)
		hitboxEnabled = Value
		if nexvyrRefreshTargetMonitor then
			nexvyrRefreshTargetMonitor()
		end

		if Value then
			nexvyrStartHitboxWorker()
		else
			limpiarHitboxes()
		end
	end
}, function()
	return hitboxEnabled
end)

UIElements.TogHitboxInvisible = Persist.Control(Tabs.KillAll, "Toggle", "TogHitboxInvisible", {
	Title = "Hitbox Invisible",
	Value = false,
	Callback = function(Value)
		hitboxInvisible = Value
	end
}, function()
	return hitboxInvisible
end)

UIElements.SliHitboxSize = Persist.Control(Tabs.KillAll, "Slider", "SliHitboxSize", {
	Title = "Hitbox size",
	Step = 0.5,
	Value = { Min = 3.0, Max = 32.5, Default = 30.5 },
	Callback = function(v)
		hitboxSize = math.clamp(v, 3, 32.5)
	end
}, function()
	return hitboxSize
end)

UIElements.ColHitbox = Persist.Control(Tabs.KillAll, "Color", "ColHitbox", {
	Title = "Hitbox color",
	Default = Color3.fromRGB(255, 0, 0),
	Callback = function(c)
		hitboxColor = c
	end
}, function()
	return hitboxColor
end, function(c)
	hitboxColor = c
end)


Tabs.Invisible:Section({ Title = "Invisible", Icon = "ghost" })

UIElements.TogInvisible = Persist.Control(Tabs.Invisible, "Toggle", "TogInvisible", {
	Title = "Invisible",
	Value = false,
	Callback = function(Value)
		InvisibilityActive = Value == true
		if nexvyrSetInvisibleWorker then
			nexvyrSetInvisibleWorker(Value)
		end
	end
}, function()
	return InvisibilityActive
end)

do
	local invisState = {
		Enabled = false,
		Session = 0,
		Character = nil,
		Root = nil,
		Humanoid = nil,
		Pending = nil,
		OriginalTransparency = {},
		HeartbeatConnection = nil,
		SteppedConnection = nil,
		DescendantConnection = nil,
		CharacterAddedConnection = nil,
		CharacterRemovingConnection = nil,
		RenderBound = false
	}
	local invisRenderName = "NexvyrVisibilityRestore_" .. HttpService:GenerateGUID(false)

	local function isAlive(character)
		local humanoid = character and character:FindFirstChildOfClass("Humanoid")
		return humanoid ~= nil and humanoid.Health > 0
	end

	local function restorePosition()
		local pending = invisState.Pending
		invisState.Pending = nil
		if not pending then
			return
		end

		if pending.Root.Parent then
			pending.Root.CFrame = pending.CFrame
		end

		if pending.Humanoid.Parent then
			pending.Humanoid.CameraOffset = pending.CameraOffset
		end
	end

	local function modifyPart(part)
		if not part:IsA("BasePart") or part.Transparency ~= 0 then
			return
		end

		local original = invisState.OriginalTransparency
		if original[part] ~= nil then
			return
		end

		original[part] = part.Transparency
		part.Transparency = 0.5
	end

	local function restoreTransparency()
		if invisState.DescendantConnection then
			invisState.DescendantConnection:Disconnect()
			invisState.DescendantConnection = nil
		end

		for part, transparency in pairs(invisState.OriginalTransparency) do
			if part.Parent and part.Transparency == 0.5 then
				part.Transparency = transparency
			end

			invisState.OriginalTransparency[part] = nil
		end
	end

	local function stopCharacter()
		if invisState.HeartbeatConnection then
			invisState.HeartbeatConnection:Disconnect()
			invisState.HeartbeatConnection = nil
		end

		if invisState.SteppedConnection then
			invisState.SteppedConnection:Disconnect()
			invisState.SteppedConnection = nil
		end

		if invisState.RenderBound then
			pcall(function()
				Session.Unbind(invisRenderName)
			end)
			invisState.RenderBound = false
		end

		restorePosition()
		restoreTransparency()
		invisState.Character = nil
		invisState.Root = nil
		invisState.Humanoid = nil
	end

	nexvyrInvisRestore = restorePosition

	local function updatePosition()
		if not invisState.Enabled or invisState.Pending then
			return
		end

		local root, humanoid = invisState.Root, invisState.Humanoid
		if not root or not humanoid or not root.Parent or not humanoid.Parent
			or player.Character ~= invisState.Character or not isAlive(invisState.Character) or root.Anchored then
			return
		end

		local originalCFrame = root.CFrame
		local displacedCFrame = originalCFrame + Vector3.new(0, 300, 0)
		invisState.Pending = {
			Root = root,
			Humanoid = humanoid,
			CFrame = originalCFrame,
			CameraOffset = humanoid.CameraOffset
		}
		root.CFrame = displacedCFrame
		humanoid.CameraOffset = displacedCFrame:ToObjectSpace(CFrame.new(originalCFrame.Position)).Position
	end

	local function bindCharacter(character, session)
		Session.Spawn(function()
			local root = character:FindFirstChild("HumanoidRootPart") or character:WaitForChild("HumanoidRootPart", 5)
			local humanoid = character:FindFirstChildOfClass("Humanoid") or character:WaitForChild("Humanoid", 5)
			if not invisState.Enabled or session ~= invisState.Session or player.Character ~= character
				or not root or not humanoid or not isAlive(character) then
				return
			end

			invisState.Character = character
			invisState.Root = root
			invisState.Humanoid = humanoid
			for _, descendant in ipairs(character:GetDescendants()) do
				modifyPart(descendant)
			end

			invisState.DescendantConnection = Session.Connect(character.DescendantAdded, function(descendant)
				if invisState.Enabled and invisState.Character == character then
					modifyPart(descendant)
				end
			end)

			local ok = pcall(function()
				Session.Bind(invisRenderName, Enum.RenderPriority.Camera.Value - 1, restorePosition)
			end)
			if not ok then
				stopCharacter()
				return
			end

			invisState.RenderBound = true
			invisState.SteppedConnection = Session.Connect(RunService.Stepped, restorePosition)
			invisState.HeartbeatConnection = Session.Connect(RunService.Heartbeat, updatePosition)
		end)
	end

	nexvyrSetInvisibleWorker = function(enabled)
		enabled = enabled == true
		if invisState.Enabled == enabled then
			return
		end

		invisState.Enabled = enabled
		invisState.Session += 1
		stopCharacter()
		if enabled then
			invisState.CharacterAddedConnection = Session.Connect(player.CharacterAdded, function(character)
				invisState.Session += 1
				stopCharacter()
				bindCharacter(character, invisState.Session)
			end)
			invisState.CharacterRemovingConnection = Session.Connect(player.CharacterRemoving, function(character)
				if invisState.Character == character then
					invisState.Session += 1
					stopCharacter()
				end
			end)
			if player.Character then
				bindCharacter(player.Character, invisState.Session)
			end
		else
			nexvyrInvisSettleUntil = os.clock() + 0.45
			if invisState.CharacterAddedConnection then
				invisState.CharacterAddedConnection:Disconnect()
				invisState.CharacterAddedConnection = nil
			end

			if invisState.CharacterRemovingConnection then
				invisState.CharacterRemovingConnection:Disconnect()
				invisState.CharacterRemovingConnection = nil
			end
		end
	end
end


Tabs.Tramposo:Section({ Title = "Cheats", Icon = "zap" })
local SPEED = 28.7
local JUMP_POWER = 45

do
	local remote = ReplicatedStorage:WaitForChild("MovementState", 3)
	local function notify(kind, on)
		if remote then
			remote:FireServer(kind, on)
		end
	end

	local MAX_VALUE = 45
	local MAX_DT = 0.1
	local SPEED_ACCEL = 16
	local SPEED_BRAKE = 22
	local JUMP_KICK = 0.35
	local JUMP_RISE = 16
	local JUMP_FALL = 8
	local FLY_ACCEL = 10
	local FLY_BRAKE = 13
	local FLY_TURN = 12
	local FLY_SPEED = 67
	local FLY_PITCH_DEAD = math.rad(15)
	local FLY_LEAN = 35
	local FLY_ROLL = 25
	local flyConn, speedConn, jumpConn, requestConn
	local noclipStepConn
	local flyVel = Vector3.zero
	local flyControls
	local flyPos, flyRoot
	local flyAutoRotate
	local speedVel = Vector3.zero
	local jumpVel = 0
	local jumpHeld = false
	local wallParams = RaycastParams.new()
	wallParams.FilterType = Enum.RaycastFilterType.Exclude
	wallParams.RespectCanCollide = true
	local groundParams = RaycastParams.new()
	groundParams.FilterType = Enum.RaycastFilterType.Exclude

	local FIXED_DT = 1 / 120
	local FLY_DT = 1 / 350
	local JUMP_DT = 1 / 350
	local INF_JUMP_BOOST = 1.6
	local SPEED_DT = 1 / 350
	local function makeAccumulator(fn, step)
		step = step or FIXED_DT
		local maxSteps = math.floor(MAX_DT / step) + 1
		local acc = 0
		return function(dt)
			acc = math.min(acc + dt, MAX_DT)
			local n = 0
			while acc >= step and n < maxSteps do
				acc = acc - step
				n = n + 1
				fn(step)
			end
		end
	end

	local function getChar()
		local c = player.Character
		if not c then
			return
		end

		return c:FindFirstChildOfClass("Humanoid"), c:FindFirstChild("HumanoidRootPart")
	end

	local function cancelFall(root)
		local v = root.AssemblyLinearVelocity
		if v.Y < 0 then
			root.AssemblyLinearVelocity = Vector3.new(v.X, 0, v.Z)
		end
	end

	local function slideStep(root, step)
		local len = step.Magnitude
		if len < 0.0001 then
			return step
		end

		wallParams.FilterDescendantsInstances = { root.Parent }
		local hit = workspace:Raycast(root.Position, step.Unit * (len + 1.6), wallParams)
		if hit and hit.Normal.Y < 0.7 then
			local into = step:Dot(hit.Normal)
			if into < 0 then
				return step - hit.Normal * into
			end
		end

		return step
	end

	local function SetSpeed(state)
		if speedConn then
			speedConn:Disconnect()
			speedConn = nil
		end

		speedVel = Vector3.zero
		if not state then
			return
		end

		local tick = makeAccumulator(function(dt)
			local hum, root = getChar()
			if not hum or not root or hum.Health <= 0 or flyConn or hum.Sit then
				speedVel = Vector3.zero
				return
			end

			local extra = math.max(SPEED - hum.WalkSpeed, 0)
			local target = hum.MoveDirection * extra
			local moving = target.Magnitude > 0.01
			local rate = moving and SPEED_ACCEL or SPEED_BRAKE
			speedVel = speedVel:Lerp(target, 1 - math.exp(-rate * dt))
			if speedVel.Magnitude < 0.05 then
				if not moving then
					speedVel = Vector3.zero
				end

				return
			end

			root.CFrame = root.CFrame + slideStep(root, speedVel * dt)
		end, SPEED_DT)
		speedConn = Session.Connect(RunService.Stepped, function(_, dt)
			if nexvyrInvisRestore then
				nexvyrInvisRestore()
			end
			tick(dt)
		end)
	end

	local function SetInfJump(state)
		if jumpConn then
			jumpConn:Disconnect()
			jumpConn = nil
		end

		if requestConn then
			requestConn:Disconnect()
			requestConn = nil
		end

		jumpHeld = false
		jumpVel = 0
		if not state then
			return
		end

		requestConn = Session.Connect(UserInputService.JumpRequest, function()
			jumpHeld = true
			jumpVel = math.max(jumpVel, JUMP_POWER * JUMP_KICK)
		end)

		local tick = makeAccumulator(function(dt)
			local hum, root = getChar()
			if not hum or not root or hum.Health <= 0 or flyConn then
				jumpVel = 0
				return
			end

			local held = UserInputService:IsKeyDown(Enum.KeyCode.Space) or hum.Jump
			if jumpHeld and not held then
				jumpHeld = false
			end

			local target = jumpHeld and JUMP_POWER or 0
			local rate = jumpHeld and JUMP_RISE or JUMP_FALL
			jumpVel = jumpVel + (target - jumpVel) * (1 - math.exp(-rate * dt))
			if jumpVel > 0.5 then
				root.CFrame = root.CFrame + Vector3.new(0, jumpVel * dt * INF_JUMP_BOOST, 0)
				cancelFall(root)
			end
		end, JUMP_DT)
		jumpConn = Session.Connect(RunService.Stepped, function(_, dt)
			tick(dt)
		end)
	end

	local function flyMoveVector()
		if flyControls == nil then
			flyControls = false
			pcall(function()
				local ps = player:FindFirstChild("PlayerScripts") or player:WaitForChild("PlayerScripts", 2)
				local pm = ps and (ps:FindFirstChild("PlayerModule") or ps:WaitForChild("PlayerModule", 2))
				if pm then
					flyControls = require(pm):GetControls()
				end
			end)
		end

		if flyControls then
			local ok, v = pcall(function()
				return flyControls:GetMoveVector()
			end)

			if ok and typeof(v) == "Vector3" then
				return v
			end
		end

		local function k(code)
			return UserInputService:IsKeyDown(code) and 1 or 0
		end

		return Vector3.new(k(Enum.KeyCode.D) - k(Enum.KeyCode.A), 0, k(Enum.KeyCode.S) - k(Enum.KeyCode.W))
	end

	local flyAnimateWas = nil
	local noclipSaved = setmetatable({}, { __mode = "k" })

	local function restoreNoclipCollisions()
		for part, value in pairs(noclipSaved) do
			if part.Parent then
				pcall(function()
					part.CanCollide = value
				end)
			end

			noclipSaved[part] = nil
		end
	end

	local function SetFly(state)
		if flyConn then
			flyConn:Disconnect()
			flyConn = nil
		end

		flyVel = Vector3.zero
		flyPos, flyRoot = nil, nil
		local char0 = player.Character
		local hum0 = char0 and char0:FindFirstChildOfClass("Humanoid")
		if hum0 then
			pcall(function()
				hum0.PlatformStand = false
				if flyAutoRotate ~= nil then
					hum0.AutoRotate = flyAutoRotate
				end
			end)
		end

		local animate0 = char0 and char0:FindFirstChild("Animate")
		if animate0 and flyAnimateWas ~= nil then
			pcall(function()
				animate0.Disabled = flyAnimateWas
			end)
		end

		flyAutoRotate = nil
		flyAnimateWas = nil
		if not state then
			return
		end

		local tick = makeAccumulator(function(dt)
			local hum, root = getChar()
			local cam = workspace.CurrentCamera
			if not hum or not root or not cam or hum.Health <= 0 then
				return
			end

			if root ~= flyRoot or not flyPos or (root.Position - flyPos).Magnitude > 12 then
				flyRoot = root
				flyPos = root.Position
				flyVel = Vector3.zero
			end

			local mv = flyMoveVector()
			local cf = cam.CFrame
			local dir = cf.RightVector * mv.X + cf.LookVector * -mv.Z
			local up = (UserInputService:IsKeyDown(Enum.KeyCode.Space) or hum.Jump) and 1 or 0
			local down = (UserInputService:IsKeyDown(Enum.KeyCode.LeftShift) or UserInputService:IsKeyDown(Enum.KeyCode.Q)) and 1 or 0
			dir = dir + Vector3.new(0, up - down, 0)
			local target = Vector3.zero
			if dir.Magnitude > 0.01 then
				target = dir.Unit * FLY_SPEED
			end

			local rate = target.Magnitude > 0.01 and FLY_ACCEL or FLY_BRAKE
			flyVel = flyVel:Lerp(target, 1 - math.exp(-rate * dt))
			if flyVel.Magnitude < 0.02 and target.Magnitude < 0.01 then
				flyVel = Vector3.zero
			end

			flyPos = flyPos + flyVel * dt
			local look = cf.LookVector
			local flat = Vector3.new(look.X, 0, look.Z)
			if flat.Magnitude < 0.01 then
				flat = Vector3.new(cf.UpVector.X, 0, cf.UpVector.Z)
			end

			local yaw = CFrame.lookAt(Vector3.zero, flat.Unit)
			local camPitch = math.asin(math.clamp(look.Y, -1, 1))
			local pitch = math.sign(camPitch) * math.max(math.abs(camPitch) - FLY_PITCH_DEAD, 0)
			pitch = math.clamp(pitch, -math.rad(FLY_LEAN), math.rad(FLY_LEAN))
			local localVel = yaw:VectorToObjectSpace(flyVel)
			local roll = -math.clamp(localVel.X / math.max(FLY_SPEED, 1), -1, 1) * math.rad(FLY_ROLL)
			local goalRot = yaw.Rotation * CFrame.Angles(pitch, 0, roll)
			local rot = root.CFrame.Rotation:Lerp(goalRot, 1 - math.exp(-FLY_TURN * dt))
			root.CFrame = CFrame.new(flyPos) * rot
			root.AssemblyLinearVelocity = Vector3.zero
			root.AssemblyAngularVelocity = Vector3.zero
		end, FLY_DT)

		flyConn = Session.Connect(RunService.Heartbeat, function(dt)
			local hum = getChar()
			local char = player.Character
			if hum and char then
				if flyAutoRotate == nil then
					flyAutoRotate = hum.AutoRotate
				end

				hum.AutoRotate = false
				hum.PlatformStand = true
				local animate = char:FindFirstChild("Animate")
				if animate then
					if flyAnimateWas == nil then
						flyAnimateWas = animate.Disabled
					end

					animate.Disabled = true
				end

				local animator = hum:FindFirstChildOfClass("Animator")
				if animator then
					for _, track in ipairs(animator:GetPlayingAnimationTracks()) do
						pcall(function()
							track:Stop(0)
						end)
					end
				end
			end

			tick(dt)
		end)
	end

	local function SetNoclip(state)
		if noclipStepConn then
			noclipStepConn:Disconnect()
			noclipStepConn = nil
		end

		restoreNoclipCollisions()
		if not state then
			return
		end

		local noclipCache, noclipCacheChar, noclipCacheTime = {}, nil, 0
		noclipStepConn = Session.Connect(RunService.Stepped, function()
			local char = player.Character
			if not char then
				return
			end

			local now = os.clock()
			if char ~= noclipCacheChar or now - noclipCacheTime >= 1 then
				noclipCacheChar = char
				noclipCacheTime = now
				table.clear(noclipCache)
				for _, part in ipairs(char:GetDescendants()) do
					if part:IsA("BasePart") then
						noclipCache[#noclipCache + 1] = part
					end
				end
			end

			for _, part in ipairs(noclipCache) do
				if part.Parent and part.CanCollide then
					if noclipSaved[part] == nil then
						noclipSaved[part] = true
					end

					part.CanCollide = false
				end
			end
		end)
	end

	UIElements.TogSpeed = Persist.Control(Tabs.Tramposo, "Toggle", "TogSpeed", {
		Title = "Speed",
		Value = false,
		Callback = function(state)
			SetSpeed(state)
			notify("Speed", state)
		end
	}, function()
		return speedConn ~= nil
	end)

	UIElements.SliSpeed = Persist.Control(Tabs.Tramposo, "Slider", "SliSpeed", {
		Title = "Speed adjust",
		Step = 1,
		Value = { Min = 0, Max = MAX_VALUE, Default = 29 },
		Callback = function(v)
			SPEED = math.clamp(v, 0, MAX_VALUE)
		end
	}, function()
		return SPEED
	end)

	UIElements.TogInfJump = Persist.Control(Tabs.Tramposo, "Toggle", "TogInfJump", {
		Title = "Infinite jump",
		Value = false,
		Callback = function(state)
			SetInfJump(state)
			notify("Jump", state)
		end
	}, function()
		return jumpConn ~= nil
	end)

	UIElements.SliJumpPower = Persist.Control(Tabs.Tramposo, "Slider", "SliJumpPower", {
		Title = "Jump adjust",
		Step = 1,
		Value = { Min = 0, Max = MAX_VALUE, Default = 45 },
		Callback = function(v)
			JUMP_POWER = math.clamp(v, 0, MAX_VALUE)
		end
	}, function()
		return JUMP_POWER
	end)

	UIElements.TogFly = Persist.Control(Tabs.Tramposo, "Toggle", "TogFly", {
		Title = "Fly",
		Value = false,
		Callback = function(state)
			SetFly(state)
		end
	}, function()
		return flyConn ~= nil
	end)

	UIElements.SliFly = Persist.Control(Tabs.Tramposo, "Slider", "SliFly", {
		Title = "Fly speed",
		Step = 1,
		Value = { Min = 0, Max = 67, Default = 67 },
		Callback = function(v)
			FLY_SPEED = math.clamp(v, 0, 67)
		end
	}, function()
		return FLY_SPEED
	end)

	UIElements.TogNoclip = Persist.Control(Tabs.Tramposo, "Toggle", "TogNoclip", {
		Title = "Noclip",
		Value = false,
		Callback = function(state)
			SetNoclip(state)
		end
	}, function()
		return noclipStepConn ~= nil
	end)
end


do
	Tabs.Farm:Section({ Title = "Event farm", Icon = "gift" })
	getgenv().AutoEventFarm = false
	local nexvyrFarmSession = 0
	local Networking = ReplicatedStorage:FindFirstChild("Packages") and ReplicatedStorage.Packages:FindFirstChild("Networking")
	local RemoteFarm = Networking and Networking:FindFirstChild("RE/Events/CollectEventSpawnable")
	UIElements.TogAutoFarmEvent = Persist.Control(Tabs.Farm, "Toggle", "TogAutoFarmEvent", {
		Title = "Auto farm event",
		Callback = function(s)
			getgenv().AutoEventFarm = s
			nexvyrFarmSession += 1
			local session = nexvyrFarmSession
			if s then
				Session.Spawn(function()
					while getgenv().AutoEventFarm and session == nexvyrFarmSession do
						pcall(function()
							if RemoteFarm then
								RemoteFarm:FireServer()
							else
								Networking = ReplicatedStorage:FindFirstChild("Packages") and ReplicatedStorage.Packages:FindFirstChild("Networking")
								RemoteFarm = Networking and Networking:FindFirstChild("RE/Events/CollectEventSpawnable")
							end
						end)

						local char = player.Character
						local hrp = char and char:FindFirstChild("HumanoidRootPart")
						if hrp then
							local container = workspace:FindFirstChild("SpawnablesClient")
							if container then
								for _, obj in ipairs(container:GetChildren()) do
									if not getgenv().AutoEventFarm or session ~= nexvyrFarmSession then
										break
									end

									local touchPart = obj:FindFirstChild("Touch")
									if touchPart then
										pcall(function()
											firetouchinterest(hrp, touchPart, 0)
											firetouchinterest(hrp, touchPart, 1)
										end)
									end
								end
							end
						end

						task.wait(0.05)
					end
				end)
			end
		end
	}, function()
		return getgenv().AutoEventFarm == true
	end)
end


local PadZoneConfig = {
	["Right Platforms"] = {
		["1v1"] = { ZoneName = "PadZone1", MainPad = "Pad1", AltPad = "Pad2" },
		["2v2"] = { ZoneName = "PadZone2", MainPad = "Pad1", AltPad = "Pad2" },
		["3v3"] = { ZoneName = "PadZone3", MainPad = "Pad1", AltPad = "Pad2" },
		["4v4"] = { ZoneName = "PadZone4", MainPad = "Pad1", AltPad = "Pad2" }
	}, ["Left Platforms"] = {
		["1v1"] = { ZoneName = "PadZone5", MainPad = "Pad1", AltPad = "Pad2" },
		["2v2"] = { ZoneName = "PadZone6", MainPad = "Pad1", AltPad = "Pad2" },
		["3v3"] = { ZoneName = "PadZone7", MainPad = "Pad1", AltPad = "Pad2" },
		["4v4"] = { ZoneName = "PadZone8", MainPad = "Pad1", AltPad = "Pad2" }
	} }

AutoTeleportMainAlt = {}
AutoTeleportMainAlt.__index = AutoTeleportMainAlt

function AutoTeleportMainAlt.new()
	return setmetatable({
		Running = false,
		Connections = ConnectionManager.new(),
		Acc = 0,
		TickInterval = 0.5,
		ActiveRole = nil,
		DuelType = "1v1",
		PlatformRow = "Right Platforms",
		LastTeleport = 0,
		LastVote = 0,
		LastCancel = 0,
		TeleportCooldown = 0.5,
		VoteCooldown = 1,
		CancelCooldown = 1,
		VotedMap = nil,
		HighlightedPad = nil,
		PadColors = {},
	}, AutoTeleportMainAlt)
end

function AutoTeleportMainAlt:GetActiveRole()
	if self.ActiveRole == "Main" then
		return "Main"
	end

	if self.ActiveRole == "Alt" then
		return "Alt"
	end

	return nil
end

function AutoTeleportMainAlt:GetRoot()
	local char = player.Character
	if not char then
		return nil
	end

	local root = char:FindFirstChild("HumanoidRootPart")
	if root and root:IsA("BasePart") then
		return root
	end

	return nil
end

function AutoTeleportMainAlt:GetHumanoid()
	local char = player.Character
	return char and char:FindFirstChildOfClass("Humanoid") or nil
end

function AutoTeleportMainAlt:Attr(name)
	local v = player:GetAttribute(name)
	if typeof(v) == "string" and v ~= "" then
		return v
	end

	return nil
end

function AutoTeleportMainAlt:Snapshot()
	local gameAttr = self:Attr("Game")
	local mapAttr = self:Attr("Map")
	local char = player.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	local root = char and char:FindFirstChild("HumanoidRootPart")
	local alive = hum ~= nil and hum.Health > 0 and root ~= nil
	return {
		Game = gameAttr,
		Map = mapAttr,
		InGame = gameAttr ~= nil,
		InMap = gameAttr ~= nil and mapAttr ~= nil,
		Alive = alive
	}
end

function AutoTeleportMainAlt:IsOnMatch()
	local s = self:Snapshot()
	return s and s.InGame == true and s.InMap ~= true and s.Alive
end

function AutoTeleportMainAlt:ResolvePad(role)
	local rowConfig = PadZoneConfig[self.PlatformRow] or PadZoneConfig["Right Platforms"]
	local cfg = rowConfig[self.DuelType] or rowConfig["1v1"]
	local padZones = workspace:FindFirstChild("PadZones")
	if not padZones then
		return nil
	end

	local zone = padZones:FindFirstChild(cfg.ZoneName)
	if not zone then
		return nil
	end

	local padName = (role == "Alt") and cfg.AltPad or cfg.MainPad
	local holder = zone:FindFirstChild(padName)
	if not holder then
		return nil
	end

	local pad = holder:FindFirstChild("Pad")
	if pad and pad:IsA("BasePart") then
		return pad
	end

	return nil
end

function AutoTeleportMainAlt:IsOnPad(pad)
	if not pad then
		return false
	end

	local root = self:GetRoot()
	if not root then
		return false
	end

	local rel = pad.CFrame:PointToObjectSpace(root.Position)
	local half = pad.Size / 2
	return math.abs(rel.X) <= half.X + 0.5 and math.abs(rel.Z) <= half.Z + 0.5 and rel.Y >= - (half.Y + 6) and rel.Y <= half.Y + 14
end

function AutoTeleportMainAlt:MarkPad(pad, isAlt)
	if not pad then
		self:UnmarkPad();
		return
	end

	if self.HighlightedPad == pad then
		return
	end

	self:UnmarkPad()
	self.HighlightedPad = pad
	self.PadColors[pad] = { Color = pad.Color, Transparency = pad.Transparency }
	pcall(function()
		pad.Color = isAlt and Color3.fromRGB(255, 182, 193) or Color3.fromRGB(140, 100, 200)
		pad.Transparency = 0.5
	end)
end

function AutoTeleportMainAlt:UnmarkPad()
	if self.HighlightedPad and self.PadColors[self.HighlightedPad] then
		local pad = self.HighlightedPad
		local saved = self.PadColors[pad]
		pcall(function()
			if pad.Parent then
				pad.Color = saved.Color
				pad.Transparency = saved.Transparency
			end
		end)
	end

	self.HighlightedPad = nil
end

function AutoTeleportMainAlt:FindVoteRemote()
	local pkgs = ReplicatedStorage:FindFirstChild("Packages")
	local net = pkgs and pkgs:FindFirstChild("Networking")
	local r = net and net:FindFirstChild("RF/Voting/Vote")
	if r and r:IsA("RemoteFunction") then
		return r
	end

	return nil
end

function AutoTeleportMainAlt:FindVisibleMapVote()
	local pg = player:FindFirstChild("PlayerGui")
	local main = pg and pg:FindFirstChild("Main")
	local mv = main and main:FindFirstChild("MapVoting")
	local holder = mv and mv:FindFirstChild("VotingHolder")
	if not holder then
		return nil
	end

	for _, b in ipairs(holder:GetChildren()) do
		if b:IsA("ImageButton") and b.Visible and b.Name ~= "" then
			return b.Name
		end
	end

	return nil
end

function AutoTeleportMainAlt:VoteMap()
	local s = self:Snapshot()
	if not self:IsOnMatch() then
		return
	end

	if self.VotedMap == s.Game then
		return
	end

	local now = os.clock()
	if now - (self.LastVote or 0) < self.VoteCooldown then
		return
	end

	self.LastVote = now
	local target = self:FindVisibleMapVote()
	local rf = self:FindVoteRemote()
	if not (target and rf) then
		return
	end

	self.VotedMap = s.Game
	pcall(function()
		rf:InvokeServer(target)
	end)
end

function AutoTeleportMainAlt:FindSetStateRemote()
	local pkgs = ReplicatedStorage:FindFirstChild("Packages")
	local net = pkgs and pkgs:FindFirstChild("Networking")
	local r = net and net:FindFirstChild("RE/Match/SetStatePlr")
	if r and r:IsA("RemoteEvent") then
		return r
	end

	return nil
end

function AutoTeleportMainAlt:CancelQueue()
	local now = os.clock()
	if now - (self.LastCancel or 0) < self.CancelCooldown then
		return
	end

	local ev = self:FindSetStateRemote()
	if not ev then
		return
	end

	self.LastCancel = now
	pcall(function()
		ev:FireServer("REMOVE")
	end)
end

function AutoTeleportMainAlt:HideGameFrame()
	local pg = player:FindFirstChild("PlayerGui")
	local main = pg and pg:FindFirstChild("Main")
	local mgf = main and main:FindFirstChild("MainGameFrame")
	if mgf and mgf:IsA("GuiObject") then
		pcall(function()
			mgf.Visible = false
		end)
	end
end

function AutoTeleportMainAlt:HoldCenter()
	local hum = self:GetHumanoid()
	local root = self:GetRoot()
	if hum and root then
		pcall(function()
			hum:MoveTo(root.Position)
		end)
	end
end

function AutoTeleportMainAlt:Teleport(pad)
	if not pad then
		return
	end

	local root = self:GetRoot()
	local hum = self:GetHumanoid()
	if not (root and hum) then
		return
	end

	pcall(function()
		root.AssemblyAngularVelocity = Vector3.zero
		root.AssemblyLinearVelocity = Vector3.zero
		self:CancelQueue()
		self:HideGameFrame()
		hum:MoveTo(pad.Position)
	end)
end

function AutoTeleportMainAlt:Process()
	if not self.Running then
		return
	end

	local s = self:Snapshot()
	if s.InGame then
		self:UnmarkPad();
		self:HoldCenter();
		self:VoteMap();
		return
	end

	local role = self:GetActiveRole()
	if not role then
		self:UnmarkPad();
		return
	end

	local pad = self:ResolvePad(role)
	self:MarkPad(pad, role == "Alt")
	if not pad then
		return
	end

	if self:IsOnPad(pad) then
		return
	end

	local now = os.clock()
	if now - (self.LastTeleport or 0) < self.TeleportCooldown then
		return
	end

	self.LastTeleport = now
	self:Teleport(pad)
end

function AutoTeleportMainAlt:Kick()
	if self.Running then
		self:Process()
	end
end

function AutoTeleportMainAlt:Start()
	if self.Running then
		return
	end

	self.Running = true
	self.Acc = 0;
	self.LastTeleport = 0;
	self.LastVote = 0;
	self.LastCancel = 0
	self.Connections:Add(Session.Connect(player:GetAttributeChangedSignal("Game"), function()
		Session.Defer(function()
			if self.Running then
				self:Process()
			end
		end)
	end))

	self.Connections:Add(Session.Connect(player:GetAttributeChangedSignal("Map"), function()
		Session.Defer(function()
			if self.Running then
				self:Process()
			end
		end)
	end))

	self.Connections:Add(Session.Connect(player:GetAttributeChangedSignal("Team"), function()
		Session.Defer(function()
			if self.Running then
				self:Process()
			end
		end)
	end))

	self.Connections:Add(Session.Connect(RunService.Heartbeat, function(dt)
		if not self.Running then
			return
		end

		self.Acc = self.Acc + dt
		if self.Acc >= self.TickInterval then
			self.Acc = 0;
			self:Process()
		end
	end))

	self:Process()
end

function AutoTeleportMainAlt:Stop()
	if not self.Running then
		return
	end

	self.Running = false
	self.Connections:Cleanup()
	self.Connections = ConnectionManager.new()
	self:UnmarkPad()
	self.VotedMap = nil
end

AutoTeleportMainAltInstance = AutoTeleportMainAlt.new()
Tabs.RachaFarm:Section({ Title = "Auto Teleport Main/Alt", Icon = "map" })
local autoTPMainToggle, autoTPAltToggle

autoTPMainToggle = Persist.Control(Tabs.RachaFarm, "Toggle", "TogAutoTPMain", {
	Title = "Auto Teleport (Main)",
	Value = false,
	Callback = function(value)
		if value then
			AutoTeleportMainAltInstance.ActiveRole = "Main"
			if autoTPAltToggle then
				pcall(function()
					autoTPAltToggle:Set(false)
				end)
			end

			AutoTeleportMainAltInstance:Stop()
			AutoTeleportMainAltInstance:Start()
		else
			if AutoTeleportMainAltInstance.ActiveRole == "Main" then
				AutoTeleportMainAltInstance.ActiveRole = nil
				AutoTeleportMainAltInstance:Stop()
			end
		end
	end
}, function()
	return AutoTeleportMainAltInstance.ActiveRole == "Main"
end)

autoTPAltToggle = Persist.Control(Tabs.RachaFarm, "Toggle", "TogAutoTPAlt", {
	Title = "Auto Teleport (Alt)",
	Value = false,
	Callback = function(value)
		if value then
			AutoTeleportMainAltInstance.ActiveRole = "Alt"
			if autoTPMainToggle then
				pcall(function()
					autoTPMainToggle:Set(false)
				end)
			end

			AutoTeleportMainAltInstance:Stop()
			AutoTeleportMainAltInstance:Start()
		else
			if AutoTeleportMainAltInstance.ActiveRole == "Alt" then
				AutoTeleportMainAltInstance.ActiveRole = nil
				AutoTeleportMainAltInstance:Stop()
			end
		end
	end
}, function()
	return AutoTeleportMainAltInstance.ActiveRole == "Alt"
end)

UIElements.DropDuelType = Persist.Control(Tabs.RachaFarm, "Dropdown", "DropDuelType", {
	Title = "Duel type",
	Values = { "1v1", "2v2", "3v3", "4v4" },
	Value = "1v1",
	Callback = function(value)
		if PadZoneConfig["Right Platforms"][value] then
			AutoTeleportMainAltInstance.DuelType = value
		else
			AutoTeleportMainAltInstance.DuelType = "1v1"
		end

		AutoTeleportMainAltInstance:Kick()
	end
}, function()
	return AutoTeleportMainAltInstance.DuelType
end, function(v)
	if PadZoneConfig["Right Platforms"][v] then
		AutoTeleportMainAltInstance.DuelType = v
	end
end)

UIElements.DropPlatformRow = Persist.Control(Tabs.RachaFarm, "Dropdown", "DropPlatformRow", {
	Title = "Platform row",
	Values = { "Right Platforms", "Left Platforms" },
	Value = "Right Platforms",
	Callback = function(value)
		if PadZoneConfig[value] then
			AutoTeleportMainAltInstance.PlatformRow = value
		else
			AutoTeleportMainAltInstance.PlatformRow = "Right Platforms"
		end

		AutoTeleportMainAltInstance:Kick()
	end
}, function()
	return AutoTeleportMainAltInstance.PlatformRow
end, function(v)
	if PadZoneConfig[v] then
		AutoTeleportMainAltInstance.PlatformRow = v
	end
end)


do
	local TweenService = game:GetService("TweenService")
	local Debris = game:GetService("Debris")
	local EFFECTS_URL = "https://raw.githubusercontent.com/whirlpooI/Game-dmvs/refs/heads/main/Dmvs-Effects-Game.js"
	local FROSTBITE_BODY_COLOR = Color3.fromRGB(53, 124, 133)
	local DEFAULT_EFFECT = "SpiritOverload"

	local builders = nil
	local names = {}
	local loading = false

	local state = {
		enabled = false,
		selected = nil,
		wanted = nil,
		templates = {},
		pending = {},
		spawned = {},
		tracked = {},
		positions = {},
		posConns = ConnectionManager.newList(),
	}

	local function bodyPart(target, character)
		character = character or target.Character
		return character and character:FindFirstChild("HumanoidRootPart") or nil
	end

	local function savePosition(target, part)
		if part and part:IsA("BasePart") then
			state.positions[target] = {CFrame = part.CFrame, Time = os.clock()}
		end
	end

	local function untrack(target)
		local t = state.tracked[target]
		if not t then return end
		ConnectionManager.CleanupList(t.char)
		ConnectionManager.CleanupList(t.plr)
		ConnectionManager.CleanupList(t.death)
		state.tracked[target] = nil
		state.positions[target] = nil
	end

	local function track(target)
		if target == player or state.tracked[target] or not state.enabled then return end
		local t = {char = ConnectionManager.newList(), plr = ConnectionManager.newList(), death = ConnectionManager.newList()}
		state.tracked[target] = t

		local function bindCharacter(character)
			ConnectionManager.CleanupList(t.char)
			ConnectionManager.CleanupList(t.death)
			t.Character = character
			t.Part = bodyPart(target, character)
			t.Humanoid = nil
			if not character then return end

			local function snapshot()
				if t.Character ~= character then return end
				savePosition(target, bodyPart(target, character) or t.Part)
			end
			local function bindHumanoid(humanoid)
				if t.Humanoid == humanoid then return end
				ConnectionManager.CleanupList(t.death)
				t.Humanoid = humanoid
				if humanoid then
					t.death[1] = Session.Connect(humanoid.Died, snapshot)
					t.death[2] = Session.Connect(humanoid.HealthChanged, function(health)
						if health <= 0 then snapshot() end
					end)
					if humanoid.Health <= 0 then snapshot() end
				end
			end
			bindHumanoid(character:FindFirstChildOfClass("Humanoid"))
			if t.Part then snapshot() end
			t.char[1] = Session.Connect(character.ChildAdded, function(child)
				if child:IsA("Humanoid") then
					bindHumanoid(child)
				elseif child.Name == "HumanoidRootPart" then
					t.Part = child
					snapshot()
				end
			end)
			t.char[2] = Session.Connect(character.ChildRemoved, function(child)
				if child == t.Part then
					savePosition(target, child)
					t.Part = bodyPart(target, character)
				elseif child == t.Humanoid then
					bindHumanoid(nil)
				end
			end)
		end

		t.plr[1] = Session.Connect(target.CharacterAdded, bindCharacter)
		t.plr[2] = Session.Connect(target.CharacterRemoving, function(character)
			if t.Character ~= character then return end
			savePosition(target, bodyPart(target, character) or t.Part)
			bindCharacter(nil)
		end)
		if target.Character then bindCharacter(target.Character) end
	end

	local function getVictimCFrame(victim)
		local part = bodyPart(victim)
		if part and part:IsA("BasePart") then return part.CFrame end
		local snap = state.positions[victim]
		if snap and os.clock() - snap.Time <= 3 then return snap.CFrame end
		return nil
	end

	local function getTemplate(name)
		if state.templates[name] then return state.templates[name] end
		while loading do task.wait() end
		local builder = builders and builders[name]
		if type(builder) ~= "function" then return nil end
		if state.pending[name] then
			repeat task.wait() until not state.pending[name]
			return state.templates[name]
		end
		state.pending[name] = true
		local ok, result = pcall(builder)
		state.pending[name] = nil
		if not ok or typeof(result) ~= "Instance"
			or not (result:IsA("BasePart") or result:IsA("Model") or result:IsA("Folder")) then
			if ok and typeof(result) == "Instance" then result:Destroy() end
			return nil
		end
		state.templates[name] = result
		return result
	end

	local function freezeFrostbiteVictim(victim)
		if not state.enabled or state.selected ~= "Frostbite" then return end
		local character = victim and victim.Character
		if not character or character == player.Character
			or not character:IsDescendantOf(workspace) then return end
		for _, part in ipairs(character:GetDescendants()) do
			if part:IsA("BasePart") then
				local position = part.CFrame
				pcall(function()
					part.Anchored = true
					part.CanCollide = false
					part.CFrame = position
					if part.Name ~= "HumanoidRootPart" then
						part.Color = FROSTBITE_BODY_COLOR
						part.Material = Enum.Material.Ice
						part.MaterialVariant = ""
					end
				end)
			end
		end
	end

	local function spawnEffect(cf)
		if not state.enabled then return end
		local selected = state.selected
		local template = getTemplate(selected)
		if not template or not state.enabled then return end
		local ok, clone = pcall(function() return Session.Track(template:Clone()) end)
		if not ok or not clone then return end

		local holder = Session.New("Model")
		holder.Name = "DMVS_" .. selected .. "_Local"
		clone.Parent = holder

		local origin = clone:GetAttribute("DMVS_EffectOrigin")
		if typeof(origin) ~= "CFrame" then
			origin = CFrame.new()
			if clone:IsA("BasePart") then
				origin = clone.CFrame
			elseif clone:IsA("Model") then
				origin = clone:GetPivot()
			end
		end

		local descendants = holder:GetDescendants()
		local parts, unwanted, attached, component = {}, {}, {}, {}
		local joints, animations, effectObjects, animatorByModel = {}, {}, {}, {}
		for _, d in ipairs(descendants) do
			if d:IsA("LuaSourceContainer") then
				unwanted[#unwanted + 1] = d
			elseif d:IsA("BasePart") then
				parts[#parts + 1] = d
				component[d] = d
			end
		end
		for _, d in ipairs(unwanted) do d:Destroy() end
		if #parts == 0 then holder:Destroy() return end

		for _, d in ipairs(descendants) do
			if d:IsDescendantOf(holder) then
				if d:IsA("JointInstance") or d:IsA("WeldConstraint") then
					joints[#joints + 1] = d
				elseif d:IsA("Animation") and d:GetAttribute("DMVS_AutoPlay") == true
					and d.AnimationId ~= "" then
					animations[#animations + 1] = d
				elseif d:IsA("ParticleEmitter") or d:IsA("Sound") then
					effectObjects[#effectObjects + 1] = d
				end
				if d:IsA("Animator") then
					local model = d:FindFirstAncestorWhichIsA("Model")
					while model and model ~= holder do
						if not animatorByModel[model] then animatorByModel[model] = d end
						model = model:FindFirstAncestorWhichIsA("Model")
					end
				end
			end
		end

		local function findRoot(part)
			local parent = component[part]
			if not parent then return nil end
			while component[parent] ~= parent do
				component[parent] = component[component[parent]]
				parent = component[parent]
			end
			return parent
		end
		for _, joint in ipairs(joints) do
			local a, b = joint.Part0, joint.Part1
			if a and b and component[a] and component[b] then
				local ra, rb = findRoot(a), findRoot(b)
				if ra ~= rb then component[ra] = rb end
				attached[a] = true
				attached[b] = true
			end
		end
		local anchoredRoot = {}
		for _, part in ipairs(parts) do
			local root = findRoot(part)
			if attached[part] then
				local previous = anchoredRoot[root]
				if not previous or part.Name == "HumanoidRootPart"
					or (previous.Name ~= "HumanoidRootPart" and part.Name == "Body") then
					anchoredRoot[root] = part
				end
			end
		end
		for _, part in ipairs(parts) do
			part.Anchored = true
			part.CanCollide = false
			part.CanTouch = false
			part.CanQuery = false
			part.Massless = true
			part.CFrame = cf * origin:ToObjectSpace(part.CFrame)
		end
		for _, part in ipairs(parts) do
			part.Anchored = not attached[part] or anchoredRoot[findRoot(part)] == part
		end

		if not state.enabled then
			holder:Destroy()
			return
		end
		holder.Parent = workspace
		state.spawned[holder] = true

		local function alive()
			return state.spawned[holder] == true and holder.Parent ~= nil and state.enabled
		end

		local cleanupAfter = 6
		local fallbackAnimatorModel
		for _, d in ipairs(descendants) do
			if d:IsA("Model") and animatorByModel[d] then
				fallbackAnimatorModel = d
				break
			end
		end
		for _, animation in ipairs(animations) do
			local model = animation:FindFirstAncestorWhichIsA("Model")
			if not model or model == holder then model = fallbackAnimatorModel end
			local animator = model and animatorByModel[model]
			if animator then
				local success, animTrack = pcall(function() return animator:LoadAnimation(animation) end)
				if success and animTrack then
					pcall(function()
						animTrack.Priority = Enum.AnimationPriority.Action4
						animTrack.Looped = false
						animTrack:Play(0.1)
					end)
					cleanupAfter = math.max(cleanupAfter, 8)
					Session.Delay(8, function()
						pcall(function() animTrack:Stop(0.1) animTrack:Destroy() end)
					end)
				end
			end
		end

		if clone:GetAttribute("DMVS_EffectType") == "Rocket" then
			local rocket = clone:FindFirstChild("Rocket")
			local body = rocket and (rocket.PrimaryPart or rocket:FindFirstChild("Body"))
			if body and body:IsA("BasePart") then
				Session.Delay(0.45, function()
					if alive() and body.Parent then
						pcall(function()
							TweenService:Create(body,
							TweenInfo.new(1.3, Enum.EasingStyle.Quad, Enum.EasingDirection.In),
							{CFrame = body.CFrame + Vector3.new(0, 18, 0)}):Play()
						end)
					end
				end)
			end
		end

		for _, obj in ipairs(effectObjects) do
			if obj:IsA("ParticleEmitter") then
				obj.Enabled = false
				local count = obj:GetAttribute("EmitCount")
				if typeof(count) ~= "number" then
					local other = obj:GetAttribute("KillEffectEmitCount")
					count = typeof(other) == "number" and other or 10
				end
				local delaySeconds = obj:GetAttribute("EmitDelay")
				delaySeconds = typeof(delaySeconds) == "number" and math.max(0, delaySeconds) or 0
				local duration = obj:GetAttribute("EmitDuration")
				if typeof(duration) ~= "number" then
					duration = obj.Parent and obj.Parent.Name == "enable for 1s" and 1 or 0
				end
				duration = math.max(duration, 0)
				local scale = obj.TimeScale
				local beginScale = obj:GetAttribute("TimeScale_Start")
				local endScale = obj:GetAttribute("TimeScale_End")
				local scaleDuration = obj:GetAttribute("TimeScale_Duration")
				if typeof(beginScale) == "number" and beginScale > 0 then
					pcall(function() obj.TimeScale = beginScale end)
					scale = beginScale
				end
				local life = obj.Lifetime.Max / math.max(scale, 0.01)
				cleanupAfter = math.max(cleanupAfter, delaySeconds + duration + life + 1)
				Session.Delay(delaySeconds, function()
					if not alive() or not obj.Parent then return end
					if count > 0 then
						pcall(function() obj:Emit(math.ceil(count)) end)
					end
					if duration > 0 then
						pcall(function()
							obj.Rate = math.max(obj.Rate, 1)
							obj.Enabled = true
						end)
						Session.Delay(duration, function()
							if obj.Parent then obj.Enabled = false end
						end)
					end
					if typeof(endScale) == "number" and endScale > 0 and endScale ~= beginScale then
						if typeof(scaleDuration) == "number" and scaleDuration > 0 then
							pcall(function()
								TweenService:Create(obj,
								TweenInfo.new(scaleDuration, Enum.EasingStyle.Linear),
								{TimeScale = endScale}):Play()
							end)
						else
							pcall(function() obj.TimeScale = endScale end)
						end
					end
				end)
			elseif obj:IsA("Sound") and obj.SoundId ~= "" then
				local delaySeconds = obj:GetAttribute("PlayDelay")
				delaySeconds = typeof(delaySeconds) == "number" and math.max(0, delaySeconds) or 0
				Session.Delay(delaySeconds, function()
					if alive() and obj.Parent then
						pcall(function() obj:Play() end)
					end
				end)
				cleanupAfter = math.max(cleanupAfter, delaySeconds + 6)
			end
		end

		cleanupAfter = math.min(cleanupAfter, 30)
		Debris:AddItem(holder, cleanupAfter)
		Session.Delay(cleanupAfter, function()
			state.spawned[holder] = nil
		end)
	end

	local function stopEffects()
		ConnectionManager.CleanupList(state.posConns)
		for target in pairs(state.tracked) do untrack(target) end
		for holder in pairs(state.spawned) do
			pcall(function() holder:Destroy() end)
			state.spawned[holder] = nil
		end
		table.clear(state.positions)
	end

	local killConn, killPending, killRequest = nil, false, 0

	local function onKill(killer, victim)
		if killer ~= player or typeof(victim) ~= "Instance" or not victim:IsA("Player") then return end
		if not state.enabled then return end
		local cf = getVictimCFrame(victim)
		if state.selected == "Frostbite" then freezeFrostbiteVictim(victim) end
		if cf then pcall(spawnEffect, cf) end
	end

	local function syncKillEvent()
		if not state.enabled then
			killRequest += 1
			killPending = false
			if killConn then
				killConn:Disconnect()
				killConn = nil
			end
			return
		end
		if killConn or killPending then return end
		killRequest += 1
		local request = killRequest
		killPending = true
		Session.Spawn(function()
			while request == killRequest do
				local packages = ReplicatedStorage:FindFirstChild("Packages")
				local networking = packages and packages:FindFirstChild("Networking")
				local remote = networking and networking:FindFirstChild("RE/Combat/Killed")
				if remote and remote:IsA("RemoteEvent") then
					killConn = Session.Connect(remote.OnClientEvent, onKill)
					break
				end
				task.wait(1)
			end
			if request == killRequest then killPending = false end
		end)
	end

	local function setEnabled(value)
		value = value == true
		if state.enabled == value then return end
		state.enabled = value
		stopEffects()
		syncKillEvent()
		if not value then return end
		if state.selected then Session.Spawn(getTemplate, state.selected) end
		state.posConns[1] = Session.Connect(Players.PlayerAdded, track)
		state.posConns[2] = Session.Connect(Players.PlayerRemoving, untrack)
		for _, p in ipairs(Session.Players()) do track(p) end
	end

	local function selectEffect(option)
		if type(option) ~= "string" then return end
		state.wanted = option
		if builders and type(builders[option]) == "function" then
			state.selected = option
			if state.enabled then Session.Spawn(getTemplate, option) end
		end
	end

	Tabs.Efectos:Section({ Title = "Death effects", Icon = "wand-2" })

	UIElements.TogEfectos = Persist.Control(Tabs.Efectos, "Toggle", "TogEfectos", {
		Title = "Death effects",
		Value = false,
		Callback = setEnabled,
	}, function()
		return state.enabled
	end)

	UIElements.DropEfecto = Persist.Control(Tabs.Efectos, "Dropdown", "DropEfecto", {
		Title = "Effect",
		Values = { "Cargando..." },
		Value = "Cargando...",
		Callback = selectEffect,
	}, function()
		return state.selected
	end, selectEffect)

	Session.Spawn(function()
		loading = true
		local ok, loaded = pcall(function()
			return loadstring(game:HttpGet(EFFECTS_URL))()
		end)
		if ok and type(loaded) == "table" then
			local list = {}
			local only = {}
			for name, builder in pairs(loaded) do
				if type(name) == "string" and type(builder) == "function" then
					only[name] = builder
					list[#list + 1] = name
				end
			end
			table.sort(list, function(x, y)
				local lx, ly = x:lower(), y:lower()
				if lx == ly then return x < y end
				return lx < ly
			end)
			if #list > 0 then
				builders = only
				names = list
			end
		end
		loading = false

		if not builders then
			pcall(function()
				Window:Notify({ Title = "Effects", Content = "Could not load the effects.", Duration = 5 })
			end)
			pcall(function() UIElements.DropEfecto:Refresh({ "No disponible" }) end)
			return
		end

		local choice = state.wanted
		if not (choice and builders[choice]) then
			choice = table.find(names, DEFAULT_EFFECT) and DEFAULT_EFFECT or names[1]
		end
		state.selected = choice
		state.wanted = choice
		pcall(function() UIElements.DropEfecto:Refresh(names) end)
		pcall(function() UIElements.DropEfecto:Select(choice) end)
		if state.enabled then Session.Spawn(getTemplate, choice) end
	end)

	pcall(function()
		Session.Cleanups:Add(function()
			setEnabled(false)
			for name, template in pairs(state.templates) do
				pcall(function() template:Destroy() end)
				state.templates[name] = nil
			end
		end)
	end)
end


do
	local WORKER_URL = "https://openvisualconnections.luzx03929.workers.dev"
	local WORKER_KEY = "QUAH5kBueTfaxwxzzNDNRtMUJ4SrJQDB"
	local STAFF = { ["7duiii"] = "f", ["cilaniz"] = "f", ["josethy_y9"] = "m", ["ghudwq"] = "m" }
	local COLORS = {
		u = Color3.fromRGB(167, 243, 160),
		f = Color3.fromRGB(255, 182, 213),
		m = Color3.fromRGB(196, 165, 255)
	}
	local TAGS = { u = "[USERS]", f = "[FOUNDER]", m = "[MOD]" }
	local NAMES = { f = "Fundador", m = "Moderador" }
	local USER_INTERVAL = 60
	local ALERT_INTERVAL = 45
	local STAFF_INTERVAL = 45
	local myRole = STAFF[string.lower(player.Name)] or "u"
	local showFounder = true
	local showMod = true
	local paused = false
	local known = {}
	local serverIds = {}
	local visuals = {}
	local lateStaff = {}
	local nextBeat = 0

	local folder = Session.New("Folder")
	folder.Name = "NexvyrCreadores"
	folder.Parent = screenGui

	local function allowed(role)
		if role == "f" then
			return showFounder
		end

		if role == "m" then
			return showMod
		end

		return myRole ~= "u"
	end

	local function staffPresent()
		for _, other in ipairs(Session.Players()) do
			if other ~= player and STAFF[string.lower(other.Name)] then
				return true
			end
		end

		return false
	end

	local function clearVisual(id)
		local visual = visuals[id]
		if not visual then
			return
		end

		visuals[id] = nil
		pcall(function()
			visual.Highlight:Destroy()
		end)
		pcall(function()
			visual.Gui:Destroy()
		end)
	end

	local function buildVisual(id, role, target)
		local character = target.Character
		local head = character and (character:FindFirstChild("Head") or character:FindFirstChild("HumanoidRootPart"))
		if not character or not head then
			clearVisual(id)
			return
		end

		local visual = visuals[id]
		if visual and visual.Character == character and visual.Role == role
			and visual.Highlight.Parent and visual.Gui.Parent and visual.Gui.Adornee == head then
			return
		end

		clearVisual(id)
		local color = COLORS[role]
		local highlight = Session.New("Highlight")
		highlight.Name = "Creador_" .. tostring(id)
		highlight.FillColor = color
		highlight.OutlineColor = color
		highlight.FillTransparency = 0.65
		highlight.OutlineTransparency = 0.35
		highlight.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
		highlight.Adornee = character
		highlight.Parent = folder

		local gui = Session.New("BillboardGui")
		gui.Name = "Etiqueta_" .. tostring(id)
		gui.Adornee = head
		gui.AlwaysOnTop = true
		gui.LightInfluence = 0
		gui.ResetOnSpawn = false
		gui.Size = UDim2.fromOffset(120, 22)
		gui.StudsOffset = Vector3.new(0, 2.8, 0)
		gui.Parent = folder

		local label = Session.New("TextLabel")
		label.BackgroundTransparency = 1
		label.Size = UDim2.fromScale(1, 1)
		label.Font = Enum.Font.GothamBold
		label.TextSize = 14
		label.TextColor3 = color
		label.TextTransparency = 0.1
		label.TextStrokeTransparency = 0.4
		label.TextStrokeColor3 = Color3.new(0, 0, 0)
		label.Text = TAGS[role]
		label.Parent = gui

		visuals[id] = { Highlight = highlight, Gui = gui, Character = character, Role = role }
	end

	local function refresh()
		for id, role in pairs(known) do
			local target = Players:GetPlayerByUserId(id)
			if target and not paused and allowed(role) then
				buildVisual(id, role, target)
			else
				clearVisual(id)
			end
		end

		for id in pairs(visuals) do
			if not known[id] then
				clearVisual(id)
			end
		end
	end

	local function publishServerUsers()
		local n = 1
		for id in pairs(serverIds) do
			if id ~= player.UserId and Players:GetPlayerByUserId(id) then
				n = n + 1
			end
		end

		if nexvyrSetServerUsers then
			pcall(nexvyrSetServerUsers, n)
		end
	end

	local function beat()
		if paused or game.JobId == "" then
			return
		end

		local url = WORKER_URL .. "/h?i=" .. tostring(player.UserId)
		.. "&n=" .. HttpService:UrlEncode(player.Name)
		.. "&j=" .. game.JobId
		.. "&q=1"
		.. "&k=" .. WORKER_KEY

		local body = httpGet(url)
		if not body then
			return
		end

		local okDecode, data = pcall(function()
			return HttpService:JSONDecode(body)
		end)

		if not okDecode or type(data) ~= "table" or type(data.l) ~= "table" then
			return
		end

		local fresh = {}
		local ids = {}
		for _, entry in ipairs(data.l) do
			if type(entry) == "table" and type(entry[1]) == "number" then
				ids[entry[1]] = true
				if COLORS[entry[2]] and (myRole ~= "u" or entry[2] ~= "u") then
					fresh[entry[1]] = entry[2]
				end
			end
		end

		known = fresh
		serverIds = ids
		publishServerUsers()
	end

	local function interval()
		if myRole ~= "u" then
			return STAFF_INTERVAL
		end

		if staffPresent() then
			return ALERT_INTERVAL
		end

		return USER_INTERVAL
	end

	Tabs.Creadores:Section({ Title = "View creators", Icon = "crown" })

	UIElements.TogVerFundador = Persist.Control(Tabs.Creadores, "Toggle", "TogVerFundador", {
		Title = "View founder",
		Value = true,
		Callback = function(v)
			showFounder = v == true
			pcall(refresh)
		end
	}, function()
		return showFounder
	end)

	UIElements.TogVerMod = Persist.Control(Tabs.Creadores, "Toggle", "TogVerMod", {
		Title = "View moderators",
		Value = true,
		Callback = function(v)
			showMod = v == true
			pcall(refresh)
		end
	}, function()
		return showMod
	end)

	nexvyrCreadoresPause = function(state)
		paused = state == true
		if paused then
			for id in pairs(visuals) do
				clearVisual(id)
			end
		else
			nextBeat = 0
		end
	end

	Session.Connect(Players.PlayerAdded, function(other)
		if other ~= player and STAFF[string.lower(other.Name)] then
			lateStaff[other.UserId] = true
			nextBeat = math.min(nextBeat == 0 and math.huge or nextBeat, os.clock() + 9)
		end
	end)

	Session.Connect(Players.PlayerRemoving, function(other)
		known[other.UserId] = nil
		serverIds[other.UserId] = nil
		lateStaff[other.UserId] = nil
		clearVisual(other.UserId)
		publishServerUsers()
	end)

	Session.Spawn(function()
		task.wait(2 + math.random())
		while Session.Active and not Session.Closing do
			if os.clock() >= nextBeat then
				pcall(beat)
				nextBeat = os.clock() + interval() * (0.9 + math.random() * 0.2)
			end

			task.wait(2)
		end
	end)

	Session.Spawn(function()
		while Session.Active and not Session.Closing do
			pcall(refresh)
			task.wait(1)
		end
	end)

	pcall(function()
		Session.Cleanups:Add(function()
			paused = true
			for id in pairs(visuals) do
				clearVisual(id)
			end

			folder:Destroy()
			if Persist.TelaCleanup then
				pcall(Persist.TelaCleanup)
			end
		end)
	end)
end


do
	local TELA_TURN_SPEED = 45
	local TELA_SIDE_THRESHOLD = 0.35
	local TELA_BIND = "NexvyrTelaMovement"
	local tela = {
		Enabled = false,
		Character = nil,
		Humanoid = nil,
		Root = nil,
		RotationHumanoid = nil,
		PreviousAutoRotate = nil,
	}

	local function telaRestoreRotation()
		local humanoid = tela.RotationHumanoid
		if humanoid and humanoid.Parent and tela.PreviousAutoRotate ~= nil then
			humanoid.AutoRotate = tela.PreviousAutoRotate
		end

		tela.RotationHumanoid = nil
		tela.PreviousAutoRotate = nil
	end

	local function telaStep(dt)
		local character = player.Character
		if character ~= tela.Character then
			telaRestoreRotation()
			tela.Character = character
			tela.Humanoid = nil
			tela.Root = nil
		end

		if not character then
			return
		end

		if not tela.Humanoid or tela.Humanoid.Parent ~= character then
			telaRestoreRotation()
			tela.Humanoid = character:FindFirstChildOfClass("Humanoid")
		end

		if not tela.Root or tela.Root.Parent ~= character then
			telaRestoreRotation()
			tela.Root = character:FindFirstChild("HumanoidRootPart")
		end

		local humanoid = tela.Humanoid
		local root = tela.Root
		local currentCamera = workspace.CurrentCamera
		if not humanoid or not root or not currentCamera or humanoid.Health <= 0 or humanoid.Sit or humanoid.PlatformStand or root.Anchored then
			telaRestoreRotation()
			return
		end

		local movement = humanoid.MoveDirection
		local cameraRight = currentCamera.CFrame.RightVector
		local right = Vector3.new(cameraRight.X, 0, cameraRight.Z)
		if movement.Magnitude < 0.001 or right.Magnitude < 0.001 then
			telaRestoreRotation()
			return
		end

		right = right.Unit
		local side = movement:Dot(right)
		if math.abs(side) < TELA_SIDE_THRESHOLD then
			telaRestoreRotation()
			return
		end

		if tela.RotationHumanoid ~= humanoid then
			telaRestoreRotation()
			tela.RotationHumanoid = humanoid
			tela.PreviousAutoRotate = humanoid.AutoRotate
		end

		humanoid.AutoRotate = false
		local direction = side > 0 and right or -right
		local target = CFrame.lookAt(root.Position, root.Position + direction)
		local alpha = 1 - math.exp(-TELA_TURN_SPEED * math.max(dt, 0))
		root.CFrame = root.CFrame:Lerp(target, alpha)
	end

	local function telaSetEnabled(enabled)
		enabled = enabled == true
		if tela.Enabled == enabled then
			return
		end

		tela.Enabled = enabled
		if enabled then
			Session.Bind(TELA_BIND, Enum.RenderPriority.Character.Value + 1, telaStep)
		else
			pcall(function()
				Session.Unbind(TELA_BIND)
			end)

			telaRestoreRotation()
			tela.Character = nil
			tela.Humanoid = nil
			tela.Root = nil
		end
	end

	Persist.TelaCleanup = function()
		telaSetEnabled(false)
	end

	UIElements.TogAutoSave = Tabs.Configuraciones:Toggle({
		Title = "Auto-save config",
		Value = Persist.AutoSave,
		Callback = function(Value)
			Value = Value == true
			if Persist.AutoSave == Value then
				return
			end

			if not Value and Persist.AutoSave and Persist.Dirty then Persist.Save(true) end
			Persist.AutoSave = Value
			Persist.MarkDirty()
			Persist.Save(true)
		end
	})

	UIElements.TogTelaMov = Persist.Control(Tabs.Configuraciones, "Toggle", "TogTelaMov", {
		Title = "Cloth movement",
		Callback = function(Value)
			telaSetEnabled(Value == true)
		end
	}, function()
		return tela.Enabled
	end)

	do
		local colorArmas = { on = false, rainbow = false, objetivo = Color3.fromRGB(0, 170, 255) }
		local registroArmas = {}
		local marcadoArmas = setmetatable({}, { __mode = "k" })
		local trabajandoArma = false

		local function recordarArma(obj, prop)
			local props = marcadoArmas[obj]
			if not props then
				props = {}
				marcadoArmas[obj] = props
			end
			if props[prop] then
				return
			end
			props[prop] = true
			registroArmas[#registroArmas + 1] = { obj, prop, obj[prop] }
		end

		local function armasPropias()
			local lista = {}
			local contenedores = { player.Character or false, player:FindFirstChildOfClass("Backpack") or false }
			for _, contenedor in ipairs(contenedores) do
				if contenedor then
					for _, herramienta in ipairs(contenedor:GetChildren()) do
						local nombre = herramienta.Name
						local visualArma = contenedor == player.Character and (nombre:find("^GunPartsFolder") or nombre:find("^GunDisplay") or nombre:find("^KnifePartsFolder") or nombre:find("^KnifeDisplay"))
						if herramienta:IsA("Tool") or visualArma then
							lista[#lista + 1] = herramienta
						end
					end
				end
			end
			return lista
		end

		local function restaurarArmas()
			for i = #registroArmas, 1, -1 do
				local r = registroArmas[i]
				pcall(function()
					r[1][r[2]] = r[3]
				end)
				registroArmas[i] = nil
			end
			marcadoArmas = setmetatable({}, { __mode = "k" })
		end

		local function colorObjetivo()
			if colorArmas.rainbow then
				return Color3.fromHSV((os.clock() / 20) % 1, 1, 1)
			end
			return colorArmas.objetivo
		end

		local function trabajarArmas()
			if trabajandoArma then
				return
			end
			trabajandoArma = true
			Session.Spawn(function()
				while true do
					local dt = task.wait(0.05)
					if not (colorArmas.on or colorArmas.rainbow) then
						break
					end
					local alpha = 1 - math.exp(-1.5 * dt)
					local objetivo = colorObjetivo()
					for _, raiz in ipairs(armasPropias()) do
						local partes = raiz:GetDescendants()
						if raiz:IsA("BasePart") then
							table.insert(partes, 1, raiz)
						end
						for _, parte in ipairs(partes) do
							if parte:IsA("BasePart") then
								recordarArma(parte, "Color")
								parte.Color = parte.Color:Lerp(objetivo, alpha)
								if parte:IsA("MeshPart") then
									recordarArma(parte, "TextureID")
									parte.TextureID = ""
								end
							elseif parte:IsA("SurfaceAppearance") then
								recordarArma(parte, "Parent")
								parte.Parent = nil
							end
						end
					end
				end
				trabajandoArma = false
			end)
		end

		local function refrescarArmas()
			if colorArmas.on or colorArmas.rainbow then
				trabajarArmas()
			else
				restaurarArmas()
			end
		end

		UIElements.TogColorArmas = Persist.Control(Tabs.Configuraciones, "Toggle", "TogColorArmas", {
			Title = "Weapon colors",
			Callback = function(Value)
				colorArmas.on = Value == true
				refrescarArmas()
			end
		}, function()
			return colorArmas.on
		end)

		UIElements.ColArmas = Persist.Control(Tabs.Configuraciones, "Color", "ColArmas", {
			Title = "Select color",
			Default = colorArmas.objetivo,
			Callback = function(c)
				colorArmas.objetivo = c
			end
		}, function()
			return colorArmas.objetivo
		end, function(c)
			colorArmas.objetivo = c
		end)

		UIElements.TogArmaColores = Persist.Control(Tabs.Configuraciones, "Toggle", "TogArmaColores", {
			Title = "Weapon color",
			Callback = function(Value)
				colorArmas.rainbow = Value == true
				refrescarArmas()
			end
		}, function()
			return colorArmas.rainbow
		end)

		Session.Cleanups:Add(function()
			colorArmas.on = false
			colorArmas.rainbow = false
			restaurarArmas()
		end)
	end
end

do
	local WINDOW_KEY = Enum.KeyCode.LeftControl
	local windowOpen = true
	Session.Connect(UserInputService.InputBegan, function(input)
		if input.UserInputType ~= Enum.UserInputType.Keyboard then
			return
		end

		if input.KeyCode ~= WINDOW_KEY then
			return
		end

		if UserInputService:GetFocusedTextBox() then
			return
		end

		if pcall(function()
				Window:Toggle()
			end) then
			return
		end

		windowOpen = not windowOpen
		pcall(function()
			if windowOpen then
				Window:Open()
			else
				Window:Close()
			end
		end)
	end)
end

do
	local TeleportService = game:GetService("TeleportService")
	local ReplicatedStorage = game:GetService("ReplicatedStorage")
	local torn = false
	local started = false
	local saved = {}

	local frozen = false

	local function featureKeys()
		local keys = {}
		for _, key in ipairs(Persist.Order) do
			local prefix = string.sub(key, 1, 3)
			if prefix == "Tog" or prefix == "Gfx" then
				keys[#keys + 1] = key
			end
		end

		return keys
	end

	local function teardown()
		if torn then
			return
		end

		torn = true
		if not Persist.Loading then
			Persist.Loading = true
			frozen = true
		end

		for _, key in ipairs(featureKeys()) do
			local item = Persist.Items[key]
			local okGet, value = pcall(item.Get)
			if okGet and value == true then
				saved[key] = true
				pcall(item.Set, false)
			end
		end

		pcall(limpiarHitboxes)
		if nexvyrCreadoresPause then
			nexvyrCreadoresPause(true)
		end
		if Persist.TelaCleanup then
			pcall(Persist.TelaCleanup)
		end

		local aimCleanup = getgenv().__NexvyrDmvsAimCleanup
		if type(aimCleanup) == "function" then
			pcall(aimCleanup)
		end

		getgenv().NexvyrTargetPart = nil
	end

	local function restore()
		if not torn then
			return
		end

		torn = false
		started = false
		for _, key in ipairs(featureKeys()) do
			if saved[key] then
				pcall(Persist.Items[key].Set, true)
			end
		end

		table.clear(saved)
		if nexvyrCreadoresPause then
			nexvyrCreadoresPause(false)
		end

		if frozen then
			frozen = false
			Persist.Loading = false
		end
	end

	local packages = ReplicatedStorage:FindFirstChild("Packages")
	local networking = packages and packages:FindFirstChild("Networking")
	local matchmaking = networking and networking:FindFirstChild("RE/Matchmaking/Matchmaking")
	if matchmaking and matchmaking:IsA("RemoteEvent") then
		Session.Connect(matchmaking.OnClientEvent, function(action, payload)
			if action ~= "teleporting" or type(payload) ~= "table" then
				return
			end

			if payload.state == true then
				teardown()
				local job = game.JobId
				Session.Delay(30, function()
					if game.JobId == job and not started then
						restore()
					end
				end)
			elseif payload.state == false then
				restore()
			end
		end)
	end

	local portalConfiguration = workspace:FindFirstChild("Portal")
	local portalTrigger = portalConfiguration and portalConfiguration:FindFirstChild("TouchTrigger")
	if portalTrigger and portalTrigger:IsA("BasePart") and portalConfiguration:FindFirstChild("CheckForPro") then
		Session.Connect(portalTrigger.Touched, function(part)
			local character = player.Character
			if character and part:IsDescendantOf(character) then
				teardown()
				local job = game.JobId
				Session.Delay(20, function()
					if game.JobId == job and not started then
						restore()
					end
				end)
			end
		end)
	end

	Session.Connect(player.OnTeleport, function(teleportState)
		if teleportState == Enum.TeleportState.Failed then
			restore()
		elseif teleportState == Enum.TeleportState.RequestedFromServer
			or teleportState == Enum.TeleportState.Started
			or teleportState == Enum.TeleportState.WaitingForServer
			or teleportState == Enum.TeleportState.InProgress then
			started = true
			teardown()
		end
	end)

	Session.Connect(TeleportService.TeleportInitFailed, function(targetPlayer)
		if targetPlayer == player then
			restore()
		end
	end)
end


do
	local animationData = {
		["Old School"] = {
			Walk = 10921244891,
			Run = 10921240218,
			Jump = 10921242013,
			Fall = 10921241244,
			SwimIdle = 10921244018,
			Swim = 10921243048,
			Idle = 10921230744,
			Idle2 = 10921232093,
			Climb = 10921229866
		}, ["Adidas Sports"] = {
			Walk = 18537392113,
			Run = 18537384940,
			Jump = 18537380791,
			Fall = 18537367238,
			SwimIdle = 18537387180,
			Swim = 18537389531,
			Idle = 18537376492,
			Idle2 = 18537371272,
			Climb = 18537363391
		}, ["Adidas Community"] = {
			Walk = 122150855457006,
			Run = 82598234841035,
			Jump = 75290611992385,
			Fall = 98600215928904,
			SwimIdle = 109346520324160,
			Swim = 133308483266208,
			Idle = 122257458498464,
			Idle2 = 102357151005774,
			Climb = 88763136693023
		}, ["Adidas Aura"] = {
			Walk = 83842218823011,
			Run = 118320322718866,
			Jump = 109996626521204,
			Fall = 95603166884636,
			SwimIdle = 94922130551805,
			Swim = 134530128383903,
			Idle = 110211186840347,
			Idle2 = 114191137265065,
			Climb = 97824616490448
		}, ["Wicked Popular"] = {
			Walk = 92072849924640,
			Run = 72301599441680,
			Jump = 104325245285198,
			Fall = 121152442762481,
			Idle = 118832222982049,
			Idle2 = 76049494037641,
			SwimIdle = 113199415118199,
			Swim = 99384245425157,
			Climb = 131326830509784
		}, ["Elder"] = {
			Walk = 10921111375,
			Run = 10921104374,
			Jump = 10921107367,
			Fall = 10921105765,
			SwimIdle = 10921110146,
			Swim = 10921108971,
			Idle = 10921101664,
			Idle2 = 10921102574,
			Climb = 10921100400
		}, ["Zombie"] = {
			Walk = 10921355261,
			Run = 616163682,
			Jump = 10921351278,
			Fall = 10921350320,
			SwimIdle = 10921353442,
			Swim = 10921352344,
			Idle = 10921344533,
			Idle2 = 10921345304,
			Climb = 10921343576
		}, ["Mage"] = {
			Walk = 10921152678,
			Run = 10921148209,
			Jump = 10921149743,
			Fall = 10921148939,
			SwimIdle = 10921151661,
			Swim = 10921150788,
			Idle = 10921144709,
			Idle2 = 10921145797,
			Climb = 10921143404
		}, ["Catwalk Glam"] = {
			Walk = 109168724482748,
			Run = 81024476153754,
			Jump = 116936326516985,
			Fall = 92294537340807,
			SwimIdle = 98854111361360,
			Swim = 134591743181628,
			Idle = 133806214992291,
			Idle2 = 94970088341563,
			Climb = 119377220967554
		}, ["Astronaut"] = {
			Walk = 10921046031,
			Run = 10921039308,
			Jump = 10921042494,
			Fall = 10921040576,
			SwimIdle = 10921045006,
			Swim = 10921044000,
			Idle = 10921034824,
			Idle2 = 10921036806,
			Climb = 10921032124
		}, ['Wicked "Dancing Through Life"'] = {
			Walk = 73718308412641,
			Run = 135515454877967,
			Jump = 78508480717326,
			Fall = 78147885297412,
			SwimIdle = 129183123083281,
			Swim = 110657013921774,
			Idle = 92849173543269,
			Idle2 = 132238900951109,
			Climb = 129447497744818
		}, ["Werewolf"] = {
			Walk = 10921342074,
			Run = 10921336997,
			Fall = 10921337907,
			SwimIdle = 10921341319,
			Swim = 10921340419,
			Idle = 10921330408,
			Idle2 = 10921333667,
			Climb = 10921329322
		}, ["Superhero"] = {
			Walk = 10921298616,
			Run = 10921291831,
			Jump = 10921294559,
			Fall = 10921293273,
			SwimIdle = 10921297391,
			Swim = 10921295495,
			Idle = 10921288909,
			Idle2 = 10921290167,
			Climb = 10921286911
		}, ["Toy"] = {
			Walk = 10921312010,
			Run = 10921306285,
			Jump = 10921308158,
			Fall = 10921307241,
			SwimIdle = 10921310341,
			Swim = 10921309319,
			Idle = 10921301576,
			Climb = 10921300839
		}, ["No Boundaries"] = {
			Walk = 18747074203,
			Run = 18747070484,
			Jump = 18747069148,
			Fall = 18747062535,
			SwimIdle = 18747071682,
			Swim = 18747073181,
			Idle = 18747067405,
			Idle2 = 18747063918,
			Climb = 18747060903
		}, ["NFL"] = {
			Walk = 110358958299415,
			Run = 117333533048078,
			Jump = 119846112151352,
			Fall = 129773241321032,
			SwimIdle = 79090109939093,
			Swim = 132697394189921,
			Idle = 92080889861410,
			Idle2 = 74451233229259,
			Climb = 134630013742019
		}, ["Amazon Unboxed"] = {
			Walk = 90478085024465,
			Run = 134824450619865,
			Jump = 121454505477205,
			Fall = 94788218468396,
			SwimIdle = 129126268464847,
			Swim = 105962919001086,
			Idle = 98281136301627,
			Climb = 121145883950231
		}, ["Vampire"] = {
			Walk = 10921326949,
			Run = 10921320299,
			Jump = 10921322186,
			Fall = 10921321317,
			SwimIdle = 10921325443,
			Swim = 10921324408,
			Idle = 10921315373,
			Climb = 10921314188
		}, ["Ninja"] = {
			Walk = 656121766,
			Run = 656118852,
			Jump = 656117878,
			Fall = 656115606,
			SwimIdle = 656121397,
			Swim = 656119721,
			Idle = 656117400,
			Idle2 = 656118341,
			Climb = 656114359
		}, ["Robot"] = {
			Walk = 616095330,
			Run = 616091570,
			Jump = 616090535,
			Fall = 616087089,
			SwimIdle = 616094091,
			Swim = 616092998,
			Idle = 616088211,
			Idle2 = 616089559,
			Climb = 616086039
		}, ["Levitation"] = {
			Walk = 616013216,
			Run = 616010382,
			Jump = 616008936,
			Fall = 616005863,
			SwimIdle = 616012453,
			Swim = 616011509,
			Idle = 616006778,
			Idle2 = 616008087,
			Climb = 616003713
		}, ["Stylish"] = {
			Walk = 616146177,
			Run = 616140816,
			Jump = 616139451,
			Fall = 616134815,
			SwimIdle = 616144772,
			Swim = 616143378,
			Idle = 616136790,
			Idle2 = 616138447,
			Climb = 616133594
		}, ["Bubbly"] = {
			Walk = 910034870,
			Run = 910025107,
			Jump = 910016857,
			Fall = 910001910,
			SwimIdle = 910030921,
			Swim = 910028158,
			Idle = 910004836,
			Idle2 = 910009958,
			Climb = 909997997
		}, ["Cartoon"] = {
			Walk = 742640026,
			Run = 742638842,
			Jump = 742637942,
			Fall = 742637151,
			SwimIdle = 742639812,
			Swim = 742639220,
			Idle = 742637544,
			Idle2 = 742638445,
			Climb = 742636889
		} }

	local DEFAULT_ANIMATIONS = {
		Idle = 507766666, Idle2 = 507766951, Walk = 507777826,
		Run = 507767714, Jump = 507765000, Climb = 507765644,
		Fall = 507767968, Swim = 507784897, SwimIdle = 507785072,
	}

	local function clearAllAnimations()
		local char = player.Character
		if not char then
			return
		end

		local hum = char:FindFirstChildOfClass("Humanoid")
		if not hum then
			return
		end

		local animator = hum:FindFirstChildOfClass("Animator")
		local tracks = animator and animator:GetPlayingAnimationTracks() or hum:GetPlayingAnimationTracks()
		for _, track in ipairs(tracks) do
			track:Stop(0)
			track:Destroy()
		end

		task.wait(0.1)
	end

	local animationApplying = false
	local function applyCustomAnims(customData)
		if not customData then
			return
		end

		local char = player.Character
		if not char then
			return
		end

		animationApplying = true
		clearAllAnimations()
		local animate = char:FindFirstChild("Animate")
		if not animate then
			animationApplying = false
			return
		end

		if not misAnimacionesOriginales then
			local function getAnim(folderName, animName)
				local folder = animate:FindFirstChild(folderName)
				if folder then
					local anim = folder:FindFirstChild(animName)
					if anim and anim:IsA("Animation") then
						local idStr = anim.AnimationId:match("%d+")
						if idStr then
							return tonumber(idStr)
						end
					end
				end

				return nil
			end

			misAnimacionesOriginales = {
				Idle = getAnim("idle", "Animation1") or DEFAULT_ANIMATIONS.Idle,
				Idle2 = getAnim("idle", "Animation2") or DEFAULT_ANIMATIONS.Idle2,
				Walk = getAnim("walk", "WalkAnim") or DEFAULT_ANIMATIONS.Walk,
				Run = getAnim("run", "RunAnim") or DEFAULT_ANIMATIONS.Run,
				Jump = getAnim("jump", "JumpAnim") or DEFAULT_ANIMATIONS.Jump,
				Climb = getAnim("climb", "ClimbAnim") or DEFAULT_ANIMATIONS.Climb,
				Fall = getAnim("fall", "FallAnim") or DEFAULT_ANIMATIONS.Fall,
				Swim = getAnim("swim", "Swim") or DEFAULT_ANIMATIONS.Swim,
				SwimIdle = getAnim("swimidle", "SwimIdle") or DEFAULT_ANIMATIONS.SwimIdle
			}
		end

		animate.Disabled = true
		task.wait(0.1)
		local function updateAnimation(folderName, animName, animId)
			if not animId then
				return
			end

			local folder = animate:FindFirstChild(folderName)
			if folder then
				local anim = folder:FindFirstChild(animName)
				if anim and anim:IsA("Animation") then
					anim.AnimationId = "rbxassetid://" .. tostring(animId)
				end
			end
		end

		updateAnimation("idle", "Animation1", customData.Idle)
		updateAnimation("idle", "Animation2", customData.Idle2 or customData.Idle)
		updateAnimation("walk", "WalkAnim", customData.Walk)
		updateAnimation("run", "RunAnim", customData.Run)
		updateAnimation("jump", "JumpAnim", customData.Jump)
		updateAnimation("climb", "ClimbAnim", customData.Climb)
		updateAnimation("fall", "FallAnim", customData.Fall)
		updateAnimation("swim", "Swim", customData.Swim)
		updateAnimation("swimidle", "SwimIdle", customData.SwimIdle or customData.Swim)
		task.wait(0.1)
		animate.Disabled = false
		animationApplying = false
	end

	local nexvyrAnimationWorkerRunning = false
	nexvyrStartAnimationWorker = function()
		if nexvyrAnimationWorkerRunning or not animacionActualActiva then
			return
		end

		nexvyrAnimationWorkerRunning = true
		Session.Spawn(function()
			while animacionActualActiva do
				task.wait(0.2)
				if not animacionActualActiva then
					break
				end

				local char = player.Character
				if not char then
					continue
				end

				local hum = char:FindFirstChildOfClass("Humanoid")
				if not hum then
					continue
				end

				if hum.Health <= 0 then
					continue
				end

				if hum.MoveDirection.Magnitude >= 0.1 then
					continue
				end

				local animate = char:FindFirstChild("Animate")
				if not animate then
					continue
				end

				local walkIds = {}
				local walkFolder = animate:FindFirstChild("walk")
				local runFolder = animate:FindFirstChild("run")
				if walkFolder then
					for _, anim in ipairs(walkFolder:GetChildren()) do
						if anim:IsA("Animation") then
							table.insert(walkIds, anim.AnimationId)
						end
					end
				end

				if runFolder then
					for _, anim in ipairs(runFolder:GetChildren()) do
						if anim:IsA("Animation") then
							table.insert(walkIds, anim.AnimationId)
						end
					end
				end

				if #walkIds == 0 then
					continue
				end

				local animator = hum:FindFirstChildOfClass("Animator")
				if animator then
					for _, track in ipairs(animator:GetPlayingAnimationTracks()) do
						if track.Animation and table.find(walkIds, track.Animation.AnimationId) then
							track:Stop(0)
						end
					end
				end
			end

			nexvyrAnimationWorkerRunning = false
		end)
	end

	Session.Connect(player.CharacterAdded, function()
		if animacionActualActiva then
			Session.Spawn(function()
				task.wait(0.8)
				applyCustomAnims(animacionActualActiva)
			end)
		end
	end)

	local animList = { "Ninguno" }
	for name, _ in pairs(animationData) do
		table.insert(animList, name)
	end

	table.sort(animList)
	Tabs.Animaciones:Section({ Title = "Full packs", Icon = "folder" })
	local selectedBundleCompleto = "Ninguno"
	Tabs.Animaciones:Dropdown({
		Title = "Choose pack",
		Values = animList,
		Value = "Ninguno",
		Callback = function(Value)
			selectedBundleCompleto = Value
		end
	})

	Tabs.Animaciones:Button({
		Title = "Apply full pack",
		Callback = function()
			if selectedBundleCompleto == "Ninguno" then
				return
			end

			Session.Spawn(function()
				animacionActualActiva = animationData[selectedBundleCompleto]
				nexvyrStartAnimationWorker()
				applyCustomAnims(animacionActualActiva)
			end)
		end
	})

	nexvyrRestoreRealAnims = function()
		animacionActualActiva = nil
		applyCustomAnims(misAnimacionesOriginales or DEFAULT_ANIMATIONS)
	end

	Session.Cleanups:Add(function()
		if animacionActualActiva or animationApplying then nexvyrRestoreRealAnims() end
	end)

	Tabs.Animaciones:Button({
		Title = "Restore default",
		Callback = function() Session.Spawn(nexvyrRestoreRealAnims) end,
	})

	Tabs.Animaciones:Section({ Title = "Animation mixer", Icon = "layers" })
	local mixParts = {}
	local mixFields = {
		{ Key = "Idle", Title = "Idle", Fields = { "Idle", "Idle2" } },
		{ Key = "Walk", Title = "Walk", Fields = { "Walk" } },
		{ Key = "Run", Title = "Run", Fields = { "Run" } },
		{ Key = "Jump", Title = "Jump", Fields = { "Jump" } },
		{ Key = "Fall", Title = "Fall", Fields = { "Fall" } },
		{ Key = "Climb", Title = "Climb", Fields = { "Climb" } },
	}
	for _, descriptor in ipairs(mixFields) do
		local key = descriptor.Key
		mixParts[key] = "Ninguno"
		Tabs.Animaciones:Dropdown({
			Title = descriptor.Title,
			Values = animList,
			Value = "Ninguno",
			Callback = function(value) mixParts[key] = value end,
		})
	end

	Tabs.Animaciones:Button({
		Title = "Combine and apply",
		Callback = function()
			Session.Spawn(function()
				local customMix = {}
				for _, descriptor in ipairs(mixFields) do
					local pack = animationData[mixParts[descriptor.Key]]
					if pack then
						for _, field in ipairs(descriptor.Fields) do customMix[field] = pack[field] end
					end
				end

				local hasValues = false
				for _, v in pairs(customMix) do
					if v then
						hasValues = true
						break
					end
				end

				if hasValues then
					animacionActualActiva = customMix
					nexvyrStartAnimationWorker()
					applyCustomAnims(animacionActualActiva)
				end
			end)
		end
	})
end


local KillSoundVolume = 1
local KillSoundPlayer = Session.New("Sound")
KillSoundPlayer.Name = "NexvyrKillSound"
KillSoundPlayer.Volume = 1
KillSoundPlayer.Looped = false
KillSoundPlayer.Parent = SoundService
local ShootSoundPlayer = Session.New("Sound")
ShootSoundPlayer.Name = "NexvyrShootSound"
ShootSoundPlayer.Volume = 1
ShootSoundPlayer.Looped = false
ShootSoundPlayer.Parent = SoundService
local ReloadSoundPlayer = Session.New("Sound")
ReloadSoundPlayer.Name = "NexvyrReloadSound"
ReloadSoundPlayer.Volume = 1
ReloadSoundPlayer.Looped = false
ReloadSoundPlayer.Parent = SoundService

do
	local ContentProvider = game:GetService("ContentProvider")

	local KillSoundEnabled = false
	local RecargaDisparoEnabled = false
	local SelectedKillSound = "Onichaaan"
	local KillSounds = {
		{ Name = "Onichaaan", Id = "114361503583259" },
		{ Name = "Omagaaa", Id = "4496966777" },
		{ Name = "korummm", Id = "119896940405402" },
		{ Name = "FAAAH XD", Id = "92076037937225" },
		{ Name = "Campana meme", Id = "107378927201728" },
		{ Name = "Enrique", Id = "100688006999379" },
		{ Name = "Anime magic", Id = "109296938403067" },
		{ Name = "Risa anime", Id = "93739527256723" },
		{ Name = "Gemido", Id = "94981264286350" },
		{ Name = "Magic 2", Id = "100507897550384" },
		{ Name = "OwO", Id = "71942674274967" },
		{ Name = "SEMPAI >.<", Id = "115498703521334" },
		{ Name = "Ahhh:3", Id = "83559496188823" },
		{ Name = "ñyaa >//~//<", Id = "78798011197804" },
		{ Name = "Headshot", Id = "130456049552264" },
	}
	local ShootReloadOptions = {
		["Revolver + Reload"] = { Shoot = "680140087", Reload = "138084889" },
		["Anime Magic"] = { Shoot = "109296938403067", Reload = nil },
		["Laser + Laser reload"] = { Shoot = "4400449399", Reload = "129456040607483" },
	}
	local SelectedShootReload = "Revolver + Reload"
	local SHOOT_SOUND_MAX_DURATION = 1.5
	local shootSoundToken = 0
	local lastShootSoundTime = 0
	local SHOOT_SOUND_MIN_INTERVAL = 0.05
	local function PlayShootSound()
		if not RecargaDisparoEnabled then
			return
		end

		local cfg = ShootReloadOptions[SelectedShootReload]
		if not cfg or not cfg.Shoot then
			return
		end

		local now = tick()
		if now - lastShootSoundTime < SHOOT_SOUND_MIN_INTERVAL then
			return
		end

		lastShootSoundTime = now
		shootSoundToken = shootSoundToken + 1
		local myToken = shootSoundToken
		ShootSoundPlayer:Stop()
		ShootSoundPlayer.SoundId = "rbxassetid://" .. cfg.Shoot
		ShootSoundPlayer.Volume = KillSoundVolume
		ShootSoundPlayer:Play()
		Session.Delay(SHOOT_SOUND_MAX_DURATION, function()
			if shootSoundToken == myToken and ShootSoundPlayer.Playing then
				ShootSoundPlayer:Stop()
			end
		end)
	end

	local function PlayReloadSound()
		if not RecargaDisparoEnabled then
			return
		end

		local cfg = ShootReloadOptions[SelectedShootReload]
		if not cfg or not cfg.Reload then
			return
		end

		ReloadSoundPlayer:Stop()
		ReloadSoundPlayer.SoundId = "rbxassetid://" .. cfg.Reload
		ReloadSoundPlayer.Volume = KillSoundVolume
		ReloadSoundPlayer:Play()
	end

	local nexvyrShootConnections = ConnectionManager.newList()
	local nexvyrFireWatched = setmetatable({}, { __mode = "k" })
	local nexvyrToolWatched = setmetatable({}, { __mode = "k" })
	local nexvyrShootRootWatched = setmetatable({}, { __mode = "k" })
	local function nexvyrTrackShoot(connection)
		nexvyrShootConnections[#nexvyrShootConnections + 1] = connection
		return connection
	end

	local function nexvyrStopShootWatchers()
		ConnectionManager.CleanupList(nexvyrShootConnections)
		table.clear(nexvyrFireWatched)
		table.clear(nexvyrToolWatched)
		table.clear(nexvyrShootRootWatched)
	end

	local nexvyrStartReloadWorker
	local FIRE_SOUND_KEYWORDS = {
		"fire",
		"shoot",
		"shot",
		"gun",
		"burst",
		"shotgun",
		"gunshot",
		"muzzle",
		"rifle",
		"pistol",
		"shooting",
		"firing"
	}

	local function isFireSound(s)
		if not s:IsA("Sound") then
			return false
		end

		local n = string.lower(s.Name)
		for _, kw in ipairs(FIRE_SOUND_KEYWORDS) do
			if string.find(n, kw, 1, true) then
				return true
			end
		end

		return false
	end

	local function HookFireSound(s)
		if not s:IsA("Sound") then
			return
		end

		if not isFireSound(s) then
			return
		end

		if not RecargaDisparoEnabled or nexvyrFireWatched[s] then
			return
		end

		nexvyrFireWatched[s] = true
		nexvyrTrackShoot(Session.Connect(s.Played, function()
			if not RecargaDisparoEnabled then
				return
			end

			local char = player.Character
			if not char then
				return
			end

			if s:IsDescendantOf(char) or s:IsDescendantOf(player:FindFirstChildOfClass("Backpack") or char) then
				PlayShootSound()
			end
		end))
	end

	local function HookShootOnTool(tool)
		if not tool or not tool:IsA("Tool") then
			return
		end

		for _, d in ipairs(tool:GetDescendants()) do
			HookFireSound(d)
		end

		if not nexvyrToolWatched[tool] and RecargaDisparoEnabled then
			nexvyrToolWatched[tool] = true
			nexvyrTrackShoot(Session.Connect(tool.DescendantAdded, HookFireSound))
		end
	end

	local function HookShootOnRoot(root)
		if not root then
			return
		end

		for _, child in ipairs(root:GetChildren()) do
			if child:IsA("Tool") then
				HookShootOnTool(child)
			end
		end

		nexvyrTrackShoot(Session.Connect(root.ChildAdded, function(child)
			if child:IsA("Tool") then
				HookShootOnTool(child)
			end
		end))
	end

	local nexvyrReloadRunning = false
	nexvyrStartReloadWorker = function()
		if nexvyrReloadRunning or not RecargaDisparoEnabled then
			return
		end

		nexvyrReloadRunning = true
		Session.Spawn(function()
			local lastReloadState = false
			while RecargaDisparoEnabled do
				task.wait(0.05)
				if not RecargaDisparoEnabled then
					break
				end

				local char = player.Character
				if not char then
					lastReloadState = false
					continue
				end

				local arma = char:FindFirstChildOfClass("Tool")
				if not arma or esCuchillo(arma) then
					lastReloadState = false
					continue
				end

				local recargando = estaRecargando(arma)
				if recargando and not lastReloadState then
					PlayReloadSound()
				end

				lastReloadState = recargando
			end

			nexvyrReloadRunning = false
		end)
	end

	local function GetKillSoundIdByName(soundName)
		for _, s in ipairs(KillSounds) do
			if s.Name == soundName then
				return s.Id
			end
		end

		return KillSounds[1].Id
	end

	local function PreloadKillSound()
		Session.Spawn(function()
			pcall(function()
				local id = "rbxassetid://" .. GetKillSoundIdByName(SelectedKillSound)
				if KillSoundPlayer.SoundId ~= id then
					KillSoundPlayer.SoundId = id
				end

				ContentProvider:PreloadAsync({ KillSoundPlayer })
			end)
		end)
	end

	local function PlayKillSound()
		if not KillSoundEnabled then
			return
		end

		local id = "rbxassetid://" .. GetKillSoundIdByName(SelectedKillSound)
		KillSoundPlayer:Stop()
		if KillSoundPlayer.SoundId ~= id then
			KillSoundPlayer.SoundId = id
		end

		KillSoundPlayer.Volume = KillSoundVolume
		KillSoundPlayer.TimePosition = 0
		KillSoundPlayer:Play()
	end

	local lastKillSoundTime = 0
	local lastPrimaryKillTime = 0
	local KILL_SOUND_COOLDOWN = 0.08
	local KILL_SOUND_PRIMARY_COOLDOWN = 0.3
	local KILL_SOUND_FALLBACK_WINDOW = 4
	local function TryPlayKillSound(primary)
		if not KillSoundEnabled then
			return
		end

		local now = tick()
		if primary then
			if now - lastKillSoundTime < KILL_SOUND_PRIMARY_COOLDOWN then
				return
			end

			lastPrimaryKillTime = now
		else
			if now - lastKillSoundTime < KILL_SOUND_COOLDOWN then
				return
			end

			if now - lastPrimaryKillTime < KILL_SOUND_FALLBACK_WINDOW then
				return
			end
		end

		lastKillSoundTime = now
		PlayKillSound()
	end

	local nexvyrKillConnections = ConnectionManager.newList()
	local nexvyrKillWatchedStats = setmetatable({}, { __mode = "k" })
	local nexvyrKillWatchedCharacters = setmetatable({}, { __mode = "k" })
	local nexvyrKillWatchedPlayers = setmetatable({}, { __mode = "k" })
	local nexvyrKillWatchedContainers = setmetatable({}, { __mode = "k" })
	local nexvyrKillRemoteSession = 0
	local function nexvyrTrackKill(connection)
		nexvyrKillConnections[#nexvyrKillConnections + 1] = connection
		return connection
	end

	local KILL_STAT_NAMES = {
		kos = true,
		kills = true,
		kill = true,
		ko = true,
		killed = true,
		eliminations = true,
		kills_count = true
	}

	local function HookStatValue(stat)
		if not stat then
			return
		end

		if not (stat:IsA("IntValue") or stat:IsA("NumberValue")) then
			return
		end

		if not KILL_STAT_NAMES[string.lower(stat.Name)] then
			return
		end

		if not KillSoundEnabled or nexvyrKillWatchedStats[stat] then
			return
		end

		nexvyrKillWatchedStats[stat] = true
		local lastVal = stat.Value
		nexvyrTrackKill(Session.Connect(stat:GetPropertyChangedSignal("Value"), function()
			if stat.Value > lastVal then
				TryPlayKillSound()
			end

			lastVal = stat.Value
		end))
	end

	local function HookLeaderstatsContainer(container)
		if not container or not KillSoundEnabled or nexvyrKillWatchedContainers[container] then
			return
		end

		nexvyrKillWatchedContainers[container] = true
		for _, stat in ipairs(container:GetChildren()) do
			HookStatValue(stat)
		end

		nexvyrTrackKill(Session.Connect(container.ChildAdded, HookStatValue))
	end

	local KILL_ATTR_NAMES = { "KOs", "Kills", "kos", "kills", "KO", "killed", "Eliminations" }
	local function nexvyrWatchLocalKillStats()
		for _, attrName in ipairs(KILL_ATTR_NAMES) do
			local lastVal = tonumber(player:GetAttribute(attrName))
			nexvyrTrackKill(Session.Connect(player:GetAttributeChangedSignal(attrName), function()
				local newVal = tonumber(player:GetAttribute(attrName))
				if newVal ~= nil and lastVal ~= nil and newVal > lastVal then
					TryPlayKillSound()
				end

				lastVal = newVal
			end))
		end

		for _, name in ipairs({ "leaderstats", "Stats", "stats", "PlayerStats" }) do
			HookLeaderstatsContainer(player:FindFirstChild(name))
		end

		nexvyrTrackKill(Session.Connect(player.ChildAdded, function(child)
			if child.Name == "leaderstats" or child.Name == "Stats" or child.Name == "stats" or child.Name == "PlayerStats" then
				HookLeaderstatsContainer(child)
			end
		end))
	end

	local function HookKillOnCharacter(other, character)
		if not KillSoundEnabled or nexvyrKillWatchedCharacters[character] then
			return
		end

		nexvyrKillWatchedCharacters[character] = true
		local waitConnection
		local function attachHumanoid(humanoid)
			if not KillSoundEnabled or not humanoid or not humanoid:IsA("Humanoid") then
				return
			end

			if waitConnection then
				waitConnection:Disconnect();
				waitConnection = nil
			end

			nexvyrTrackKill(Session.Connect(humanoid.Died, function()
				if not KillSoundEnabled then
					return
				end

				local tag = humanoid:FindFirstChild("creator")
				if tag and tag.Value == player then
					TryPlayKillSound()
				end
			end))
		end

		local humanoid = character:FindFirstChildOfClass("Humanoid")
		if humanoid then
			attachHumanoid(humanoid)
		else
			waitConnection = nexvyrTrackKill(Session.Connect(character.ChildAdded, attachHumanoid))
		end
	end

	local function HookKillPlayer(other)
		if other == player or not KillSoundEnabled or nexvyrKillWatchedPlayers[other] then
			return
		end

		nexvyrKillWatchedPlayers[other] = true
		if other.Character then
			HookKillOnCharacter(other, other.Character)
		end

		nexvyrTrackKill(Session.Connect(other.CharacterAdded, function(character)
			HookKillOnCharacter(other, character)
		end))
	end

	local function nexvyrHookKilledRemote()
		nexvyrKillRemoteSession += 1
		local session = nexvyrKillRemoteSession
		Session.Spawn(function()
			local tries = 0
			while KillSoundEnabled and session == nexvyrKillRemoteSession and tries < 30 do
				local packages = ReplicatedStorage:FindFirstChild("Packages")
				local networking = packages and packages:FindFirstChild("Networking")
				local remote = networking and networking:FindFirstChild("RE/Combat/Killed")
				if remote and remote:IsA("RemoteEvent") then
					nexvyrTrackKill(Session.Connect(remote.OnClientEvent, function(killer)
						if killer == player then
							TryPlayKillSound(true)
						end
					end))

					return
				end

				tries += 1
				task.wait(1)
			end
		end)
	end

	local function nexvyrStartKillWatchers()
		if not KillSoundEnabled then
			return
		end

		nexvyrHookKilledRemote()
		nexvyrWatchLocalKillStats()
		for _, other in ipairs(Session.Players()) do
			HookKillPlayer(other)
		end

		nexvyrTrackKill(Session.Connect(Players.PlayerAdded, HookKillPlayer))
	end

	local function nexvyrStopKillWatchers()
		nexvyrKillRemoteSession += 1
		ConnectionManager.CleanupList(nexvyrKillConnections)
		table.clear(nexvyrKillWatchedStats)
		table.clear(nexvyrKillWatchedCharacters)
		table.clear(nexvyrKillWatchedPlayers)
		table.clear(nexvyrKillWatchedContainers)
	end

	local OriginalGunVolumes = {}
	local HookedGunSounds = setmetatable({}, { __mode = "k" })
	local function MuteOwnSound(s)
		if not RecargaDisparoEnabled or not s:IsA("Sound") then
			return
		end

		if s.Name == "NexvyrKillSound" or s.Name == "NexvyrMusicPlayer" or s.Name == "NexvyrShootSound" or s.Name == "NexvyrReloadSound" then
			return
		end

		if OriginalGunVolumes[s] == nil and s.Volume > 0 then
			OriginalGunVolumes[s] = s.Volume
		end

		if RecargaDisparoEnabled then
			s.Volume = 0
		end

		if not HookedGunSounds[s] then
			HookedGunSounds[s] = true
			nexvyrTrackShoot(Session.Connect(s:GetPropertyChangedSignal("Volume"), function()
				if RecargaDisparoEnabled and s.Volume ~= 0 then
					OriginalGunVolumes[s] = s.Volume
					s.Volume = 0
				end
			end))

			nexvyrTrackShoot(Session.Connect(s.Played, function()
				if RecargaDisparoEnabled then
					s.Volume = 0
				end
			end))
		end
	end

	local function HookOwnRoot(root)
		if not root then
			return
		end

		for _, d in ipairs(root:GetDescendants()) do
			MuteOwnSound(d)
		end

		nexvyrTrackShoot(Session.Connect(root.DescendantAdded, MuteOwnSound))
	end

	local function ApplyMuteState(state)
		if state then
			for s in pairs(OriginalGunVolumes) do
				if s.Parent then
					s.Volume = 0
				end
			end

			if player.Character then
				for _, d in ipairs(player.Character:GetDescendants()) do
					MuteOwnSound(d)
				end
			end

			local backpack = player:FindFirstChildOfClass("Backpack")
			if backpack then
				for _, d in ipairs(backpack:GetDescendants()) do
					MuteOwnSound(d)
				end
			end
		else
			for s, v in pairs(OriginalGunVolumes) do
				if s.Parent then
					s.Volume = v
				end
			end
		end
	end

	local function nexvyrStartShootWatchers()
		if not RecargaDisparoEnabled then
			return
		end

		local function attach(root)
			if not root or not RecargaDisparoEnabled or nexvyrShootRootWatched[root] then
				return
			end

			nexvyrShootRootWatched[root] = true
			HookOwnRoot(root)
			HookShootOnRoot(root)
		end

		attach(player.Character)
		attach(player:FindFirstChildOfClass("Backpack"))
		nexvyrTrackShoot(Session.Connect(player.CharacterAdded, function(character)
			if not RecargaDisparoEnabled then
				return
			end

			attach(character)
			local backpack = player:FindFirstChildOfClass("Backpack")
			if backpack then
				attach(backpack)
			end
		end))

		nexvyrTrackShoot(Session.Connect(player.ChildAdded, function(child)
			if child:IsA("Backpack") then
				attach(child)
			end
		end))

		nexvyrStartReloadWorker()
	end

	Tabs.Sonidos:Section({ Title = "Death sound", Icon = "volume-2" })
	UIElements.TogKillSound = Persist.Control(Tabs.Sonidos, "Toggle", "TogKillSound", {
		Title = "Kill sound",
		Value = false,
		Callback = function(v)
			if KillSoundEnabled == v then
				return
			end

			KillSoundEnabled = v
			if v then
				PreloadKillSound()
				nexvyrStartKillWatchers()
			else
				nexvyrStopKillWatchers()
				KillSoundPlayer:Stop()
			end
		end
	}, function()
		return KillSoundEnabled
	end)

	local KillSoundDropdownValues = {}
	for _, s in ipairs(KillSounds) do
		table.insert(KillSoundDropdownValues, s.Name)
	end

	UIElements.DropKillSound = Persist.Control(Tabs.Sonidos, "Dropdown", "DropKillSound", {
		Title = "Death sound",
		Values = KillSoundDropdownValues,
		Value = "Onichaaan",
		Callback = function(selected)
			SelectedKillSound = selected
			if KillSoundEnabled then
				PreloadKillSound()
			end
		end
	}, function()
		return SelectedKillSound
	end, function(v)
		SelectedKillSound = v
	end)

	Tabs.Sonidos:Section({ Title = "Shoot & reload", Icon = "target" })
	UIElements.TogShootReload = Persist.Control(Tabs.Sonidos, "Toggle", "TogShootReload", {
		Title = "Reload + shoot",
		Value = false,
		Callback = function(v)
			if RecargaDisparoEnabled == v then
				return
			end

			RecargaDisparoEnabled = v
			if v then
				nexvyrStartShootWatchers()
				ApplyMuteState(true)
			else
				nexvyrStopShootWatchers()
				ShootSoundPlayer:Stop()
				ReloadSoundPlayer:Stop()
				ApplyMuteState(false)
				table.clear(OriginalGunVolumes)
				table.clear(HookedGunSounds)
			end
		end
	}, function()
		return RecargaDisparoEnabled
	end)

	UIElements.DropShootSound = Persist.Control(Tabs.Sonidos, "Dropdown", "DropShootSound", {
		Title = "Shoot sound",
		Values = { "Revolver + Reload", "Anime Magic", "Laser + Laser reload" },
		Value = "Revolver + Reload",
		Callback = function(selected)
			SelectedShootReload = selected
		end
	}, function()
		return SelectedShootReload
	end, function(v)
		SelectedShootReload = v
	end)

	UIElements.SliKillSoundVolume = Persist.Control(Tabs.Sonidos, "Slider", "SliKillSoundVolume", {
		Title = "Volume",
		Step = 0.1,
		Value = { Min = 1, Max = 3, Default = 1 },
		Callback = function(v)
			KillSoundVolume = v
			KillSoundPlayer.Volume = v
			ShootSoundPlayer.Volume = v
			ReloadSoundPlayer.Volume = v
		end
	}, function()
		return KillSoundVolume
	end)
end


do
	local MusicPlayer = Session.New("Sound")
	MusicPlayer.Name = "NexvyrMusicPlayer"
	MusicPlayer.Looped = false
	MusicPlayer.Volume = 0.5
	MusicPlayer.Parent = SoundService
	local SongList = {
		{ Name = "Music nexvyr 1", Id = "84944985070181" },
		{ Name = "Music nexvyr 2", Id = "135609653444873" },
		{ Name = "Music nexvyr 3", Id = "93699644879957" },
		{ Name = "Music nexvyr 4", Id = "110398343528156" },
		{ Name = "Music nexvyr 5", Id = "128048502331483" },
		{ Name = "Music nexvyr 6", Id = "135321902579514" },
		{ Name = "Music nexvyr 7", Id = "131465489873214" },
		{ Name = "Music nexvyr 8", Id = "131063780629484" },
		{ Name = "Music nexvyr 9", Id = "74916798097908" },
		{ Name = "Music nexvyr 10", Id = "118019614961474" },
		{ Name = "Music nexvyr 11", Id = "83898522809636" },
		{ Name = "Music nexvyr 12", Id = "112632165384502" },
		{ Name = "Music nexvyr 13", Id = "138863509657081" },
		{ Name = "Music nexvyr 14", Id = "137287856848151" },
		{ Name = "Music nexvyr 15", Id = "133446349438611" },
		{ Name = "Music nexvyr 16", Id = "90567839325615" },
	}
	local CoverIds = {
		"137631033376496",
		"115677291898377",
		"88710635519862",
		"78695924571088",
		"81024111003570",
		"81554446139814",
		"7057461917",
		"1082097757",
		"112009763119348",
		"74408350721853",
	}
	local function CoverFor(index, small)
		local id = CoverIds[((index - 1) % #CoverIds) + 1]
		local size = small and "150" or "420"
		return "rbxthumb://type=Asset&id=" .. id .. "&w=" .. size .. "&h=" .. size
	end

	local CurrentIndex = 1
	local ShuffleOn = false
	local RepeatMode = nil
	local NowPlayingParagraph
	local PlayerUI, ListUI
	local MusicAlive = true
	local function UpdateNowPlaying()
		local song = SongList[CurrentIndex]
		if song and NowPlayingParagraph then
			NowPlayingParagraph:SetDesc( ("%s • ID: %s • %s"):format(song.Name, song.Id, MusicPlayer.Playing and "Reproduciendo" or "Pausado"))
		end

		if PlayerUI then
			PlayerUI:SetPlaying(MusicPlayer.Playing)
		end

		if ListUI then
			ListUI:SetCurrent(MusicPlayer.SoundId ~= "" and CurrentIndex or nil, MusicPlayer.Playing)
		end
	end

	local function LoadSong(index)
		if not SongList[index] then
			return
		end

		CurrentIndex = index
		MusicPlayer:Stop()
		MusicPlayer.SoundId = "rbxassetid://" .. SongList[index].Id
		MusicPlayer:Play()
		if PlayerUI then
			PlayerUI:SetTrack({ Title = SongList[index].Name, Artist = "", Cover = CoverFor(index), Duration = 0 })
		end

		UpdateNowPlaying()
	end

	local function PlaySong()
		if MusicPlayer.SoundId == "" then
			LoadSong(CurrentIndex)
		elseif not MusicPlayer.Playing then
			MusicPlayer:Resume()
		end

		UpdateNowPlaying()
	end

	local function PauseSong()
		if MusicPlayer.Playing then
			MusicPlayer:Pause()
		end

		UpdateNowPlaying()
	end

	local function StopSong()
		MusicPlayer:Stop()
		MusicPlayer.SoundId = ""
		if PlayerUI then
			PlayerUI:SetTrack({ Title = "No song selected", Artist = "", Duration = 0 })
			PlayerUI:SetPlaying(false)
		end

		UpdateNowPlaying()
	end

	local function NextSong()
		local nextIndex
		if ShuffleOn then
			nextIndex = math.random(1, #SongList)
		else
			nextIndex = CurrentIndex + 1
			if nextIndex > #SongList then
				nextIndex = 1
			end
		end

		LoadSong(nextIndex)
	end

	local function PrevSong()
		local prevIndex
		if ShuffleOn then
			prevIndex = math.random(1, #SongList)
		else
			prevIndex = CurrentIndex - 1
			if prevIndex < 1 then
				prevIndex = #SongList
			end
		end

		LoadSong(prevIndex)
	end

	Session.Connect(MusicPlayer.Ended, function()
		if RepeatMode == "one" then
			LoadSong(CurrentIndex)
		elseif RepeatMode == nil and not ShuffleOn and CurrentIndex >= #SongList then
			if PlayerUI then
				PlayerUI:SetPlaying(false)
			end

			UpdateNowPlaying()
		else
			NextSong()
		end
	end)

	if Tabs.Music.MusicPlayer then
		PlayerUI = Tabs.Music:MusicPlayer({
			Title = "No song selected",
			Artist = "",
			Volume = MusicPlayer.Volume,
			OnPlay = function()
				PlaySong()
			end,
			OnPause = function()
				PauseSong()
			end,
			OnNext = function()
				NextSong()
			end,
			OnPrev = function()
				PrevSong()
			end,
			OnSeek = function(t)
				pcall(function()
					MusicPlayer.TimePosition = t
				end)
			end,
			OnVolume = function(v)
				MusicPlayer.Volume = v
			end,
			OnShuffle = function(b)
				ShuffleOn = b
			end,
			OnRepeat = function(m)
				RepeatMode = m
			end
		})

		local listTracks = {}
		for _, song in ipairs(SongList) do
			table.insert(listTracks, { Title = song.Name, Cover = CoverFor(#listTracks + 1, true) })
		end

		ListUI = Tabs.Music:TrackList({
			Title = "Your list",
			Desc = #SongList .. " canciones",
			Tracks = listTracks,
			Callback = function(index)
				LoadSong(index)
			end
		})

		Session.Spawn(function()
			while MusicAlive do
				task.wait(0.25)
				if PlayerUI and Tabs.Music:IsVisible() and MusicPlayer.SoundId ~= "" then
					PlayerUI:SetPlaying(MusicPlayer.Playing)
					PlayerUI:SetProgress(MusicPlayer.TimePosition, MusicPlayer.TimeLength)
				end
			end
		end)
	else
		Tabs.Music:Section({ Title = "Now playing", Icon = "music" })
		NowPlayingParagraph = Tabs.Music:Paragraph({ Title = "No song selected", Icon = "music-2" })
		Tabs.Music:Section({ Title = "Controls", Icon = "sliders-horizontal" })
		Tabs.Music:Button({
			Title = "Previous",
			Icon = "skip-back",
			Variant = "Secondary",
			Callback = function()
				PrevSong()
			end
		})

		Tabs.Music:Button({
			Title = "Next",
			Icon = "skip-forward",
			Variant = "Secondary",
			Callback = function()
				NextSong()
			end
		})

		Tabs.Music:Button({
			Title = "Play",
			Icon = "play-circle",
			Variant = "Primary",
			Callback = function()
				PlaySong()
			end
		})

		Tabs.Music:Button({
			Title = "Pause",
			Icon = "pause-circle",
			Variant = "Secondary",
			Callback = function()
				PauseSong()
			end
		})

		Tabs.Music:Button({
			Title = "Stop",
			Icon = "x-circle",
			Variant = "Danger",
			Callback = function()
				StopSong()
			end
		})
	end

	if Window.OnDestroy then
		Session.Cleanups:Add(function()
			MusicAlive = false
			pcall(function()
				MusicPlayer:Stop()
				MusicPlayer:Destroy()
			end)
		end)
	end
end


local KorbloxEnabled = false
local HeadlessEnabled = false
local applyKorblox, removeKorblox, setHeadless

do
	local KORBLOX_RIGHT_LEG_ASSET = 139607718
	local KORBLOX_SEGMENTS = {
		{ Name = "RightUpperLeg", Attachment = "RightHipRigAttachment", Visible = true },
		{ Name = "RightLowerLeg", Attachment = "RightKneeRigAttachment", Visible = false },
		{ Name = "RightFoot", Attachment = "RightAnkleRigAttachment", Visible = false }
	}
	local korbloxState = { Request = 0, Original = nil, Visual = nil }
	local korbloxRenderName = "NexvyrKorbloxRender_" .. HttpService:GenerateGUID(false)

	function removeKorblox()
		pcall(function()
			Session.Unbind(korbloxRenderName)
		end)

		local visual = korbloxState.Visual
		korbloxState.Visual = nil
		if visual then
			visual:Destroy()
		end

		local saved = korbloxState.Original
		korbloxState.Original = nil
		if saved then
			for limb, previous in pairs(saved) do
				if limb.Parent then
					limb.LocalTransparencyModifier = previous
				end
			end
		end
	end

	local function createKorbloxVisual(humanoid)
		local description = Session.New("HumanoidDescription")
		description.RightLeg = KORBLOX_RIGHT_LEG_ASSET
		local descriptionOk, applied = pcall(function()
			return humanoid:GetAppliedDescription()
		end)
		if descriptionOk and applied then
			for _, property in ipairs({ "HeightScale", "WidthScale", "DepthScale", "BodyTypeScale", "ProportionScale", "RightLegColor" }) do
				pcall(function()
					description[property] = applied[property]
				end)
			end

			applied:Destroy()
		end

		local success, sourceModel = pcall(function()
			return Players:CreateHumanoidModelFromDescriptionAsync(description, Enum.HumanoidRigType.R15)
		end)
		if not success or not sourceModel then
			success, sourceModel = pcall(function()
				return Players:CreateHumanoidModelFromDescription(description, Enum.HumanoidRigType.R15)
			end)
		end

		description:Destroy()
		if not success or not sourceModel then
			return nil
		end

		local visual = Session.New("Model")
		visual.Name = "NexvyrKorbloxVisual"
		local parts = {}
		for _, definition in ipairs(KORBLOX_SEGMENTS) do
			local sourcePart = sourceModel:FindFirstChild(definition.Name)
			if not sourcePart or not sourcePart:IsA("MeshPart") then
				sourceModel:Destroy()
				visual:Destroy()
				return nil
			end

			local sourceAttachment = sourcePart:FindFirstChild(definition.Attachment)
			local sourceAttachmentCF = sourceAttachment and sourceAttachment:IsA("Attachment") and sourceAttachment.CFrame or nil
			local clone = Session.Track(sourcePart:Clone())
			for _, child in ipairs(clone:GetChildren()) do
				if not (child:IsA("SpecialMesh") or child:IsA("BlockMesh") or child:IsA("CylinderMesh")
					or child:IsA("Decal") or child:IsA("Texture") or child:IsA("SurfaceAppearance") or child:IsA("Bone")) then
					child:Destroy()
				end
			end

			clone.Anchored = true
			clone.CanCollide = false
			clone.CanTouch = false
			clone.CanQuery = false
			clone.CastShadow = false
			clone.Massless = true
			clone.Transparency = definition.Visible and 0 or 1
			clone.LocalTransparencyModifier = 1
			clone.Parent = visual
			parts[#parts + 1] = {
				Name = definition.Name,
				Attachment = definition.Attachment,
				SourceAttachmentCF = sourceAttachmentCF,
				Visible = definition.Visible,
				Part = clone
			}
		end

		sourceModel:Destroy()
		return visual, parts
	end

	function applyKorblox()
		korbloxState.Request += 1
		local request = korbloxState.Request
		removeKorblox()
		Session.Spawn(function()
			local character = player.Character
			if not character then
				return
			end

			local humanoid = character:FindFirstChildOfClass("Humanoid") or character:WaitForChild("Humanoid", 5)
			if not humanoid or humanoid.RigType ~= Enum.HumanoidRigType.R15 then
				return
			end

			if not KorbloxEnabled or request ~= korbloxState.Request or player.Character ~= character then
				return
			end

			local visual, parts = createKorbloxVisual(humanoid)
			if not visual then
				return
			end

			if not KorbloxEnabled or request ~= korbloxState.Request or player.Character ~= character then
				visual:Destroy()
				return
			end

			local saved = {}
			korbloxState.Original = saved
			korbloxState.Visual = visual
			visual.Parent = workspace

			local function conceal(rig)
				for _, definition in ipairs(KORBLOX_SEGMENTS) do
					local limb = rig:FindFirstChild(definition.Name)
					if limb and limb:IsA("BasePart") then
						if saved[limb] == nil then
							saved[limb] = limb.LocalTransparencyModifier
						end

						if limb.LocalTransparencyModifier ~= 1 then limb.LocalTransparencyModifier = 1 end
					end
				end
			end

			local function renderKorblox()
				if not KorbloxEnabled or request ~= korbloxState.Request or player.Character ~= character then
					removeKorblox()
					return
				end

				conceal(character)
				local currentCamera = workspace.CurrentCamera
				local firstPerson = currentCamera and (currentCamera.CFrame.Position - currentCamera.Focus.Position).Magnitude < 1.1
				for _, entry in ipairs(parts) do
					local reference = character:FindFirstChild(entry.Name)
					local part = entry.Part
					if reference and reference:IsA("BasePart") then
						local referenceAttachment = reference:FindFirstChild(entry.Attachment)
						if referenceAttachment and referenceAttachment:IsA("Attachment") and entry.SourceAttachmentCF then
							part.CFrame = referenceAttachment.WorldCFrame * entry.SourceAttachmentCF:Inverse()
						else
							part.CFrame = reference.CFrame
						end

						local transparenciaParte = (firstPerson or not entry.Visible) and 1 or 0
						if part.LocalTransparencyModifier ~= transparenciaParte then part.LocalTransparencyModifier = transparenciaParte end
					else
						if part.LocalTransparencyModifier ~= 1 then part.LocalTransparencyModifier = 1 end
					end
				end
			end

			Session.Bind(korbloxRenderName, Enum.RenderPriority.Last.Value + 3, renderKorblox)
			renderKorblox()
		end)
	end

	local HEADLESS_ASSET_ID = 134082579
	local insertedHeadlessAccessory = nil
	local function setHeadlessTransparency(enabled)
		local character = player.Character
		if not character then
			return
		end

		local head = character:FindFirstChild("Head")
		if head then
			head.Transparency = enabled and 1 or 0
			local faceDecal = head:FindFirstChildOfClass("Decal")
			if faceDecal then
				faceDecal.Transparency = enabled and 1 or 0
			end
		end
	end

	function setHeadless(enabled)
		local character = player.Character
		if not character then
			return
		end

		if enabled then
			character:WaitForChild("Head", 2)
			setHeadlessTransparency(true)
			if insertedHeadlessAccessory and insertedHeadlessAccessory.Parent ~= character then
				insertedHeadlessAccessory = nil
			end

			if insertedHeadlessAccessory then
				return
			end

			local success, result = pcall(function()
				return game:GetObjects("rbxassetid://" .. tostring(HEADLESS_ASSET_ID))
			end)

			if success and result and #result > 0 then
				local rootModel = result[1]
				local model = nil
				if rootModel:IsA("Accessory") then
					model = rootModel
				else
					for _, descendant in ipairs(rootModel:GetDescendants()) do
						if descendant:IsA("Accessory") then
							model = descendant
							break
						end
					end

					model = model or (rootModel:IsA("Model") and rootModel or nil)
				end

				if model then
					if model:IsA("Accessory") then
						local humanoid = character:FindFirstChildOfClass("Humanoid")
						local addSuccess = humanoid and pcall(function()
							humanoid:AddAccessory(model)
						end)

						if not addSuccess then
							model.Parent = character
						end
					else
						model.Parent = character
					end

					insertedHeadlessAccessory = model
				end
			else
				warn("[Headless] Failed to load headless asset: " .. tostring(result))
			end
		else
			setHeadlessTransparency(false)
			if insertedHeadlessAccessory then
				insertedHeadlessAccessory:Destroy()
				insertedHeadlessAccessory = nil
			end
		end
	end

	Session.Connect(player.CharacterAdded, function(character)
		insertedHeadlessAccessory = nil
		korbloxState.Request += 1
		removeKorblox()
		if KorbloxEnabled then
			Session.Spawn(function()
				task.wait(0.1)
				applyKorblox()
			end)
		end

		if HeadlessEnabled then
			Session.Spawn(function()
				task.wait(0.1)
				setHeadless(true)
			end)
		end
	end)

	Tabs.Items:Section({ Title = "Items", Icon = "crown" })
	UIElements.TogHeadless = Persist.Control(Tabs.Items, "Toggle", "TogHeadless", {
		Title = "Apply Headless",
		Value = false,
		Callback = function(v)
			HeadlessEnabled = v
			if v then
				setHeadless(true)
			else
				setHeadless(false)
			end
		end
	}, function()
		return HeadlessEnabled
	end)

	UIElements.TogKorblox = Persist.Control(Tabs.Items, "Toggle", "TogKorblox", {
		Title = "Apply Korblox",
		Value = false,
		Callback = function(v)
			KorbloxEnabled = v
			if v then
				applyKorblox()
			else
				removeKorblox()
			end
		end
	}, function()
		return KorbloxEnabled
	end)
end


Tabs.Identidad:Section({ Title = "Fake identity", Icon = "contact" })
local updateSystem

do
	local function safeReplace(str, find, replace)
		local safeFind = find:gsub("[%-%^%$%(%)%%%.%[%]%*%+%?]", "%%%1")
		local safeRep = replace:gsub("%%", "%%%%")
		return (str:gsub(safeFind, safeRep))
	end

	local originalData = {}
	local visualConnections = ConnectionManager.newList()
	local watchedTexts = setmetatable({}, { __mode = "k" })
	local replacePairs = {}
	local fakeNames = {}
	local fakeCounter = 0
	local humanoidOriginals = setmetatable({}, { __mode = "k" })
	local isActive = false
	local TEXT_CLASSES = { TextLabel = true, TextBox = true, TextButton = true }
	local scanId = 0
	local nameSession = 0
	local refreshRequest = 0
	local characterConnections = {}
	local playerConnections = {}
	local function isTextObject(v)
		return TEXT_CLASSES[v.ClassName] == true
	end

	local function isOwnRoot(inst)
		local name = inst.Name
		return string.find(name, "WindUI", 1, true) ~= nil or string.find(name, "Nexvyr", 1, true) ~= nil or string.find(name, "NEXVYR", 1, true) ~= nil
	end

	local function isOwnGui(v)
		local parentGui = v:FindFirstAncestorWhichIsA("ScreenGui")
		if parentGui and (string.find(parentGui.Name, "WindUI") or string.find(parentGui.Name, "Nexvyr") or string.find(parentGui.Name, "NEXVYR")) then
			return true
		end

		return false
	end

	local function assignFake(p)
		if not fakeNames[p] then
			fakeCounter += 1
			fakeNames[p] = "Nexvyr-" .. fakeCounter
		end

		return fakeNames[p]
	end

	local function fakeFor(p, playerCount)
		if (playerCount or #Session.Players()) <= 1 then
			return "#Nexvyr"
		end

		return assignFake(p)
	end

	local function rebuildPairs()
		table.clear(replacePairs)
		local list = Session.Players()
		if #list > 1 then
			assignFake(player)
		end

		for _, p in ipairs(list) do
			local fake = fakeFor(p, #list)
			if p.Name ~= "" then
				replacePairs[#replacePairs + 1] = { find = p.Name, fake = fake }
			end

			if p.DisplayName ~= "" and p.DisplayName ~= p.Name then
				replacePairs[#replacePairs + 1] = { find = p.DisplayName, fake = fake }
			end
		end

		table.sort(replacePairs, function(a, b)
			return #a.find > #b.find
		end)

		for i, pair in ipairs(replacePairs) do
			pair.token = "\1" .. tostring(i) .. "\2"
		end
	end

	local function applyReplace(text)
		local out = text
		for _, pair in ipairs(replacePairs) do
			out = safeReplace(out, pair.find, pair.token)
		end

		for _, pair in ipairs(replacePairs) do
			out = safeReplace(out, pair.token, pair.fake)
		end

		return out
	end

	local function processText(v, trusted)
		if not isTextObject(v) then
			return
		end

		if not trusted and isOwnGui(v) then
			return
		end

		local data = originalData[v]
		if not data then
			local txt = v.Text
			if not txt or txt == "" then
				return
			end

			local hasName = false
			for _, pair in ipairs(replacePairs) do
				if string.find(txt, pair.find, 1, true) then
					hasName = true
					break
				end
			end

			if not hasName then
				return
			end

			data = { Text = txt, Applied = nil }
			originalData[v] = data
		end

		if isActive then
			local newText = applyReplace(data.Text)
			data.Applied = newText
			if v.Text ~= newText then
				v.Text = newText
			end
		else
			if v.Text ~= data.Text then
				v.Text = data.Text
			end

			originalData[v] = nil
		end
	end

	local function watch(v)
		if watchedTexts[v] or not isTextObject(v) then
			return
		end

		watchedTexts[v] = true
		table.insert(visualConnections, Session.Connect(v:GetPropertyChangedSignal("Text"), function()
			if not isActive then
				return
			end

			local data = originalData[v]
			if data and v.Text == data.Applied then
				return
			end

			originalData[v] = nil
			processText(v)
		end))
	end

	local function fullScan()
		scanId += 1
		local myScan = scanId
		for v in pairs(originalData) do
			if v.Parent then
				processText(v)
			else
				originalData[v] = nil
			end
		end

		local roots = {}
		local pGui = player:FindFirstChild("PlayerGui")
		if pGui then
			for _, child in ipairs(pGui:GetChildren()) do
				if not isOwnRoot(child) then
					roots[#roots + 1] = child
				end
			end
		end

		local okCore, coreGui = pcall(function()
			return game:GetService("CoreGui")
		end)

		if okCore and coreGui then
			local okKids, kids = pcall(function()
				return coreGui:GetChildren()
			end)

			if okKids then
				for _, child in ipairs(kids) do
					if not isOwnRoot(child) then
						roots[#roots + 1] = child
					end
				end
			end
		end

		for _, p in ipairs(Session.Players()) do
			if p.Character then
				roots[#roots + 1] = p.Character
			end
		end

		local sliceStart = os.clock()
		for _, root in ipairs(roots) do
			local okDesc, descendants = pcall(function()
				return root:GetDescendants()
			end)

			if okDesc then
				for i = 1, #descendants do
					local v = descendants[i]
					if TEXT_CLASSES[v.ClassName] then
						processText(v, true)
						watch(v)
					end

					if os.clock() - sliceStart > 0.006 then
						task.wait()
						if not isActive or myScan ~= scanId then
							return
						end

						sliceStart = os.clock()
					end
				end
			end
		end
	end

	local function quickRefresh()
		refreshRequest += 1
		local myRefresh = refreshRequest
		local myScan = scanId
		local list = {}
		for v in pairs(watchedTexts) do
			list[#list + 1] = v
		end

		local sliceStart = os.clock()
		for i = 1, #list do
			local v = list[i]
			if v.Parent then
				processText(v, true)
			else
				originalData[v] = nil
			end

			if os.clock() - sliceStart > 0.006 then
				task.wait()
				if not isActive or myScan ~= scanId or myRefresh ~= refreshRequest then
					return
				end

				sliceStart = os.clock()
			end
		end
	end

	local function onAdded(obj)
		if not isActive then
			return
		end

		if isTextObject(obj) then
			local sessionId = nameSession
			Session.Spawn(function()
				if not isActive or sessionId ~= nameSession or not obj.Parent then
					return
				end

				if isOwnGui(obj) then
					return
				end

				processText(obj, true)
				watch(obj)
			end)
		end
	end

	local function applyHumanoidNames()
		local list = Session.Players()
		for _, p in ipairs(list) do
			local char = p.Character
			local hum = char and char:FindFirstChildOfClass("Humanoid")
			if hum then
				if humanoidOriginals[hum] == nil then
					humanoidOriginals[hum] = hum.DisplayName
				end

				local fake = fakeFor(p, #list)
				if hum.DisplayName ~= fake then
					hum.DisplayName = fake
				end
			end
		end
	end

	local function restoreHumanoidNames()
		for hum, name in pairs(humanoidOriginals) do
			if hum.Parent then
				pcall(function()
					hum.DisplayName = name
				end)
			end
		end

		table.clear(humanoidOriginals)
	end

	local function connectWatchers()
		local pGui = player:FindFirstChild("PlayerGui")
		if pGui then
			table.insert(visualConnections, Session.Connect(pGui.DescendantAdded, onAdded))
		end

		pcall(function()
			local coreGui = game:GetService("CoreGui")
			table.insert(visualConnections, Session.Connect(coreGui.DescendantAdded, onAdded))
		end)

		local function hookCharacter(p, initial)
			local sessionId = nameSession
			local function bind(char, initialScan)
				if not isActive or sessionId ~= nameSession or p.Character ~= char or not p.Parent then return end
				ConnectionManager.CleanupList(characterConnections[p])
				local connections = ConnectionManager.newList()
				characterConnections[p] = connections
				if not isActive or not char then return end
				connections[1] = Session.Connect(char.DescendantAdded, onAdded)
				if not initialScan then
					for _, descendant in ipairs(char:GetDescendants()) do
						if isTextObject(descendant) then onAdded(descendant) end
					end
				end
				local hum = char:FindFirstChildOfClass("Humanoid") or char:WaitForChild("Humanoid", 5)
				if not hum or not isActive or sessionId ~= nameSession or p.Character ~= char then return end
				if humanoidOriginals[hum] == nil then humanoidOriginals[hum] = hum.DisplayName end
				local fake = fakeFor(p)
				if hum.DisplayName ~= fake then hum.DisplayName = fake end
			end
			playerConnections[p] = ConnectionManager.newList({
				Session.Connect(p.CharacterAdded, bind),
				Session.Connect(p.CharacterRemoving, function()
					ConnectionManager.CleanupList(characterConnections[p])
					characterConnections[p] = nil
				end),
			})
			if p.Character then Session.Spawn(bind, p.Character, initial) end
		end

		for _, p in ipairs(Session.Players()) do hookCharacter(p, true) end

		local function playersChanged()
			if not isActive then
				return
			end

			rebuildPairs()
			pcall(applyHumanoidNames)
			Session.Spawn(quickRefresh)
		end

		table.insert(visualConnections, Session.Connect(Players.PlayerAdded, function(p)
			hookCharacter(p)
			playersChanged()
		end))

		table.insert(visualConnections, Session.Connect(Players.PlayerRemoving, function(p)
			ConnectionManager.CleanupList(playerConnections[p])
			ConnectionManager.CleanupList(characterConnections[p])
			playerConnections[p], characterConnections[p], fakeNames[p] = nil, nil, nil
			Session.Defer(playersChanged)
		end))
	end

	local function startHumanoidLoop()
		local sessionId = nameSession
		Session.Spawn(function()
			while isActive and sessionId == nameSession and Session.Active do
				pcall(applyHumanoidNames)
				task.wait(0.3)
			end
		end)
	end

	function updateSystem()
		if fakeNameEnabled then
			if not isActive then
				isActive = true
				nameSession += 1
				table.clear(fakeNames)
				fakeCounter = 0
				rebuildPairs()
				connectWatchers()
				startHumanoidLoop()
				Session.Spawn(fullScan)
			else
				rebuildPairs()
				Session.Spawn(quickRefresh)
			end
		elseif isActive then
			isActive = false
			nameSession += 1
			scanId += 1
			ConnectionManager.CleanupList(visualConnections)
			for _, connections in pairs(characterConnections) do ConnectionManager.CleanupList(connections) end
			for _, connections in pairs(playerConnections) do ConnectionManager.CleanupList(connections) end
			table.clear(characterConnections)
			table.clear(playerConnections)
			table.clear(watchedTexts)
			for v, data in pairs(originalData) do
				if v and v.Parent and v.Text ~= data.Text then
					pcall(function()
						v.Text = data.Text
					end)
				end
			end

			originalData = {}
			restoreHumanoidNames()
			table.clear(replacePairs)
			table.clear(fakeNames)
			fakeCounter = 0
		end
	end

	UIElements.TogFakeName = Persist.Control(Tabs.Identidad, "Toggle", "TogFakeName", {
		Title = "Enable fake name",
		Value = false,
		Callback = function(s)
			fakeNameEnabled = s
			updateSystem()
		end
	}, function()
		return fakeNameEnabled
	end)
end


do
	Session.Spawn(function()
		task.wait(0.3)
		local ranks = {}
		for index, key in ipairs({ "GfxNoche", "GfxAtardecer", "GfxSinVida", "GfxFinal", "GfxSkype", "GfxAntiLag", "DropFloatButtons", "EmoteSelected", "TogFloatButtons", "TogEmoteSpam", "DropAutoShootPart", "DropSilentAimPart", "TogSilentAimManual", "TogAutoShoot", "TogAutoShootAgr", "TogEquipGun", "ColEsp", "TogEspGl", "TogEspBox", "TogEspName", "TogEsp", "SliHitboxSize", "ColHitbox", "TogHitboxInvisible", "TogHitbox", "TogKillAll", "TogAutoLanzar", "TogSilentCuchillo", "TogCuchilloTp", "TogWallCuchillo", "TogRafagaVisual", "DropModoAuto", "SliRafaga", "SliCadaRafaga", "TogInvisible", "SliSpeed", "SliJumpPower", "SliFly", "TogNoclip", "TogSpeed", "TogInfJump", "TogFly", "TogAutoFarmEvent", "DropDuelType", "DropPlatformRow", "TogAutoTPMain", "TogAutoTPAlt", "TogEfectos", "DropEfecto", "TogVerFundador", "TogVerMod", "TogTelaMov", "DropKillSound", "DropShootSound", "SliKillSoundVolume", "TogKillSound", "TogShootReload", "TogHeadless", "TogKorblox", "TogFakeName" }) do ranks[key] = index end
		table.sort(Persist.Order, function(a, b) return (ranks[a] or math.huge) < (ranks[b] or math.huge) end)
		local data = Persist.Data
		Persist.Loading = true
		if Persist.AutoSave and type(data) == "table" and type(data.Values) == "table" then
			local applied = 0
			for _, key in ipairs(Persist.Order) do
				local item = Persist.Items[key]
				local value = data.Values[key]
				if item and value ~= nil then
					pcall(item.Set, value)
					applied += 1
					if applied % 2 == 0 then
						task.wait()
					end
				end
			end
		end

		Persist.Loading = false
		Persist.Ready = true
		Window:FinishInitialization(Grupos.Principal)
		Persist.Save(true)
		Session.Spawn(function()
			local lastPrune = os.clock()
			while Session.Active and not Session.Closing do
				task.wait(1)
				if not Session.Active or Session.Closing then break end
				local now = os.clock()
				if Persist.Dirty and now - Persist.DirtyAt >= Persist.Debounce then
					Persist.Save()
				elseif not Persist.Dirty and now - Persist.LastWrite >= Persist.TimeInterval then
					Persist.Save(false, true)
				end
				if now - lastPrune >= 30 then
					Session.Prune()
					lastPrune = now
				end
			end
		end)

		Session.Connect(Players.PlayerRemoving, function(p)
			if p == player then
				Persist.Save(true)
			end
		end)
	end)
end
