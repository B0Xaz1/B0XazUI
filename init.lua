--[[
	B0XazUI / init.lua
	====================================================================
	Entry point. This is the ONLY file you load with loadstring(); it
	bootstraps the global namespace and then pulls down the rest of the
	engine from the module tree, in dependency order.

	Executor usage:

		local B0XazUI = loadstring(game:HttpGet(
			"https://raw.githubusercontent.com/B0Xaz1/B0XazUI/main/init.lua"
		))()

		local UI = B0XazUI:Load()
		local Window = UI:CreateWindow({ Title = "My UI" })

	Re-executing loads the newest version cleanly:
	  * Any previous B0XazUI instance (Windows, ScreenGui, popups,
	    notifications, global input listeners) is torn down first.
	  * When loading from GitHub, the latest commit SHA on the target
	    branch is resolved via uncached endpoints so CDN/executor caches
	    never serve stale modules (or a stale init.lua).

	Module contract
	--------------------------------------------------------------------
	Every file under Core/ returns a single function:

		return function(UI) ... end

	`UI` is the shared namespace (Theme, Util, Components, Elements...).
	init.lua injects it, so modules never touch globals and load order
	is the only thing that matters. See MODULES below.
	====================================================================
]]

local B0XazUI = {}

B0XazUI.Version = "1.1.0"
B0XazUI.Repo = "B0Xaz1/B0XazUI"
B0XazUI.Branch = "main"
B0XazUI.Loaded = false
B0XazUI.UI = nil
B0XazUI.BaseUrl = nil
B0XazUI.Commit = nil
B0XazUI._SupportsReexec = true
B0XazUI._ExtraModules = {}

-- Ordered manifest. Dependency order matters:
--   Env  ->  Theme  ->  Util  ->  Components  ->  Elements  ->  Library
local MODULES = {
	"Core/Env.lua",
	"Core/Theme.lua",

	"Core/Util/Color.lua",
	"Core/Util/Signal.lua",
	"Core/Util/Tween.lua",
	"Core/Util/Create.lua",
	"Core/Util/Draggable.lua",
	"Core/Util/Layout.lua",
	"Core/Util/Popup.lua",

	"Core/Components/Window.lua",
	"Core/Components/Tab.lua",
	"Core/Components/Section.lua",
	"Core/Components/Notification.lua",

	"Core/Elements/Label.lua",
	"Core/Elements/Button.lua",
	"Core/Elements/Toggle.lua",
	"Core/Elements/Slider.lua",
	"Core/Elements/Dropdown.lua",
	"Core/Elements/Textbox.lua",
	"Core/Elements/Keybind.lua",
	"Core/Elements/ColorPicker.lua",

	"Core/Library.lua",
}

B0XazUI.Modules = MODULES

----------------------------------------------------------------------
-- Bootstrap helpers (kept inline so we can fetch Core/Env.lua itself)
----------------------------------------------------------------------

local nonceCounter = 0

local function genv()
	if typeof(getgenv) == "function" then
		local ok, g = pcall(getgenv)
		if ok and type(g) == "table" then
			return g
		end
	end
	return _G
end

local function nextNonce()
	nonceCounter = nonceCounter + 1
	local t = 0
	local c = 0
	if type(os) == "table" then
		if typeof(os.time) == "function" then
			local ok, val = pcall(os.time)
			if ok and type(val) == "number" then
				t = val
			end
		end
		if typeof(os.clock) == "function" then
			local ok, val = pcall(os.clock)
			if ok and type(val) == "number" then
				c = math.floor(val * 1000)
			end
		end
	end
	return string.format("%d_%d_%d", t, c, nonceCounter)
end

local function withCacheBuster(url, nonce)
	local sep = string.find(url, "?", 1, true) and "&" or "?"
	return url .. sep .. "_=" .. tostring(nonce or nextNonce())
end

