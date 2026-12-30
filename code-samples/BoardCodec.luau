-- Packs a player's map progress into a small buffer for saving, and unpacks it again.
--
-- Only changed cells are written; MapGen rebuilds everything else from the same seed.
-- Each row reads like "this many untouched, this many broken, this many damaged + their HP".
-- Encoded rows stay cached, so a save only re-encodes rows changed since the last one.
--
-- Numbers are varints: small numbers take 1 byte, larger ones take more.

local Board = require(script.Parent.Board)

local Kind = Board.Kind
local VERSION = 3
local HIT_BIT = 128
local KIND_MASK = 7
local SLICE = 0.003 -- work at most this long before yielding (seconds)

-- Run types inside a row (token = length * 4 + type)
local UNTOUCHED = 0
local BROKEN = 1
local DAMAGED = 2 -- followed by 1 byte of HP per cell
local ROW_END = 3

local BoardCodec = {}
BoardCodec.__index = BoardCodec

function BoardCodec.new(board)
	local self = setmetatable({}, BoardCodec)
	self.Board = board
	self.Rows = {} -- row -> encoded string
	self.Dirty = {} -- rows changed since the last encode
	self.Scratch = buffer.create(board.Width * 3 + 64)
	return self
end

-- A cell in this row changed
function BoardCodec:Mark(y: number)
	self.Dirty[y] = true
end

local function writeVar(buf: buffer, o: number, value: number): number
	while value >= 128 do
		buffer.writeu8(buf, o, value % 128 + 128)
		value //= 128
		o += 1
	end
	buffer.writeu8(buf, o, value)
	return o + 1
end

local function readVar(buf: buffer, o: number): (number, number)
	local value, scale = 0, 1
	while true do
		local byte = buffer.readu8(buf, o)
		o += 1
		value += (byte % 128) * scale
		if byte < 128 then
			return value, o
		end
		scale *= 128
	end
end

function BoardCodec:_encodeRow(y: number): string?
	local board, out = self.Board, self.Scratch
	local kindBuf, hpBuf, width = board.KindBuf, board.HPBuf, board.Width
	local base = y * width
	local o, x = 0, 0
	while x < width do
		-- Find the end of the run of cells in the same state
		local start, state = x, nil
		while x < width do
			local v = buffer.readu8(kindBuf, base + x)
			local kind = bit32.band(v, KIND_MASK)
			local s = UNTOUCHED
			if kind == Kind.Empty then
				s = BROKEN
			elseif kind == Kind.Pixel and v >= HIT_BIT then
				s = DAMAGED
			end
			if state == nil then
				state = s
			elseif s ~= state then
				break
			end
			x += 1
		end
		if state == UNTOUCHED and x == width then
			break -- the rest of the row is untouched
		end
		o = writeVar(out, o, (x - start) * 4 + (state :: number))
		if state == DAMAGED then
			buffer.copy(out, o, hpBuf, base + start, x - start)
			o += x - start
		end
	end
	if o == 0 then
		return nil
	end
	buffer.writeu8(out, o, ROW_END)
	return buffer.readstring(out, 0, o + 1)
end

-- Returns all progress as a buffer. Many rows are spread over several frames;
-- the result matches the board exactly at the moment it returns.
function BoardCodec:Encode(): buffer
	local board = self.Board
	local pending = {}
	for y in self.Dirty do
		table.insert(pending, y)
	end
	local deadline = os.clock() + SLICE
	for _, y in pending do
		self.Dirty[y] = nil
		self.Rows[y] = self:_encodeRow(y)
		if os.clock() > deadline then
			task.wait()
			deadline = os.clock() + SLICE
		end
	end
	-- Rows that changed while we were waiting: no yielding from here on
	for y in self.Dirty do
		self.Rows[y] = self:_encodeRow(y)
	end
	table.clear(self.Dirty)

	local small = buffer.create(16)
	local function var(value: number): string
		return buffer.readstring(small, 0, writeVar(small, 0, value))
	end
	local parts = { var(VERSION), var(board.Width), var(board.Height) }
	local last = -1
	for y = 0, board.Height - 1 do
		local row = self.Rows[y]
		if row then
			table.insert(parts, var(y - last))
			table.insert(parts, row)
			last = y
		end
	end
	table.insert(parts, var(0)) -- end marker
	return buffer.fromstring(table.concat(parts))
end

-- Applies a save to a freshly generated board. Errors if the save is corrupt.
function BoardCodec:Decode(data: buffer)
	local board = self.Board
	local kindBuf, hpBuf = board.KindBuf, board.HPBuf
	local width, height = board.Width, board.Height
	local version, savedWidth, savedHeight
	local o = 0
	version, o = readVar(data, o)
	savedWidth, o = readVar(data, o)
	savedHeight, o = readVar(data, o)
	assert(version == VERSION, "unknown board save version")
	assert(savedWidth == width and savedHeight == height, "board save has a different size")

	local nextYield = os.clock() + 0.03
	local function breathe()
		if os.clock() > nextYield then
			task.wait()
			nextYield = os.clock() + 0.03
		end
	end

	local rows = {}
	local y = -1
	while true do
		local skip
		skip, o = readVar(data, o)
		if skip == 0 then
			break
		end
		y += skip
		assert(y < height, "board save is corrupt")
		table.insert(rows, y)
		local i = y * width
		local rowEnd = i + width
		while true do
			local token
			token, o = readVar(data, o)
			local state, count = token % 4, token // 4
			if state == ROW_END then
				break
			end
			assert(i + count <= rowEnd, "board save is corrupt")
			if state ~= UNTOUCHED then
				for cell = i, i + count - 1 do
					local kind = bit32.band(buffer.readu8(kindBuf, cell), KIND_MASK)
					if state == BROKEN then
						if kind ~= Kind.Void then
							buffer.writeu8(kindBuf, cell, Kind.Empty)
							buffer.writeu8(hpBuf, cell, 0)
						end
					else
						local hp = buffer.readu8(data, o)
						o += 1
						if kind == Kind.Pixel and hp > 0 then
							buffer.writeu8(hpBuf, cell, hp)
							local v = buffer.readu8(kindBuf, cell)
							buffer.writeu8(kindBuf, cell, bit32.bor(v, HIT_BIT))
						end
					end
				end
			end
			i += count
		end
		breathe()
	end

	-- Reveal the walls around the opened space (cells deeper inside do not matter)
	local function solid(x: number, cy: number): boolean
		if x < 0 or cy < 0 or x >= width or cy >= height then
			return false
		end
		return bit32.band(buffer.readu8(kindBuf, cy * width + x), KIND_MASK) ~= Kind.Empty
	end
	for _, row in rows do
		self.Dirty[row] = true
		local base = row * width
		for x = 0, width - 1 do
			if
				buffer.readu8(kindBuf, base + x) == Kind.Empty
				and (solid(x - 1, row) or solid(x + 1, row) or solid(x, row - 1) or solid(x, row + 1))
			then
				board:RevealAround(x, row)
			end
		end
		breathe()
	end
end

return BoardCodec
