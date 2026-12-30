-- The "changed cells" packet sent to other players in a lobby. Neighbouring cells in the
-- same state become one run: varint(cells skipped), varint(length * 4 + state).
-- Damaged runs are followed by 1 byte of HP per cell.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Board = require(ReplicatedStorage:WaitForChild("PixelGame").Board)

local Kind = Board.Kind

local CellDelta = { BROKEN = 0, DAMAGED = 1, FILLED = 2 }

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
		value += byte % 128 * scale
		if byte < 128 then
			return value, o
		end
		scale *= 128
	end
end

-- changed: { [cell] = true }, filled: { [cell] = true } cells rebuilt by monsters
function CellDelta.Encode(board, changed, filled): buffer
	local cells = {}
	for cell in changed do
		table.insert(cells, cell)
	end
	table.sort(cells)
	local function stateOf(cell: number): number
		if bit32.band(buffer.readu8(board.KindBuf, cell), 7) == Kind.Empty then
			return CellDelta.BROKEN
		end
		return if filled[cell] then CellDelta.FILLED else CellDelta.DAMAGED
	end
	local out = buffer.create(#cells * 8 + 8)
	local o, last, i = 0, 0, 1
	while i <= #cells do
		local first, state = cells[i], stateOf(cells[i])
		local length = 1
		while cells[i + length] == first + length and stateOf(first + length) == state do
			length += 1
		end
		o = writeVar(out, o, first - last)
		o = writeVar(out, o, length * 4 + state)
		if state == CellDelta.DAMAGED then
			buffer.copy(out, o, board.HPBuf, first, length)
			o += length
		end
		last = first + length
		i += length
	end
	local result = buffer.create(o)
	buffer.copy(result, 0, out, 0, o)
	return result
end

-- each(cell, state, hp)
function CellDelta.Decode(data: buffer, total: number, each: (number, number, number) -> ())
	local o, cell, size = 0, 0, buffer.len(data)
	while o < size do
		local skip, token
		skip, o = readVar(data, o)
		token, o = readVar(data, o)
		cell += skip
		local state = token % 4
		for _ = 1, token // 4 do
			if cell >= total then
				return
			end
			local hp = 0
			if state == CellDelta.DAMAGED then
				hp = buffer.readu8(data, o)
				o += 1
			end
			each(cell, state, hp)
			cell += 1
		end
	end
end

return CellDelta