local function bootstrapHttpGet(url, requestOptions)
	requestOptions = requestOptions or {}

	-- Preferred: the engine-agnostic method on DataModel.
	if typeof(game) == "Instance" then
		local ok, res = pcall(function()
			return game:HttpGet(url)
		end)
		if ok and type(res) == "string" and #res > 0 then
			return res
		end
	end

	-- Fallback: table-style request functions (Synapse X / Script-Ware /
	-- KRNL / Fluxus / Electron and friends).
	local requestImpls = {
		function()
			return syn and syn.request
		end,
		function()
			return http_request
		end,
		function()
			return request
		end,
		function()
			return fluxus and fluxus.request
		end,
		function()
			return (getgenv and getgenv().request) or nil
		end,
	}

	for i = 1, #requestImpls do
		local ok, fn = pcall(requestImpls[i])
		if ok and typeof(fn) == "function" then
			local req = { Url = url, Method = "GET" }
			if requestOptions.NoCache then
				req.Headers = {
					["Cache-Control"] = "no-cache",
					["Pragma"] = "no-cache",
				}
			end

			local ok2, res = pcall(function()
				return fn(req)
			end)
			if ok2 and type(res) == "table" then
				local status = res.StatusCode
				if status ~= nil then
					if status >= 200 and status < 300 and type(res.Body) == "string" and #res.Body > 0 then
						return res.Body
					end
					-- Server responded with a non-2xx status; don't retry the same URL on alias wrappers.
					return nil
				elseif type(res.Body) == "string" and #res.Body > 0 then
					return res.Body
				end
			end
		end
	end

	return nil
end

local function compile(source, name)
	if typeof(loadstring) == "function" then
		return loadstring(source, "=" .. name)
	end
	return load(source, "=" .. name)
end

local function isFullCommitSha(ref)
	return type(ref) == "string" and #ref == 40 and string.match(ref, "^%x+$") ~= nil
end

local function parsePktLineRef(body, branch)
	if type(body) ~= "string" or #body < 44 then
		return nil
	end

	local targetHead = "refs/heads/" .. branch
	local targetTag = "refs/tags/" .. branch
	local targetPeeledTag = targetTag .. "^{}"
	local tagSha, peeledTagSha

	local pos = 1
	while pos + 3 <= #body do
		local lenHex = string.sub(body, pos, pos + 3)
		local len = tonumber(lenHex, 16)
		if not len then
			break
		end

		if len == 0 then
			pos = pos + 4
		else
			if len < 4 or pos + len - 1 > #body then
				break
			end
			local pkt = string.sub(body, pos + 4, pos + len - 1)
			pos = pos + len

			local nul = string.find(pkt, "\0", 1, true)
			if nul then
				pkt = string.sub(pkt, 1, nul - 1)
			end
			pkt = string.gsub(pkt, "[\r\n]+$", "")

			local sha, ref = string.match(pkt, "^(%x+)%s+(.+)$")
			if sha and isFullCommitSha(sha) and ref then
				if ref == targetHead or (branch == "HEAD" and ref == "HEAD") then
					return sha
				elseif ref == targetPeeledTag then
					peeledTagSha = sha
				elseif ref == targetTag then
					tagSha = sha
				end
			end
		end
	end

	return peeledTagSha or tagSha
end

--- Resolves the latest commit SHA for `repo` / `branch` via uncached GitHub
-- endpoints so raw.githubusercontent.com CDN / executor URL caches cannot
-- return stale files after a push. Returns nil if offline or unreachable.
local function resolveLatestCommit(repo, branch, nonce)
	if type(repo) ~= "string" or repo == "" or type(branch) ~= "string" or branch == "" then
		return nil
	end
	if isFullCommitSha(branch) then
		return branch
	end

	-- 1. Atom feed: Cache-Control max-age=0, pure UTF-8 XML, no REST API rate limit.
	local atomUrl = withCacheBuster(string.format("https://github.com/%s/commits/%s.atom", repo, branch), nonce)
	local atom = bootstrapHttpGet(atomUrl, { NoCache = true })
	if atom then
		local sha = string.match(atom, "Grit::Commit/(%x+)")
		if isFullCommitSha(sha) then
			return sha
		end
	end

	-- 2. GitHub REST commits endpoint (handles tags / short SHAs / special branch names).
	local apiUrl = withCacheBuster(string.format("https://api.github.com/repos/%s/commits/%s", repo, branch), nonce)
	local json = bootstrapHttpGet(apiUrl, { NoCache = true })
	if json then
		local sha = string.match(json, '"sha"%s*:%s*"(%x+)"')
		if isFullCommitSha(sha) then
			return sha
		end
	end

	-- 3. Git Smart HTTP advertisement (no query string allowed on info/refs).
	local refsUrl = string.format("https://github.com/%s.git/info/refs?service=git-upload-pack", repo)
	local refsBody = bootstrapHttpGet(refsUrl, { NoCache = true })
	if refsBody then
		local sha = parsePktLineRef(refsBody, branch)
		if isFullCommitSha(sha) then
			return sha
		end
	end

	return nil
