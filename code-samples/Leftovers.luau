-- Near the end of a map, where are the last cells? The map is split into 16x16 regions and a
-- breadth-first search gives every region a cell in its nearest non-empty region; balls turn towards it.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("PixelGame")
local Config = require(Shared.Config)
local Board = require(Shared.Board)

local Kind = Board.Kind
local SIZE = 16
local REFRESH = 1 -- refreshed once a second
local RECHECK = 0.05 -- also recheck this share of empty regions: monsters may have refilled them

local Leftovers = {}
Leftovers.__index = Leftovers

function Leftovers.new(board)
	return setmetatable({
		Board = board,
		Active = false,
		Wait = 0,
		Columns = math.ceil(board.Width / SIZE),
		Rows = math.ceil(board.Height / SIZE),
		Empty = {}, -- region -> true: no cells left inside
		Targets = {}, -- region -> a cell { x, y } in the nearest non-empty region
	}, Leftovers)
end

-- A remaining cell in the region: exposed ones first, otherwise nil
function Leftovers:_find(cell: number): { number }?
	local board = self.Board
	local left, top = cell % self.Columns * SIZE, cell // self.Columns * SIZE
	local first = math.random(0, SIZE * SIZE - 1) -- do not always pick the same cell
	local hidden = nil
	for i = 0, SIZE * SIZE - 1 do
		local at = (first + i) % (SIZE * SIZE)
		local x, y = left + at % SIZE, top + at // SIZE
		if x < board.Width and y < board.Height then
			local kind = board:GetKind(x, y)
			if kind == Kind.Pixel or kind == Kind.Silver then
				if board:GetVisibility(x, y) == 3 then
					return { x + 0.5, y + 0.5 }
				end
				hidden = hidden or { x + 0.5, y + 0.5 }
			end
		end
	end
	return hidden
end

function Leftovers:_refresh()
	local columns, count = self.Columns, self.Columns * self.Rows
	local targets, queue = {}, {}
	for cell = 0, count - 1 do
		if not self.Empty[cell] or math.random() < RECHECK then
			local found = self:_find(cell)
			self.Empty[cell] = found == nil
			if found then
				targets[cell] = found
				table.insert(queue, cell)
			end
		end
	end
	-- Spread outwards from the non-empty regions
	local next = 1
	while queue[next] do
		local cell = queue[next]
		next += 1
		local column = cell % columns
		for _, other in { if column > 0 then cell - 1 else -1, if column < columns - 1 then cell + 1 else -1, cell - columns, cell + columns } do
			if other >= 0 and other < count and not targets[other] then
				targets[other] = targets[cell]
				table.insert(queue, other)
			end
		end
	end
	self.Targets = targets
end

function Leftovers:Update(dt: number)
	self.Active = self.Board:Progress() >= Config.ChaseFrom
	if self.Active then
		self.Wait -= dt
		if self.Wait <= 0 then
			self.Wait = REFRESH
			self:_refresh()
		end
	end
end

-- Centre of a remaining cell near (x, y), or nil if none are left
function Leftovers:Nearest(x: number, y: number): (number?, number?)
	local target = self.Targets[y // SIZE * self.Columns + x // SIZE]
	if target then
		return target[1], target[2]
	end
	return nil
end

return Leftovers
