-- Excerpt from BallSim, the simulation behind up to 400 balls on a map of up to a million cells.
-- Roblox physics is not used: each ball only looks at the few cells around it, so the cost
-- depends on the number of balls, not on the size of the map.
-- Coordinates are in map cells: cell (x, y) covers [x, x + 1).
--
-- Left out of this excerpt: damage, powers, launching and rendering.

local STEP = 1 / Config.Simulation.StepsPerSecond -- fixed time step
local RADIUS = Config.Ball.Radius
local MAX_MOVE = 0.8 -- a ball moves at most this share of its radius at a time, so it cannot tunnel through a wall
local OPEN_MOVE = 1 - RADIUS - 0.01 -- longer moves are safe when all neighbouring cells are empty
local MAX_CONTACTS = 6 -- contacts solved per move in tight places

-- Finds the solid cell closest to the ball; outside the map counts as wall.
-- Returns: cell x, y, offset from its nearest point to the ball (dx, dy), squared distance
function BallSim:_nearestSolid(x: number, y: number, radius: number)
	local board = self.Board
	local width, height, kindBuf = board.Width, board.Height, board.KindBuf
	local best = radius * radius
	local bx, by, bdx, bdy = nil, nil, 0, 0
	for cy = math.floor(y - radius), math.floor(y + radius) do
		local dy = y - math.clamp(y, cy, cy + 1)
		for cx = math.floor(x - radius), math.floor(x + radius) do
			local solid = true
			if cx >= 0 and cy >= 0 and cx < width and cy < height then
				solid = buffer.readu8(kindBuf, cy * width + cx) ~= Kind.Empty
			end
			if solid then
				local dx = x - math.clamp(x, cx, cx + 1)
				local d = dx * dx + dy * dy
				if d < best then
					best = d
					bx, by, bdx, bdy = cx, cy, dx, dy
				end
			end
		end
	end
	return bx, by, bdx, bdy, best
end

-- Are the ball's cell and its 8 neighbours empty? Then there is no need to look for walls
function BallSim:_isOpen(x: number, y: number): boolean
	local board = self.Board
	local cx, cy = math.floor(x), math.floor(y)
	if cx < 1 or cy < 1 or cx >= board.Width - 1 or cy >= board.Height - 1 then
		return false
	end
	for row = cy - 1, cy + 1 do
		local i = row * board.Width + cx
		if buffer.readu8(board.KindBuf, i - 1) ~= Kind.Empty
			or buffer.readu8(board.KindBuf, i) ~= Kind.Empty
			or buffer.readu8(board.KindBuf, i + 1) ~= Kind.Empty
		then
			return false
		end
	end
	return true
end

function BallSim:_stepBall(ball)
	ball.StepFrom = ball.Travel
	local left = self.Stats.Speed * STEP
	while left > 1e-6 do
		local open = left > MAX_MOVE * RADIUS and self:_isOpen(ball.X, ball.Y)
		local move = math.min(left, if open then OPEN_MOVE else MAX_MOVE * RADIUS)
		left -= move
		ball.Travel += move
		ball.X += ball.DirX * move
		ball.Y += ball.DirY * move
		if open then
			continue
		end
		for _ = 1, MAX_CONTACTS do
			local hx, hy, dx, dy, distSq = self:_nearestSolid(ball.X, ball.Y, RADIUS)
			if not hx then
				break
			end
			-- Wall normal: from the nearest point of the cell to the ball
			local dist = math.sqrt(distSq)
			local nx, ny
			if dist > 1e-6 then
				nx, ny = dx / dist, dy / dist
			else
				nx, ny = -ball.DirX, -ball.DirY
			end
			local toward = ball.DirX * nx + ball.DirY * ny
			ball.Touched = true
			if toward < 0 and self:_hit(ball, hx, hy) then
				continue -- the cell is gone, keep flying
			end
			ball.X += nx * (RADIUS - dist + 1e-4)
			ball.Y += ny * (RADIUS - dist + 1e-4)
			if toward < 0 then
				ball.PierceLeft = self.Stats.Pierce
				ball.Bounces += 1
				if ball.Straight then
					goStraight(ball, nx, ny)
					continue
				end
				BallSim.Mark(ball)
				local rx = ball.DirX - 2 * toward * nx
				local ry = ball.DirY - 2 * toward * ny
				local len = math.sqrt(rx * rx + ry * ry)
				ball.DirX, ball.DirY = rx / len, ry / len
			end
		end
	end
end

-- Advances in fixed steps, called once per frame. Alpha lets the renderer interpolate.
function BallSim:Update(dt: number)
	local maxTime = STEP * Config.Simulation.MaxStepsPerFrame
	self.Accumulator = math.min(self.Accumulator + dt, maxTime)
	self.Poison:Update(math.min(dt, maxTime))
	self:_thaw(math.min(dt, maxTime))
	self.Leftovers:Update(dt)
	while self.Accumulator >= STEP do
		self.Accumulator -= STEP
		self:_step()
	end
	self.Alpha = self.Accumulator / STEP
end