end

local function sweepStaleScreenGuis()
	local holders = {}
	local seenHolders = {}

	local function addHolder(fn)
		local ok, holder = pcall(fn)
		if ok and typeof(holder) == "Instance" and not seenHolders[holder] then
			seenHolders[holder] = true
			table.insert(holders, holder)
		end
	end

	if typeof(gethui) == "function" then
		addHolder(gethui)
	end
	if typeof(get_hidden_gui) == "function" then
		addHolder(get_hidden_gui)
	end
	if typeof(game) == "Instance" then
		addHolder(function()
			return game:GetService("CoreGui")
		end)
		addHolder(function()
			local players = game:GetService("Players")
			local lp = players and players.LocalPlayer
			return lp and lp:FindFirstChildOfClass("PlayerGui")
		end)
	end

	for i = 1, #holders do
		local ok, children = pcall(function()
			return holders[i]:GetChildren()
		end)
		if ok and type(children) == "table" then
			for j = 1, #children do
				local child = children[j]
				pcall(function()
					if child:IsA("ScreenGui") then
						local tagged = false
						local okAttr, attr = pcall(function()
							return child:GetAttribute("B0XazUI")
						end)
						if okAttr and attr == true then
							tagged = true
						end
						if tagged or child.Name == "B0XazUI" then
							child:Destroy()
						end
					end
				end)
			end
		end
	end
end

----------------------------------------------------------------------
-- Cleanup / Unload
----------------------------------------------------------------------

--- Tears down any running B0XazUI instance and stale ScreenGuis so
-- re-executing the script never leaves duplicate windows or listeners.
function B0XazUI:Unload()
	local g = genv()
	local seen = {}
	local targets = { self.UI }

	if type(g) == "table" then
		table.insert(targets, g.B0XazUI_UI)
	end
	if type(_G) == "table" then
		table.insert(targets, _G.B0XazUI_UI)
	end

	for i = 1, #targets do
		local ui = targets[i]
		if type(ui) == "table" and not seen[ui] then
			seen[ui] = true
			if typeof(ui.Destroy) == "function" then
				pcall(function()
					ui:Destroy()
				end)
			end
		end
	end

	if type(g) == "table" then
		g.B0XazUI_UI = nil
	end
	if type(_G) == "table" then
		_G.B0XazUI_UI = nil
	end

	sweepStaleScreenGuis()

	self.UI = nil
	self.Loaded = false
	self.Commit = nil
	return self
end

----------------------------------------------------------------------
-- Loader
----------------------------------------------------------------------

