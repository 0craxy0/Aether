local A = ...

-- shared target filter (whitelist / blacklist by UserId) --------
local TF = { white = {}, black = {} }
A.TF = TF

function TF.mode(plr)
	if TF.white[plr.UserId] then return "white" end
	if TF.black[plr.UserId] then return "black" end
	return nil
end

function TF.set(plr, mode)
	TF.white[plr.UserId] = nil
	TF.black[plr.UserId] = nil
	if mode then TF[mode][plr.UserId] = true end
end

-- UI mask: Drawing visuals never overlay the UI -----------------
local maskGuis = A.maskGuis
local RunService, onCleanup = A.RunService, A.onCleanup
-- Drawing and the pointer work in window space; AbsolutePosition starts at the
-- topbar origin. The rectangles below are compared against both, so they are
-- kept in window space.
local INSET = A.guiInset or 0

-- Cache the active UI rects once per frame (reusing the table and slots) instead
-- of rebuilding a fresh list on every single Drawing object in maskSet().
local cachedRects, rectCount, rectsDirty = {}, 0, true
if RunService then
	local dirtyConn = RunService.RenderStepped:Connect(function() rectsDirty = true end)
	if onCleanup then onCleanup(function() dirtyConn:Disconnect() end) end
end

local function uiRects()
	if not rectsDirty then return cachedRects, rectCount end
	rectsDirty = false
	local n = 0
	for _, g in ipairs(maskGuis) do
		if g.Parent and g.Visible and g.AbsoluteSize.X > 0 and g.AbsoluteSize.Y > 0
			and not (g:IsA("CanvasGroup") and g.GroupTransparency >= 0.99) then
			n += 1
			local r = cachedRects[n]
			local p, s = g.AbsolutePosition, g.AbsoluteSize
			if r then
				r[1], r[2], r[3], r[4] = p.X, p.Y + INSET, p.X + s.X, p.Y + INSET + s.Y
			else
				cachedRects[n] = { p.X, p.Y + INSET, p.X + s.X, p.Y + INSET + s.Y }
			end
		end
	end
	for i = rectCount, n + 1, -1 do cachedRects[i] = nil end
	rectCount = n
	return cachedRects, n
end

local function uiHitBox(x, y, w, h)
	local rects, n = uiRects()
	for i = 1, n do
		local r = rects[i]
		if x < r[3] and x + w > r[1] and y < r[4] and y + h > r[2] then return true end
	end
	return false
end

local function uiHitCircle(c, rad)
	local rects, n = uiRects()
	local r2 = rad * rad
	for i = 1, n do
		local r = rects[i]
		local dx = math.clamp(c.X, r[1], r[3]) - c.X
		local dy = math.clamp(c.Y, r[2], r[4]) - c.Y
		if dx * dx + dy * dy <= r2 then return true end
	end
	return false
end

local function clipEdge(p, q, t0, t1)
	if p == 0 then
		return q >= 0, t0, t1
	end
	local t = q / p
	if p < 0 then
		if t > t1 then return false, t0, t1 end
		if t > t0 then t0 = t end
	else
		if t < t0 then return false, t0, t1 end
		if t < t1 then t1 = t end
	end
	return true, t0, t1
end

-- clips a segment against every UI rect, keeping the longest outside piece
local function uiClipSeg(a, b)
	local rects, n = uiRects()
	for i = 1, n do
		local r = rects[i]
		local t0, t1 = 0, 1
		local dx, dy = b.X - a.X, b.Y - a.Y
		local hit
		hit, t0, t1 = clipEdge(-dx, a.X - r[1], t0, t1)
		if hit then hit, t0, t1 = clipEdge(dx, r[3] - a.X, t0, t1) end
		if hit then hit, t0, t1 = clipEdge(-dy, a.Y - r[2], t0, t1) end
		if hit then hit, t0, t1 = clipEdge(dy, r[4] - a.Y, t0, t1) end
		if hit then
			local keepA, keepB = t1, 1
			if t0 >= 1 - t1 then keepA, keepB = 0, t0 end
			if keepB - keepA < 0.001 then return false end
			local d = b - a
			a, b = a + d * keepA, a + d * keepB
		end
	end
	return true, a, b
end

local function uiHitSeg(a, b)
	local ok, a2, b2 = uiClipSeg(a, b)
	return (not ok) or a2 ~= a or b2 ~= b
end

local function uiHitTri(a, b, c)
	return uiHitSeg(a, b) or uiHitSeg(b, c) or uiHitSeg(c, a)
end

-- hides / clips every visible drawing of an ESP set that touches the UI
local function maskSet(set)
	local _, n = uiRects()
	if n == 0 then return end
	for k, d in pairs(set) do
		if d.Visible then
			if k == "tracer" or k:match("^c%d$") or k:match("^sk%d+$") then
				local ok, a2, b2 = uiClipSeg(d.From, d.To)
				if ok then
					d.From = a2
					d.To = b2
				else
					d.Visible = false
				end
			else
				local hit = false
				if k == "name" or k == "info" or k == "hpText" then
					local pos = d.Position
					local w = #d.Text * d.Size * 0.55
					hit = uiHitBox(pos.X - w * 0.5, pos.Y, w, d.Size + 2)
				elseif k == "head" then
					hit = uiHitCircle(d.Position, d.Radius)
				elseif k == "arrow" then
					hit = uiHitTri(d.PointA, d.PointB, d.PointC)
				else
					local pos, sz = d.Position, d.Size
					hit = uiHitBox(pos.X, pos.Y, sz.X, sz.Y)
				end
				if hit then d.Visible = false end
			end
		end
	end
end

A.uiRects, A.uiHitBox, A.uiHitCircle = uiRects, uiHitBox, uiHitCircle
A.uiClipSeg, A.uiHitSeg, A.uiHitTri, A.maskSet = uiClipSeg, uiHitSeg, uiHitTri, maskSet

