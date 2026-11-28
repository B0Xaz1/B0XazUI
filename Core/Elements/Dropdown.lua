--[[
	Core/Elements/Dropdown.lua
	====================================================================
	Select (or multi-select) list, in the original's shape: a small
	label above a bordered box, the chosen value inside the box, a "+"
	pinned to its right edge. The list expands inline below the box,
	so nothing is clipped by the page's scrolling frame.

		hitbox priority
		+------------------------------------------+
		| Head                                   + |
		+------------------------------------------+
		| Head                                       <- selected = accent
		| Torso
		| Limbs

		Section:AddDropdown({
			Name     = "hitbox priority",
			Options  = { "Head", "Torso", "Limbs" },
			Default  = "Head",
			Multi    = false,
			Callback = function(value) end,
		})

	Options may be plain strings/numbers, or tables of the form
	{ Text = "Fast", Value = 1 } when you want a display name that
	differs from the value handed to the callback.
	====================================================================
]]

return function(UI)
	local Theme = UI.Theme
	local Create = UI.Util.Create
	local Tween = UI.Util.Tween

	local Dropdown = {}
	Dropdown.__index = Dropdown

	local OPTION_HEIGHT = 17

	--- Normalises an option entry into { Text, Value }.
	local function normalise(option, index)
		if type(option) == "table" then
			return {
				Text = tostring(option.Text or option.Name or option.Value or ""),
				Value = option.Value ~= nil and option.Value or option.Text,
			}
		end
		return { Text = tostring(option), Value = option, Index = index }
	end

	function Dropdown.New(section, config)
		config = config or {}

		local self = setmetatable({}, Dropdown)

		self.UI = UI
		self.Section = section
		self.Name = config.Name or config.Title or "Dropdown"
		self.Type = "Dropdown"
		self.Multi = config.Multi == true
		self.Callback = config.Callback
		self.Options = {}
		self.Open = false
		self.Bin = UI.Util.Bin.new()
		self.Changed = UI.Util.Signal.new()
		self.OptionButtons = {}

		self.MaxVisible = config.MaxVisible or 6

		if self.Multi then
			self.Value = {}
			if type(config.Default) == "table" then
				for i = 1, #config.Default do
					self.Value[tostring(config.Default[i])] = true
				end
			end
		else
			self.Value = config.Default
		end

		------------------------------------------------------------------
		-- Layout
		------------------------------------------------------------------
		local Frame = Create("Frame", {
			Name = self.Name,
			BackgroundTransparency = 1,
			BorderSizePixel = 0,
			AutomaticSize = Enum.AutomaticSize.Y,
			Size = UDim2.new(1, 0, 0, 0),
			ZIndex = 1,
		})
		Create.List(3, Frame, Enum.HorizontalAlignment.Left)

		local TextLabel = Create.Label({
			Name = "Text",
			BackgroundTransparency = 1,
			Size = UDim2.new(1, 0, 0, Theme.LabelRowHeight),
			Text = self.Name,
			Font = Theme.Font,
			TextSize = Theme.TextSize,
			TextColor3 = Theme.TextDim,
			ZIndex = 2,
			Parent = Frame,
		})
		UI:BindTheme(TextLabel, "TextColor3", "TextDim")

		local Box = Create.Button({
			Name = "Box",
			BackgroundColor3 = Theme.Input,
			BorderSizePixel = 0,
			Size = UDim2.new(1, 0, 0, Theme.BoxHeight),
			Text = "",
			ZIndex = 2,
			Parent = Frame,
		})
		UI:BindTheme(Box, "BackgroundColor3", "Input")
		if Theme.ElementCornerRadius > 0 then
			Create.Corner(Theme.ElementCornerRadius, Box)
		end
		local boxStroke = Create.Stroke(Theme.StrokeSoft, 1, Box)
		UI:BindTheme(boxStroke, "Color", "StrokeSoft")

		local ValueLabel = Create.Label({
			Name = "Value",
			BackgroundTransparency = 1,
			Size = UDim2.new(1, -26, 1, 0),
			Position = UDim2.new(0, 7, 0, 0),
			Text = "",
			Font = Theme.Font,
			TextSize = Theme.TextSize,
			TextColor3 = Theme.Text,
			TextXAlignment = Enum.TextXAlignment.Left,
			TextTruncate = Enum.TextTruncate.AtEnd,
			ZIndex = 3,
			Parent = Box,
		})
		UI:BindTheme(ValueLabel, "TextColor3", "Text")

		local Plus = Create.Label({
			Name = "Chevron",
			BackgroundTransparency = 1,
			Size = UDim2.new(0, 14, 1, 0),
			AnchorPoint = Vector2.new(1, 0),
			Position = UDim2.new(1, -4, 0, 0),
			Text = Theme.Icons.Down, -- "+"
			Font = Theme.Font,
			TextSize = Theme.TextSize,
			TextColor3 = Theme.TextFaint,
			TextXAlignment = Enum.TextXAlignment.Center,
			ZIndex = 3,
			Parent = Box,
		})
		UI:BindTheme(Plus, "TextColor3", "TextFaint")

		------------------------------------------------------------------
		-- Option list (inline, collapsible)
		------------------------------------------------------------------
		local List = Create("ScrollingFrame", {
			Name = "List",
			BackgroundColor3 = Theme.Input,
			BorderSizePixel = 0,
			Size = UDim2.new(1, 0, 0, 0),
			CanvasSize = UDim2.new(0, 0, 0, 0),
			ScrollBarThickness = 2,
			ScrollBarImageColor3 = Theme.Scrollbar,
			ScrollBarImageTransparency = 0.4,
			ScrollingDirection = Enum.ScrollingDirection.Y,
			ZIndex = 2,
			Parent = Frame,
		})
		UI:BindTheme(List, "BackgroundColor3", "Input")
		local listStroke = Create.Stroke(Theme.StrokeSoft, 1, List)
		UI:BindTheme(listStroke, "Color", "StrokeSoft")
		self.ListStroke = listStroke
		-- A 0-height list still draws its outline as a stray line, so the
		-- outline only exists while the list is open.
		listStroke.Enabled = false
		Create.Padding(2, 2, 2, 2, List)

		local listLayout = Create.List(0, List, Enum.HorizontalAlignment.Left)

		self.Frame = Frame
		self.Header = Box -- alias: older call sites used the header as the click target
		self.Box = Box
		self.TextLabel = TextLabel
		self.ValueLabel = ValueLabel
		self.Chevron = Plus
		self.List = List
		self.ListLayout = listLayout

		------------------------------------------------------------------
		-- Interaction
		------------------------------------------------------------------
		self.Bin:Add(Box.MouseEnter:Connect(function()
			Tween.Fast(boxStroke, { Color = Theme.Stroke })
		end))

		self.Bin:Add(Box.MouseLeave:Connect(function()
			Tween.Fast(boxStroke, { Color = Theme.StrokeSoft })
		end))

		self.Bin:Add(Box.MouseButton1Click:Connect(function()
			self:SetOpen(not self.Open)
		end))

		self.RefreshList = self:_makeRefresher()

		self:SetOptions(config.Options or {}, true)
		self:_paintDisplay()

		section:AddElement(Frame, self)
		return self
	end

	Dropdown.new = Dropdown.New

	----------------------------------------------------------------------
	-- Internals
	----------------------------------------------------------------------

	function Dropdown:_makeRefresher()
		local function refresh(animate)
			if typeof(self.ListLayout) ~= "Instance" then
				return
			end

			local ok, content = pcall(function()
				return self.ListLayout.AbsoluteContentSize
			end)
			content = (ok and typeof(content) == "Vector2") and content.Y or 0

			local maxHeight = self.MaxVisible * OPTION_HEIGHT + 6
			local height = math.min(content, maxHeight)

			self.List.CanvasSize = UDim2.new(0, 0, 0, content)

			if not self.Open then
				self.ListStroke.Enabled = false
				self.List.Size = UDim2.new(1, 0, 0, 0)
				return
			end

			self.ListStroke.Enabled = true
			if animate then
				Tween.Play(self.List, Theme.TweenSpeed, { Size = UDim2.new(1, 0, 0, height) })
			else
				self.List.Size = UDim2.new(1, 0, 0, height)
			end
		end

		if typeof(self.ListLayout) == "Instance" then
			local ok, connection = pcall(function()
				return self.ListLayout:GetPropertyChangedSignal("AbsoluteContentSize"):Connect(function()
					refresh(true)
				end)
			end)
			if ok and connection then
				self.Bin:Add(connection)
			end
		end

		return refresh
	end

	function Dropdown:_isSelected(value)
		if self.Multi then
			return self.Value[tostring(value)] == true
		end
		return self.Value == value
	end

	function Dropdown:_paintOption(button, option)
		local selected = self:_isSelected(option.Value)

		button.BackgroundTransparency = 1
		local label = button:FindFirstChild("Text")
		if label then
			-- Selected options light up in the accent, like the reference.
			label.TextColor3 = selected and Theme.AccentSoft or Theme.TextDim
		end
	end

	function Dropdown:_buildOption(option)
		local button = Create.Button({
			Name = option.Text,
			BackgroundColor3 = Theme.ElementHover,
			BackgroundTransparency = 1,
			BorderSizePixel = 0,
			Size = UDim2.new(1, 0, 0, OPTION_HEIGHT),
			Text = "",
			ZIndex = 3,
			Parent = self.List,
		})

		Create.Label({
			Name = "Text",
			BackgroundTransparency = 1,
			Size = UDim2.new(1, -12, 1, 0),
			Position = UDim2.new(0, 7, 0, 0),
			Text = option.Text,
			Font = Theme.Font,
			TextSize = Theme.TextSize,
			TextColor3 = Theme.TextDim,
			ZIndex = 4,
			Parent = button,
		})

		self:_paintOption(button, option)

		table.insert(self.OptionButtons, button)

		table.insert(self.OptionConnections, button.MouseEnter:Connect(function()
			if not self:_isSelected(option.Value) then
				Tween.Fast(button, { BackgroundTransparency = 0 })
			end
		end))

		table.insert(self.OptionConnections, button.MouseLeave:Connect(function()
			Tween.Fast(button, { BackgroundTransparency = 1 })
		end))

		table.insert(self.OptionConnections, button.MouseButton1Click:Connect(function()
			self:_onOptionClicked(option)
		end))

		return button
	end

	function Dropdown:_onOptionClicked(option)
		if self.Multi then
			local key = tostring(option.Value)
			if self.Value[key] then
				self.Value[key] = nil
			else
				self.Value[key] = true
			end
		else
			if self.Value == option.Value then
				self:SetOpen(false)
				return
			end
			self.Value = option.Value
		end

		self:_paintDisplay()
		self:_paintOptions()

		if not self.Multi then
			self:SetOpen(false)
		end

		self:_fire()
	end

	function Dropdown:_paintOptions()
		for i = 1, #self.OptionButtons do
			local button = self.OptionButtons[i]
			local option = self.Options[i]
			if option then
				self:_paintOption(button, option)
			end
		end
	end

	function Dropdown:_paintDisplay()
		if self.Multi then
			local names = {}
			for i = 1, #self.Options do
				if self.Value[tostring(self.Options[i].Value)] then
					table.insert(names, self.Options[i].Text)
				end
			end

			if #names == 0 then
				self.ValueLabel.Text = "None"
			elseif #names <= 2 then
				self.ValueLabel.Text = table.concat(names, ", ")
			else
				self.ValueLabel.Text = string.format("%d selected", #names)
			end
		else
			local display = ""
			if self.Value ~= nil then
				display = tostring(self.Value)
				for i = 1, #self.Options do
					if self.Options[i].Value == self.Value then
						display = self.Options[i].Text
						break
					end
				end
			end
			self.ValueLabel.Text = display
		end
	end

	function Dropdown:_fire()
		local value = self:GetValue()

		if typeof(self.Callback) == "function" then
			local ok, err = pcall(self.Callback, value, self)
			if not ok then
				warn(string.format("[B0XazUI] Dropdown %q callback error: %s", self.Name, tostring(err)))
			end
		end

		self.Changed:Fire(value, self)
	end

	----------------------------------------------------------------------
	-- API
	----------------------------------------------------------------------

	function Dropdown:SetOptions(options, silent)
		self.Options = {}
		self.OptionButtons = {}
		self.OptionConnections = self.OptionConnections or {}

		-- Clear existing buttons and their connections.
		for i = 1, #self.OptionConnections do
			pcall(function()
				self.OptionConnections[i]:Disconnect()
			end)
		end
		self.OptionConnections = {}

		local children = self.List:GetChildren()
		for i = 1, #children do
			if children[i].ClassName ~= "UIListLayout"
				and children[i].ClassName ~= "UIPadding"
				and children[i].ClassName ~= "UIStroke" then
				children[i]:Destroy()
			end
		end

		for i = 1, #options do
			local option = normalise(options[i], i)
			self.Options[i] = option
			self:_buildOption(option)
		end

		self.RefreshList(false)

		if not silent then
			self:_fire()
		end
	end

	function Dropdown:AddOption(option, silent)
		table.insert(self.Options, normalise(option, #self.Options + 1))
		self:SetOptions(self.Options, silent ~= false)
	end

	function Dropdown:RemoveOption(value)
		local filtered = {}
		for i = 1, #self.Options do
			if self.Options[i].Value ~= value then
				table.insert(filtered, self.Options[i])
			end
		end
		self:SetOptions(filtered, true)
	end

	--- For multi dropdowns pass a table of values.
	function Dropdown:SetValue(value, silent)
		if self.Multi then
			self.Value = {}
			if type(value) == "table" then
				for i = 1, #value do
					self.Value[tostring(value[i])] = true
				end
			elseif value ~= nil then
				self.Value[tostring(value)] = true
			end
		else
			self.Value = value
		end

		self:_paintDisplay()
		self:_paintOptions()

		if not silent then
			self:_fire()
		end
	end

	Dropdown.Set = Dropdown.SetValue

	function Dropdown:GetValue()
		if not self.Multi then
			return self.Value
		end

		local selected = {}
		for i = 1, #self.Options do
			if self.Value[tostring(self.Options[i].Value)] then
				table.insert(selected, self.Options[i].Value)
			end
		end
		return selected
	end

	function Dropdown:SetOpen(open)
		self.Open = open and true or false
		self.Chevron.Text = self.Open and Theme.Icons.Up or Theme.Icons.Down
		self.RefreshList(true)
	end

	function Dropdown:SetText(text)
		self.Name = tostring(text or "")
		self.TextLabel.Text = self.Name
		self.Frame.Name = self.Name
	end

	function Dropdown:SetCallback(callback)
		self.Callback = callback
	end

	function Dropdown:SetVisible(visible)
		self.Frame.Visible = visible and true or false
	end

	function Dropdown:Destroy()
		for i = 1, #(self.OptionConnections or {}) do
			pcall(function()
				self.OptionConnections[i]:Disconnect()
			end)
		end

		self.Changed:Destroy()
		self.Bin:Clean()
		UI:UnbindTheme(self.Frame)
		self.Frame:Destroy()
	end

	UI.Elements.Dropdown = Dropdown
end
