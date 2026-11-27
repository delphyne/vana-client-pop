-- The Wide Scan packets from the server, decoded. Pure Lua (no client API), so test/ runs it outside the client.
-- Offsets count from the start of the packet (its 4-byte header), as vana-client's net.rs reads them; a Lua string
-- position is the offset plus 1.
--
--   0x0F4  one result of a scan list: the index (+4), level (+6), kind (+7, low 3 bits: 0 a PC, 1 an NPC, 2 a
--          monster), offsets from where we stood (+8, +0xA) and up to 16 bytes of name (+0xC)
--   0x0F5  the tracked entity: its position x, y (height), z (+4, +8, +0xC), level (+0x10), index (+0x12) and a
--          state (+0x14), 1 while it is tracked
--   0x0F6  the list's state (+4): 1 a list starts, 2 it has ended
local M = {}

M.ENTRY, M.POSITION, M.STATE = 0x0F4, 0x0F5, 0x0F6
M.LIST_START, M.LIST_END = 1, 2
M.TRACKED = 1

-- Kind 0 is a player: the addon kept only NPCs and monsters.
M.PC = 0

function M.entry(data)
  if #data < 0x1C then
    return nil
  end
  local index, level, kind = string.unpack("<I2BB", data, 5)
  local name = data:sub(0xC + 1, 0xC + 16):match("^[^%z]*")
  return { Index = index, level = level, kind = kind & 7, Name = name }
end

function M.position(data)
  if #data < 0x18 then
    return nil
  end
  local x, y, z, level = string.unpack("<fffB", data, 5)
  local index = string.unpack("<I2", data, 0x12 + 1)
  local state = string.unpack("<I4", data, 0x14 + 1)
  return { index = index, level = level, state = state, pos = { x = x, y = y, z = z } }
end

function M.state(data)
  if #data < 8 then
    return nil
  end
  return (string.unpack("<I4", data, 5))
end

return M
