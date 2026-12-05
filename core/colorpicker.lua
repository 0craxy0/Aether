local A = ...

-- Colour picker --------------------------------------------------------------
-- A saturation/value square, a hue strip and a hex field, in place of a fixed
-- list of named swatches. Everything is built from primitives the rest of the UI
-- already uses - two UIGradient overlays over a computed base colour, and one
-- ColorSequence on the hue strip - so it costs no assets and cannot 404.
--
--   A.colorPicker(parent, name, defaultColor, onChanged, legacyNames)
--
-- legacyNames maps the old stored strings ("Blue") onto colours, so a config
-- written before this widget existed still loads instead of snapping to default.

local new, tween, corner, labelFn = A.new, A.tween, A.corner, A.label
local T, FONT = A.T, A.FONT
local UIS = A.UserInputService
local sfx = A.sfx

local function clamp01(n)
	if n < 0 then return 0 elseif n > 1 then return 1 end
	return n
end

local function hexOf(c)
	return string.format("#%02X%02X%02X",
		math.floor(c.R * 255 + 0.5), math.floor(c.G * 255 + 0.5), math.floor(c.B * 255 + 0.5))
end

local function rgbOf(c)
	return string.format("%d, %d, %d",
		math.floor(c.R * 255 + 0.5), math.floor(c.G * 255 + 0.5), math.floor(c.B * 255 + 0.5))
end

local function parseHex(text)
	local raw = tostring(text or ""):gsub("%s+", ""):gsub("^#", "")
	if #raw ~= 6 or raw:find("%X") then return nil end
	local ok, c = pcall(function() return Color3.fromHex(raw) end)
	if ok and c then return c end
	return nil
end

-- Pointer maths. Horizontal mapping is unambiguous; vertical is not, because
-- UserInputService:GetMouseLocation is measured from the top of the window while
-- a GuiObject's AbsolutePosition is reported from the topbar origin.
--
-- The engine keeps that distinction even for a ScreenGui with IgnoreGuiInset:
-- an object drawn at the very top of the screen still reads AbsolutePosition.Y
-- = -36 (this is deliberate, so old UIs that hard-coded the inset keep working).
-- So the conversion is always "physical = AbsolutePosition + inset", and the
-- pointer has to have the inset subtracted from it - never added. Getting the
-- sign wrong moves the picker by twice the inset.
--
-- GuiService can fail in a stripped-down executor; when it does the offset is
-- learned from the first click, which is guaranteed to be inside the rect that
-- captured it.
local function pointerOffset()
	local ok, inset = pcall(function() return game:GetService("GuiService"):GetGuiInset().Y end)
	if not ok or type(inset) ~= "number" then return nil end
	if inset <= 0 then return 0 end
	return -inset
end

local HUE_CYCLE = ColorSequence.new({
	ColorSequenceKeypoint.new(0.000, Color3.fromRGB(255, 0, 0)),
	ColorSequenceKeypoint.new(1 / 6, Color3.fromRGB(255, 255, 0)),
	ColorSequenceKeypoint.new(2 / 6, Color3.fromRGB(0, 255, 0)),
	ColorSequenceKeypoint.new(3 / 6, Color3.fromRGB(0, 255, 255)),
	ColorSequenceKeypoint.new(4 / 6, Color3.fromRGB(0, 0, 255)),
	ColorSequenceKeypoint.new(5 / 6, Color3.fromRGB(255, 0, 255)),
	ColorSequenceKeypoint.new(1.000, Color3.fromRGB(255, 0, 0)),
})

