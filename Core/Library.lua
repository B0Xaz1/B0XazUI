--[[
	Core/Library.lua
	====================================================================
	Assembles the namespace: wires up the shared ScreenGui + overlay,
	exposes the public API, installs the theme registry, and adds the
	Section:Add<Element>() convenience methods once every element module
	has registered itself.

	Everything below hangs off the `UI` table that init.lua injects
	into each module, so there are no globals to collide with.
	====================================================================
]]

return function(UI)
	local Env = UI.Env
	local Theme = UI.Theme
	local Create = UI.Util.Create

	----------------------------------------------------------------------
	-- Theme registry
	----------------------------------------------------------------------

	--- Records "instance[property] should always be Theme[key]".
	function UI:BindTheme(instance, property, key)
		if typeof(instance) ~= "Instance" then
			return
		end
		if Theme[key] == nil then
			-- Assigning nil to a property errors in Roblox, so refuse the bind.
			warn(string.format("[B0XazUI] BindTheme: Theme.%s is not set (%s.%s)",
				tostring(key), instance.Name, tostring(property)))
			return
		end
		table.insert(self._ThemeBindings, {
			Instance = instance,
			Property = property,
			Key = key,
		})
		instance[property] = Theme[key]
	end

	--- Re-point an existing binding at a different theme key.
	function UI:RebindTheme(instance, property, key)
		for i = 1, #self._ThemeBindings do
			local binding = self._ThemeBindings[i]
			if binding.Instance == instance and binding.Property == property then
				binding.Key = key
				instance[property] = Theme[key]
				return
			end
		end
		self:BindTheme(instance, property, key)
	end

	--- Drops bindings for an instance and everything below it.
	function UI:UnbindTheme(instance)
		if typeof(instance) ~= "Instance" then
			return
		end
		for i = #self._ThemeBindings, 1, -1 do
			local binding = self._ThemeBindings[i]
			if binding.Instance == instance or (function()
				local ok, descendant = pcall(function()
					return binding.Instance:IsDescendantOf(instance)
				end)
				return ok and descendant
			end)() then
				table.remove(self._ThemeBindings, i)
			end
		end
	end

	--- Repaints every live element from the (possibly edited) theme.
	function UI:RefreshTheme()
		for i = #self._ThemeBindings, 1, -1 do
			local binding = self._ThemeBindings[i]
			if typeof(binding.Instance) == "Instance" then
				pcall(function()
					binding.Instance[binding.Property] = Theme[binding.Key]
				end)
			else
				table.remove(self._ThemeBindings, i)
			end
		end
	end

	--- Merge overrides into the palette and repaint.
	function UI:SetTheme(overrides)
		if type(overrides) ~= "table" then
			return
		end
		for key, value in pairs(overrides) do
			Theme[key] = value
		end
		self:RefreshTheme()
	end

	----------------------------------------------------------------------
	-- Shared instances
	----------------------------------------------------------------------

	--- The one ScreenGui every window lives in.
	function UI:GetScreenGui()
		if self.ScreenGui and self.ScreenGui.Parent then
			return self.ScreenGui
		end

		local container = Env.GetContainer()
		if not container then
			error("[B0XazUI] Could not resolve a GUI container (CoreGui/PlayerGui unavailable).", 0)
		end

		local screenGui = Create("ScreenGui", {
			Name = "B0XazUI",
			ResetOnSpawn = false,
			IgnoreGuiInset = true,
			ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
			DisplayOrder = 100,
			Attributes = {
				B0XazUI = true,
			},
			Parent = container,
		})

		Env.ProtectGui(screenGui)

		self.ScreenGui = screenGui
		self.Overlay = nil
		return screenGui
	end

	--- Full-screen, non-clipping layer for popups.
	function UI:GetOverlay()
		if self.Overlay and self.Overlay.Parent then
			return self.Overlay
		end

		local overlay = Create("Frame", {
			Name = "Overlay",
			BackgroundTransparency = 1,
			BorderSizePixel = 0,
			Size = UDim2.new(1, 0, 1, 0),
			Position = UDim2.new(0, 0, 0, 0),
			ZIndex = 150,
			Parent = self:GetScreenGui(),
		})

		self.Overlay = overlay
		return overlay
	end

	----------------------------------------------------------------------
	-- Public constructors
	----------------------------------------------------------------------

	function UI:CreateWindow(config)
		return UI.Components.Window.New(config)
	end

	UI.Window = UI.CreateWindow

	----------------------------------------------------------------------
	-- Introspection
	----------------------------------------------------------------------

	function UI:ListElements()
		local names = {}
		for key in pairs(UI.Elements) do
			table.insert(names, key)
		end
		table.sort(names)
		return names
	end

	function UI:ListComponents()
		local names = {}
		for key in pairs(UI.Components) do
			table.insert(names, key)
		end
		table.sort(names)
		return names
	end

	----------------------------------------------------------------------
	-- Teardown
	----------------------------------------------------------------------

	--- Registers a callback invoked when UI:Destroy() runs (e.g. on re-exec).
	function UI:OnDestroy(callback)
		if typeof(callback) == "function" then
			self._DestroyCallbacks = self._DestroyCallbacks or {}
			table.insert(self._DestroyCallbacks, callback)
		end
		return self
	end

	function UI:Destroy()
		if self._Destroyed then
			return
		end
		self._Destroyed = true

		if type(self._DestroyCallbacks) == "table" then
			for i = #self._DestroyCallbacks, 1, -1 do
				local cb = self._DestroyCallbacks[i]
				self._DestroyCallbacks[i] = nil
				if typeof(cb) == "function" then
					pcall(cb, self)
				end
			end
		end

		for i = #UI.Windows, 1, -1 do
			UI.Windows[i]:Destroy()
		end

		UI:ClearNotifications()
		self.NotificationContainer = nil

		if UI.Util and UI.Util.Popup and typeof(UI.Util.Popup.CloseAll) == "function" then
			pcall(UI.Util.Popup.CloseAll)
		end

		for i = #UI.Connections, 1, -1 do
			pcall(function()
				UI.Connections[i]:Disconnect()
			end)
			UI.Connections[i] = nil
		end

		self._ThemeBindings = {}

		if self.ScreenGui then
			self.ScreenGui:Destroy()
			self.ScreenGui = nil
			self.Overlay = nil
		end

		if Env.Global then
			local g = Env.Global()
			if type(g) == "table" and g.B0XazUI_UI == self then
				g.B0XazUI_UI = nil
			end
		end
		if type(_G) == "table" and _G.B0XazUI_UI == self then
			_G.B0XazUI_UI = nil
		end
	end

	----------------------------------------------------------------------
	-- Self-check
	----------------------------------------------------------------------

	local REQUIRED_COMPONENTS = { "Window", "Tab", "Section", "Notification" }
	local REQUIRED_UTIL = { "Bin", "Color", "Create", "Layout", "Popup", "Signal", "Tween" }
	local REQUIRED_THEME = {
		"Accent", "Background", "Element", "Font", "Popup", "Stroke", "Text", "TextDim", "TextSize",
	}
	local REQUIRED_ICONS = {
		"Info", "Success", "Warning", "Error",
		"Minimize", "Maximize", "Restore", "Close",
		"Expand", "Collapse", "Up", "Down", "Check",
	}

	--- Checks the assembled namespace for missing or malformed pieces.
	-- Returns a list of human-readable problems; an empty list means healthy.
	-- Runs automatically at the end of Initialize(), and can be called by hand.
	function UI:Validate()
		local issues = {}

		for _, name in ipairs(REQUIRED_COMPONENTS) do
			if type(UI.Components[name]) ~= "table" then
				table.insert(issues, "missing component: " .. name)
			end
		end

		for _, name in ipairs(REQUIRED_UTIL) do
			if type(UI.Util[name]) ~= "table" then
				table.insert(issues, "missing util: " .. name)
			end
		end

		local Section = UI.Components.Section
		for _, name in ipairs(self:ListElements()) do
			local element = UI.Elements[name]
			if type(element) ~= "table" or type(element.New) ~= "function" then
				table.insert(issues, string.format("element %s has no New()", name))
			end
			if not Section or type(Section["Add" .. name]) ~= "function" then
				table.insert(issues, string.format("Section:Add%s() is not registered", name))
			end
		end

		for _, key in ipairs(REQUIRED_THEME) do
			if Theme[key] == nil then
				table.insert(issues, "Theme." .. key .. " is not set")
			end
		end

		if type(Theme.Icons) ~= "table" then
			table.insert(issues, "Theme.Icons is not a table")
		else
			for _, key in ipairs(REQUIRED_ICONS) do
				if type(Theme.Icons[key]) ~= "string" or Theme.Icons[key] == "" then
					table.insert(issues, "Theme.Icons." .. key .. " is empty")
				end
			end
		end

		return issues
	end

	----------------------------------------------------------------------
	-- Initialize (called by init.lua after every module is loaded)
	----------------------------------------------------------------------

	function UI:Initialize()
		-- Notifications + popup dismissal are namespace-level services.
		UI.Components.Notification.Install(self)
		UI.Util.Popup.InstallOutsideClick()

		-- Section:AddToggle(...) etc. for every registered element.
		local Section = UI.Components.Section
		for elementName, element in pairs(UI.Elements) do
			local methodName = "Add" .. elementName
			if not Section[methodName] then
				Section[methodName] = function(section, config)
					return element.New(section, config or {})
				end
			end
		end

		-- Element aliases that read better at the call site.
		if not Section.Label then
			function Section:Label(config)
				return UI.Elements.Label.New(self, config or {})
			end
		end

		-- Expose the live namespace for debugging / external modules.
		if Env.Global then
			Env.Global().B0XazUI_UI = self
		end

		self.NotificationCorner = "BottomRight"

		-- Self-check: report anything the assembly got wrong, once, at load.
		for _, issue in ipairs(self:Validate()) do
			warn("[B0XazUI] " .. issue)
		end
	end
end
