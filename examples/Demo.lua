local B0XazUI = _G.B0XazUI

if not B0XazUI then
	B0XazUI = loadstring(game:HttpGet(
		"https://raw.githubusercontent.com/B0Xaz1/B0XazUI/main/init.lua"
	))()
end

local UI = B0XazUI:Load()

----------------------------------------------------------------------
-- Window
----------------------------------------------------------------------

local Window = UI:CreateWindow({
	Title = "b0xaz ui",
	SubTitle = "v" .. B0XazUI.Version,
	Size = Vector2.new(560, 520),
	ToggleKey = Enum.KeyCode.RightShift, -- hide / show the whole UI
})