function A.colorPicker(parent, name, defaultColor, onChanged, legacyNames)
	local row = A.rowBase(parent)
	labelFn({ Text = name, Font = FONT.med, TextSize = 12, Position = UDim2.fromOffset(11, 0), Name = name, Size = UDim2.new(1, -140, 1, 0), Parent = row })

	local swatch = new("Frame", {
		AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, -10, 0.5, 0),
		Size = UDim2.fromOffset(18, 18), BackgroundColor3 = defaultColor, BorderSizePixel = 0, Parent = row,
	}, { new("UICorner", { CornerRadius = UDim.new(0, 5) }) })
	new("UIStroke", { Color = T.stroke, Transparency = 0.2, Thickness = 1, Parent = swatch })

	local hexLabel = labelFn({
		Text = hexOf(defaultColor), TextColor3 = T.muted, TextSize = 11,
		AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, -34, 0.5, 0),
		Size = UDim2.fromOffset(70, 14), TextXAlignment = Enum.TextXAlignment.Right, Parent = row,
	})

	-- panel -------------------------------------------------------
	local ROW_CLOSED, ROW_OPEN = 34, 200
	local PANEL_Y, SQUARE_H, HUE_H = 38, 96, 12
	local HUE_Y = PANEL_Y + SQUARE_H + 8

	local square = new("Frame", {
		Position = UDim2.fromOffset(9, PANEL_Y), Size = UDim2.new(1, -18, 0, SQUARE_H),
		BackgroundColor3 = Color3.fromHSV(0.6, 1, 1), BorderSizePixel = 0, ClipsDescendants = true,
		Visible = false, Parent = row,
	}, { new("UICorner", { CornerRadius = UDim.new(0, 6) }) })

	-- Both overlays carry the same corner as the container. ClipsDescendants
	-- clips to the rectangle, not to the rounded shape, so a square overlay paints
	-- straight over the parent's corners and the square reads as sharp on three
	-- sides - the one visible round corner is the parent peeking out.
	local RADIUS = UDim.new(0, 6)

	local wash = new("Frame", {
		Size = UDim2.fromScale(1, 1), BackgroundColor3 = Color3.new(1, 1, 1),
		BorderSizePixel = 0, Parent = square,
	}, { new("UICorner", { CornerRadius = RADIUS }) })
	new("UIGradient", {
		Color = ColorSequence.new(Color3.new(1, 1, 1), Color3.new(1, 1, 1)),
		Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0),
			NumberSequenceKeypoint.new(1, 1),
		}),
		Parent = wash,
	})

	local shade = new("Frame", {
		Size = UDim2.fromScale(1, 1), BackgroundColor3 = Color3.new(0, 0, 0),
		BorderSizePixel = 0, Parent = square,
	}, { new("UICorner", { CornerRadius = RADIUS }) })
	new("UIGradient", {
		Rotation = 90,
		-- 1 at the top, 0 at the bottom: value runs bright-to-dark downward, and
		-- the shade is what darkens it. Written the other way round the square
		-- was lit from the bottom edge.
		Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 1),
			NumberSequenceKeypoint.new(1, 0),
		}),
		Parent = shade,
	})

	local cursor = new("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5), Size = UDim2.fromOffset(13, 13),
		BackgroundTransparency = 1, BorderSizePixel = 0, Parent = square,
	}, { new("UICorner", { CornerRadius = UDim.new(1, 0) }) })
	-- one stroke only: a second UIStroke on the same object never renders, so the
	-- ring is white with a soft dark edge baked into the same stroke
	new("UIStroke", { Color = Color3.new(1, 1, 1), Thickness = 2, Parent = cursor })

	local hit = new("TextButton", { Text = "", BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1), Parent = square })

	local hue = new("Frame", {
		Position = UDim2.fromOffset(9, HUE_Y), Size = UDim2.new(1, -18, 0, HUE_H),
		BackgroundColor3 = Color3.new(1, 1, 1), BorderSizePixel = 0, Visible = false, Parent = row,
	}, { new("UICorner", { CornerRadius = UDim.new(1, 0) }) })
	new("UIGradient", { Color = HUE_CYCLE, Parent = hue })

	local hCursor = new("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		-- child of the strip, so its scale maps to the strip's own width and it can
		-- never drift off the ends
		Position = UDim2.fromScale(0.6, 0.5),
		Size = UDim2.fromOffset(14, HUE_H + 8), BackgroundColor3 = Color3.new(1, 1, 1),
		BorderSizePixel = 0, Visible = false, Parent = hue,
	}, { new("UICorner", { CornerRadius = UDim.new(1, 0) }) })
	new("UIStroke", { Color = Color3.new(0, 0, 0), Thickness = 1, Transparency = 0.45, Parent = hCursor })

	local hueHit = new("TextButton", { Text = "", BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1), Parent = hue })

	local hexBox = new("TextBox", {
		Text = hexOf(defaultColor), ClearTextOnFocus = false,
		Position = UDim2.fromOffset(9, PANEL_Y + SQUARE_H + 28), Size = UDim2.new(1, -110, 0, 26),
		Font = FONT.reg, TextSize = 11, TextColor3 = T.text, TextXAlignment = Enum.TextXAlignment.Left,
		BackgroundColor3 = T.raised, BackgroundTransparency = 0.35, BorderSizePixel = 0,
		Visible = false, Parent = row,
	}, { new("UICorner", { CornerRadius = UDim.new(0, 6) }), new("UIStroke", { Color = T.stroke, Transparency = 0.4, Thickness = 1 }) })
	new("UIPadding", { PaddingLeft = UDim.new(0, 8), Parent = hexBox })

	local rgbLabel = labelFn({
		Text = rgbOf(defaultColor), TextColor3 = T.muted, TextSize = 10,
		AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, -10, 0, PANEL_Y + SQUARE_H + 35),
		Size = UDim2.fromOffset(90, 14), TextXAlignment = Enum.TextXAlignment.Right, Visible = false, Parent = row,
	})

	-- state -------------------------------------------------------
	local h, s, v = Color3.toHSV(defaultColor)
	local current = defaultColor
	local lastEmitAt = 0

	local function emit(mode)
		current = Color3.fromHSV(h, s, v)
		swatch.BackgroundColor3 = current
		hexLabel.Text = hexOf(current)
		if not hexBox:IsFocused() then hexBox.Text = hexLabel.Text end
		rgbLabel.Text = rgbOf(current)
		square.BackgroundColor3 = Color3.fromHSV(h, 1, 1)
		cursor.Position = UDim2.fromScale(s, 1 - v)
		hCursor.Position = UDim2.fromScale(h, 0.5)
		if mode == false then return end
		if mode == "drag" then
			local now = os.clock()
			if now - lastEmitAt < 1 / 30 then return end
			lastEmitAt = now
			if onChanged then pcall(onChanged, current) end
			return
		end
		lastEmitAt = os.clock()
		if onChanged then pcall(onChanged, current) end
		if A.touch then A.touch() end
	end

	local function setColor(c, silent)
		h, s, v = Color3.toHSV(c)
		hexBox.Text = hexOf(c)
		emit(not silent)
	end

	emit(false)

	-- dragging ----------------------------------------------------
	local yOff = pointerOffset() -- nil only if the runtime could not be measured

	local function follow(target, onMove, onRelease)
		local dragging = false

		local function raw(p)
			local abs, size = target.AbsolutePosition, target.AbsoluteSize
			local x = (p.X - abs.X) / math.max(size.X, 1)
			local y = (p.Y + (yOff or 0) - abs.Y) / math.max(size.Y, 1)
			return x, y, abs, size
		end

		local function learn(p)
			local _, _, abs, size = raw(p)
			local inset = 0
			pcall(function() inset = game:GetService("GuiService"):GetGuiInset().Y end)
			-- try the sign the runtime suggested first, then the two other
			-- candidates: a click near an edge is what makes this decidable
			local candidates = {}
			if yOff then candidates[#candidates + 1] = yOff end
			for _, off in ipairs({ 0, inset, -inset }) do candidates[#candidates + 1] = off end
			for _, off in ipairs(candidates) do
				local y = (p.Y + off - abs.Y) / math.max(size.Y, 1)
				if y >= 0 and y <= 1 then
					yOff = off
					break
				end
			end
			if yOff == nil then yOff = 0 end
			if getgenv and getgenv().AetherDebug then
				print(string.format("[Aether] picker: absY=%.1f sizeY=%.1f mouseY=%.1f yOff=%s",
					abs.Y, size.Y, p.Y, tostring(yOff)))
			end
		end

		local function apply(p, drag)
			if dragging and yOff == nil then learn(p) end
			local x, y = raw(p)
			onMove(clamp01(x), clamp01(y), drag)
		end

		target.InputBegan:Connect(function(i)
			if i.UserInputType == Enum.UserInputType.MouseButton1 or i.UserInputType == Enum.UserInputType.Touch then
				dragging = true
				apply(i.Position, true) -- the input's own position, same source the sliders use
			end
		end)
		local c1 = UIS.InputChanged:Connect(function(i)
			if dragging and (i.UserInputType == Enum.UserInputType.MouseMovement or i.UserInputType == Enum.UserInputType.Touch) then
				apply(i.Position, true)
			end
		end)
		local c2 = UIS.InputEnded:Connect(function(i)
			if i.UserInputType == Enum.UserInputType.MouseButton1 or i.UserInputType == Enum.UserInputType.Touch then
				if dragging then
					sfx("tap")
					dragging = false
					if onRelease then onRelease() end
				end
			end
		end)
		local function cleanup() c1:Disconnect(); c2:Disconnect() end
		row.Destroying:Connect(cleanup)
		if A.onCleanup then A.onCleanup(cleanup) end
	end

	follow(hit, function(x, y, drag)
		s = x
		v = 1 - y
		emit(drag and "drag" or true)
	end, function()
		emit(true)
	end)

	follow(hueHit, function(x, _, drag)
		h = math.clamp(x, 0, 0.9999)
		emit(drag and "drag" or true)
	end, function()
		emit(true)
	end)

	-- open / close ------------------------------------------------
	local open = false
	local function setOpen(next)
		open = next
		tween(row, 0.18, { Size = UDim2.new(1, 0, 0, open and ROW_OPEN or ROW_CLOSED) })
		square.Visible = open
		hue.Visible = open
		hCursor.Visible = open
		hexBox.Visible = open
		rgbLabel.Visible = open
		if open then sfx("hover") end
	end

	local toggleBtn = new("TextButton", {
		Text = "", BackgroundTransparency = 1,
		Size = UDim2.new(1, -110, 0, ROW_CLOSED), Parent = row,
	})
	toggleBtn.MouseButton1Click:Connect(function()
		setOpen(not open)
	end)

	-- typed hex ---------------------------------------------------
	local function commitHex()
		local c = parseHex(hexBox.Text)
		if not c then
			hexBox.Text = hexOf(current)
			return
		end
		if hexOf(c) == hexOf(current) then return end
		setColor(c)
	end
	hexBox.FocusLost:Connect(commitHex)

	-- config ------------------------------------------------------
	A.register(row, name, function(stored)
		if type(stored) ~= "string" then return end
		local c = (legacyNames and legacyNames[stored]) or parseHex(stored)
		if not c then return end
		-- silent so the config load is not treated as an edit, but the colour it
		-- names still has to be applied: that is the whole point of saving it
		setColor(c, true)
		if onChanged then pcall(onChanged, current) end
	end, function()
		return hexOf(current)
	end)

	-- "Reset all settings" has to put the accent back too, and that only works if
	-- it goes through onChanged (A.setAccent), not just through the local state.
	local entry = A.registry[#A.registry]
	entry.reset = function() setColor(defaultColor) end

	return { row = row, get = function() return current end, set = setColor }
end