--- Fetch + build the engine. Returns the shared UI namespace.
-- Re-executing :Load() tears down any prior instance and fetches the
-- newest version unless options.Force == false.
-- @param options table|nil  { Branch, Repo, BaseUrl, Force, Silent, Latest, ReloadInit, CacheBust, DestroyExisting }
function B0XazUI:Load(options)
	options = options or {}

	if options.Force == false and self.Loaded and self.UI and not self.UI._Destroyed then
		return self.UI
	end

	local g = genv()
	local branch = options.Branch or g.B0XAZUI_BRANCH or self.Branch
	local repo = options.Repo or g.B0XAZUI_REPO or self.Repo
	local silent = options.Silent
	local destroyExisting = options.DestroyExisting ~= false
	local nonce = nextNonce()

	local function log(fmt, ...)
		if not silent then
			print(string.format("[B0XazUI] " .. fmt, ...))
		end
	end

	local baseUrl = options.BaseUrl
	local resolvedCommit = nil
	local cacheBustModules = false

	if baseUrl then
		if string.sub(baseUrl, -1) ~= "/" then
			baseUrl = baseUrl .. "/"
		end
		cacheBustModules = (options.CacheBust == true)
	else
		local useLatest = (options.Latest ~= false) and (g.B0XAZUI_LATEST ~= false)
		if useLatest then
			resolvedCommit = resolveLatestCommit(repo, branch, nonce)
		end

		local ref = resolvedCommit or branch
		baseUrl = string.format("https://raw.githubusercontent.com/%s/%s/", repo, ref)
		cacheBustModules = (options.CacheBust ~= false)

		-- If the caller ran a cached init.lua (CDN or executor cache), pull
		-- and delegate to the newest commit's init.lua once before loading.
		local reloadInit = (options.ReloadInit ~= false) and (g.B0XAZUI_RELOAD_INIT ~= false)
		if reloadInit and resolvedCommit and options._BootstrappedSha ~= resolvedCommit then
			local initUrl = baseUrl .. "init.lua"
			if cacheBustModules then
				initUrl = withCacheBuster(initUrl, nonce)
			end

			local initSource = bootstrapHttpGet(initUrl, { NoCache = true })
			if initSource then
				local chunk = compile(initSource, "init.lua")
				if chunk then
					local ok, fresh = pcall(chunk)
					if ok and type(fresh) == "table" and type(fresh.Load) == "function" and fresh._SupportsReexec == true then
						if type(self._ExtraModules) == "table" then
							for i = 1, #self._ExtraModules do
								local modPath = self._ExtraModules[i]
								local exists = false
								for j = 1, #(fresh.Modules or {}) do
									if fresh.Modules[j] == modPath then
										exists = true
										break
									end
								end
								if not exists and typeof(fresh.AddModule) == "function" then
									fresh:AddModule(modPath)
								end
							end
						end

						local nextOptions = {}
						for k, v in pairs(options) do
							nextOptions[k] = v
						end
						nextOptions.Branch = branch
						nextOptions.Repo = repo
						nextOptions._BootstrappedSha = resolvedCommit

						local freshUI = fresh:Load(nextOptions)

						self.Version = fresh.Version
						self.Repo = fresh.Repo
						self.Branch = fresh.Branch
						self.Commit = fresh.Commit
						self.BaseUrl = fresh.BaseUrl
						self.Modules = fresh.Modules
						self.UI = freshUI
						self.Loaded = fresh.Loaded

						return freshUI
					end
				end
			end
		end
	end

	log("loading %d modules from %s", #self.Modules, baseUrl)

	-- Fetch and compile everything before tearing down the live UI so a
	-- transient network/syntax error doesn't leave the player without a UI.
	local compiledModules = {}
	for i = 1, #self.Modules do
		local path = self.Modules[i]
		local url = baseUrl .. path
		if cacheBustModules then
			url = withCacheBuster(url, nonce)
		end

		local source = bootstrapHttpGet(url, { NoCache = true })
		if not source then
			error(string.format(
				"[B0XazUI] Failed to fetch module %q\n  url: %s\n  Make sure the executor can reach raw.githubusercontent.com.",
				path,
				url
			), 0)
		end

		local chunk, compileErr = compile(source, path)
		if not chunk then
			error(string.format("[B0XazUI] Failed to compile module %q: %s", path, tostring(compileErr)), 0)
		end

		local moduleFn = chunk()
		if typeof(moduleFn) ~= "function" then
			error(string.format(
				"[B0XazUI] Module %q must return a function(UI). Got: %s",
				path,
				typeof(moduleFn)
			), 0)
		end

		compiledModules[i] = { path = path, fn = moduleFn }
	end

	if destroyExisting then
		self:Unload()
	end

	self.BaseUrl = baseUrl
	self.Commit = resolvedCommit

	-- Shared namespace handed to every module.
	local UI = {
		Version = self.Version,
		Commit = self.Commit,
		BaseUrl = self.BaseUrl,

		Util = {},
		Components = {},
		Elements = {},

		Windows = {},
		Notifications = {},
		Connections = {},
		_DestroyCallbacks = {},
		_ThemeBindings = {},
		_Destroyed = false,
		ScreenGui = nil,
	}

	for i = 1, #compiledModules do
		local entry = compiledModules[i]
		local ok, err = pcall(entry.fn, UI)
		if not ok then
			error(string.format("[B0XazUI] Module %q threw while loading: %s", entry.path, tostring(err)), 0)
		end
	end

	if typeof(UI.Initialize) ~= "function" then
		error("[B0XazUI] Core/Library.lua did not register UI.Initialize().", 0)
	end

	UI:Initialize()

	self.UI = UI
	self.Loaded = true

	log("ready (v%s%s)", self.Version, self.Commit and (" @ " .. string.sub(self.Commit, 1, 7)) or "")
	return UI
end

--- Returns the already-loaded namespace (or loads it on demand).
function B0XazUI:Get(options)
	if not self.Loaded or not self.UI or self.UI._Destroyed then
		return self:Load(options)
	end
	return self.UI
end

--- Append extra module paths (your own elements, for example).
function B0XazUI:AddModule(path)
	table.insert(self.Modules, path)
	self._ExtraModules = self._ExtraModules or {}
	table.insert(self._ExtraModules, path)
	return self
end

return B0XazUI
