local A = ...
local new, onCleanup = A.new, A.onCleanup
local T, screen, accentLinks = A.T, A.screen, A.accentLinks
local UserInputService, RunService = A.UserInputService, A.RunService

-- Custom crosshair: four ScreenGui arms + optional center dot, so it works on
-- every executor regardless of Drawing API support.
local CH = {
	active = false,
	conn = nil,
	s = {
		size = 8,
		gap = 4,
		thickness = 2,
		dot = true,
		followMouse = false,
	},
}
A.crosshair = CH

local holder = new("Frame", {
	Name = "AetherCrosshair",
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.fromScale(0.5, 0.5),
	Size = UDim2.fromOffset(0, 0),
	BackgroundTransparency = 1,
	Visible = false,
	ZIndex = 45,
	Parent = screen,
})

local function arm()
	local f = new("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		BackgroundColor3 = T.accent,
		BorderSizePixel = 0,
		Parent = holder,
	}, {
		new("UIStroke", { Color = Color3.new(0, 0, 0), Thickness = 1, Transparency = 0.35 }),
	})
	accentLinks[#accentLinks + 1] = { obj = f, kind = "fill" }
	return f
end

local top, bottom, left, right = arm(), arm(), arm(), arm()
local dot = new("Frame", {
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.fromOffset(0, 0),
	Size = UDim2.fromOffset(2, 2),
	BackgroundColor3 = T.accent,
	BorderSizePixel = 0,
	Parent = holder,
}, {
	new("UICorner", { CornerRadius = UDim.new(1, 0) }),
	new("UIStroke", { Color = Color3.new(0, 0, 0), Thickness = 1, Transparency = 0.35 }),
})
accentLinks[#accentLinks + 1] = { obj = dot, kind = "fill" }

function CH.layout()
	local s = CH.s
	local off = s.gap + s.size / 2
	top.Size = UDim2.fromOffset(s.thickness, s.size)
	top.Position = UDim2.fromOffset(0, -off)
	bottom.Size = UDim2.fromOffset(s.thickness, s.size)
	bottom.Position = UDim2.fromOffset(0, off)
	left.Size = UDim2.fromOffset(s.size, s.thickness)
	left.Position = UDim2.fromOffset(-off, 0)
	right.Size = UDim2.fromOffset(s.size, s.thickness)
	right.Position = UDim2.fromOffset(off, 0)
	dot.Visible = s.dot
	local d = math.max(2, s.thickness)
	dot.Size = UDim2.fromOffset(d, d)
end
CH.layout()

local lastMX, lastMY = nil, nil

local function updatePos()
	if CH.s.followMouse then
		local m = UserInputService:GetMouseLocation()
		if m.X == lastMX and m.Y == lastMY then return end
		lastMX, lastMY = m.X, m.Y
		holder.Position = UDim2.fromOffset(m.X, m.Y)
	else
		lastMX, lastMY = nil, nil
		holder.Position = UDim2.fromScale(0.5, 0.5)
	end
end

function CH.set(on)
	CH.active = on and true or false
	holder.Visible = CH.active
	if CH.conn then CH.conn:Disconnect(); CH.conn = nil end
	lastMX, lastMY = nil, nil
	if not CH.active then return end
	updatePos()
	if CH.s.followMouse then
		CH.conn = RunService.RenderStepped:Connect(updatePos)
	end
end

function CH.setFollow(on)
	CH.s.followMouse = on and true or false
	if CH.active then CH.set(true) end
end

onCleanup(function()
	if CH.conn then CH.conn:Disconnect(); CH.conn = nil end
	if holder.Parent then holder:Destroy() end
end)

