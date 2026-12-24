--!nonstrict
-- Sandboxed Luau driver for EvoFox Phantom Air (Instant A825 Wired / S203 Wireless)
-- Executed inside isolated perry-plugin-host (mlua Luau); all hardware access is brokered via perry.*

local M = {}

local SUPPORTED_DPI = {
  200, 400, 600, 800, 1000, 1200, 1400, 1600,
  1800, 2000, 2400, 3200, 4000, 4800, 5600, 6400,
  7200, 8000, 8800, 9600, 10400, 11200, 12800,
}

-- UI buttons order: [1:left, 2:right, 3:middle, 4:side_forward, 5:side_back, 6:dpi_cycle]
-- Hardware 0x0008..0x000D reg order: [0:left(21), 1:middle(22), 2:right(23), 3:back(24), 4:forward(25), 5:dpi(26)]
local BUTTON_REG_ORDER = { 1, 3, 2, 5, 4, 6 }
local DEFAULT_BUTTON_CODES = { 0x21, 0x22, 0x23, 0x24, 0x25, 0x26 }

local BUTTON_TABLE = {
  { kind = "mouse", action = "left", label = "Left Click", code = 0x21 },
  { kind = "mouse", action = "middle", label = "Middle Click", code = 0x22 },
  { kind = "mouse", action = "right", label = "Right Click", code = 0x23 },
  { kind = "mouse", action = "back", label = "Back (Thumb)", code = 0x24 },
  { kind = "mouse", action = "forward", label = "Forward (Thumb)", code = 0x25 },
  { kind = "dpi", action = "cycle_up", label = "Cycle DPI Up", code = 0x26 },
  { kind = "dpi", action = "cycle_down", label = "Cycle DPI Down", code = 0x2C },
  { kind = "profile", action = "next", label = "Next Profile", code = 0x2D },
  { kind = "lighting", action = "next", label = "Next Lighting Mode", code = 0x35 },
  { kind = "mouse", action = "double_click", label = "Double Click", code = 0x28 },
  { kind = "mouse", action = "rapid_fire", label = "Rapid Fire", code = 0x29 },
  { kind = "disabled", action = "disabled", label = "Disabled", code = 0x3F },
}

local FACTORY_SEED = {
  [0x00] = 0x5A, [0x01] = 0x03, [0x02] = 0xA5, [0x03] = 0x40, [0x04] = 0x14, [0x05] = 0xFA, [0x06] = 0x30, [0x07] = 0x10,
  [0x08] = 0x21, [0x09] = 0x22, [0x0A] = 0x23, [0x0B] = 0x24, [0x0C] = 0x25, [0x0D] = 0x26, [0x0E] = 0x00, [0x0F] = 0x00,
  [0x10] = 0x00, [0x11] = 0x00, [0x12] = 0x00, [0x13] = 0x30, [0x14] = 0x08, [0x15] = 0x46, [0x16] = 0xDF, [0x17] = 0x18,
  [0x18] = 0x1B, [0x19] = 0x3F, [0x1A] = 0xC8, [0x1B] = 0x00, [0x1C] = 0xA5, [0x1D] = 0xFF, [0x1E] = 0x00, [0x1F] = 0x00,
  [0x20] = 0xFA, [0x21] = 0xD3, [0x22] = 0x00, [0x23] = 0xF0, [0x24] = 0x8F, [0x25] = 0x0F, [0x26] = 0x00, [0x27] = 0xF2,
  [0x28] = 0x89, [0x29] = 0xFF, [0x2A] = 0x00, [0x2B] = 0xBF, [0x2C] = 0x00, [0x2D] = 0xF9, [0x2E] = 0xF9, [0x2F] = 0xF3,
  [0x30] = 0x06, [0x31] = 0x01, [0x32] = 0xFF, [0x33] = 0x3F, [0x34] = 0x00, [0x35] = 0x00, [0x36] = 0x00, [0x37] = 0x00,
  [0x38] = 0x00, [0x39] = 0x00, [0x3A] = 0x0B, [0x3B] = 0x00, [0x3C] = 0x00, [0x3D] = 0x00, [0x3E] = 0x8F, [0x3F] = 0x00,
}

-- Local fallback shadow for GUI --simulate when no hardware/mock EEPROM responder is attached
local sim_shadow = {}
local last_hw_snap = nil
local poll_ticks = 0

local function clamp_int(v, lo, hi)
  v = math.floor(tonumber(v) or lo)
  if v < lo then return lo end
  if v > hi then return hi end
  return v
end

local function is_valid_hex(s)
  return type(s) == "string" and s:match("^#%x%x%x%x%x%x$") ~= nil
end

local function inv_nibble(ch)
  return 0x0F - math.floor((clamp_int(ch, 0, 255) + 8) / 17)
end

local function quantize_4bit_hex(hex)
  local c = perry.parse_hex(is_valid_hex(hex) and hex or "#0077ff")
  return perry.to_hex((15 - inv_nibble(c.r)) * 17, (15 - inv_nibble(c.g)) * 17, (15 - inv_nibble(c.b)) * 17)
end

local function decode_inv_rgb(ri, gi, bi)
  return perry.to_hex((15 - bit32.band(ri, 0x0F)) * 17, (15 - bit32.band(gi, 0x0F)) * 17, (15 - bit32.band(bi, 0x0F)) * 17)
end

local function is_wireless(ctx)
  local d = (ctx and ctx.device) or {}
  local pid = d.pid or 0
  if pid == 0x1441 or pid == 0x1442 or pid == 0x1450 or pid == 0x1540 or pid == 0x1040 then
    return true
  end
  local prod = tostring(d.product or "")
  return prod:find("2.4G", 1, true) ~= nil or prod:find("Wireless", 1, true) ~= nil
end

local function allowed_dpi_table(ctx)
  local min_dpi = is_wireless(ctx) and 200 or 600
  local out = {}
  for _, v in ipairs(SUPPORTED_DPI) do
    if v >= min_dpi then table.insert(out, v) end
  end
  return out
end

local function dpi_to_5bit(dpi)
  for idx, v in ipairs(SUPPORTED_DPI) do
    if v == dpi then
      return idx + (idx >= 9 and 1 or 0)
    end
  end
  return 4  -- 800 DPI fallback
end

local function dpi_from_5bit(code5)
  for idx, v in ipairs(SUPPORTED_DPI) do
    if (idx + (idx >= 9 and 1 or 0)) == code5 then return v end
  end
  return nil
end

local function polling_divisor(hz)
  if hz == 125 then return 7 end
  if hz == 250 then return 3 end
  if hz == 1000 then return 0 end
  return 1
end

local function polling_from_divisor(d)
  if d == 7 then return 125 end
  if d == 3 then return 250 end
  if d == 0 then return 1000 end
  return 500
end

local function button_code_for_binding(kind, action)
  for _, e in ipairs(BUTTON_TABLE) do
    if e.kind == kind and e.action == action then return e.code end
  end
  return 0x21
end

local function binding_for_button_code(code)
  for _, e in ipairs(BUTTON_TABLE) do
    if e.code == code then return e.kind, e.action end
  end
  return "mouse", "left"
end

local function label_for_binding(kind, action)
  for _, e in ipairs(BUTTON_TABLE) do
    if e.kind == kind and e.action == action then return e.label end
  end
  if kind == "macro" then return "Macro #" .. tostring(action) end
  if kind == "keyboard" or kind == "media" then return tostring(action) end
  return tostring(kind) .. ": " .. tostring(action)
end

local LIGHTING_MODES = {
  dpi_breathing    = { mode = 0x80, ext = false, single = false },
  cycle_breathing  = { mode = 0x90, ext = false, single = false },
  dpi_static       = { mode = 0xA0, ext = false, single = false },
  single_static    = { mode = 0xA0, ext = false, single = true  },
  flowing_water    = { mode = 0xB0, ext = false, single = false },
  mono_water       = { mode = 0xC0, ext = false, single = true  },
  comet            = { mode = 0xD0, ext = false, single = false },
  neon             = { mode = 0xE0, ext = false, single = false },
  ambilight        = { mode = 0xF0, ext = false, single = false },
  flicker          = { mode = 0x80, ext = true,  single = false },
  star_trek        = { mode = 0x90, ext = true,  single = false },
  ripple           = { mode = 0xA0, ext = true,  single = false },
  enraptured       = { mode = 0xB0, ext = true,  single = false },
  reactive         = { mode = 0x98, ext = false, single = false },
  single_breathing = { mode = 0x90, ext = false, single = true },
}

local function lighting_code_for(mode)
  return LIGHTING_MODES[mode] or { mode = 0x90, ext = false, single = false }
end

local function encode_color_packet(slot, hex)
  local safe_slot = clamp_int(slot, 0, 5)
  local c = perry.parse_hex(is_valid_hex(hex) and hex or "#0077ff")
  -- Physical Instant A825/EvoFox LED channel order is GRB (active-low 4-bit nibbles):
  -- b[2] low = inv(G), b[3] high = inv(R), b[3] low = inv(B)
  return {
    0x07, 0x14,
    bit32.bor(bit32.lshift(safe_slot, 5), inv_nibble(c.g)),
    bit32.bor(bit32.lshift(inv_nibble(c.r), 4), inv_nibble(c.b)),
    0, 0, 0, 0,
  }
end

local function encode_lighting_packet(l)
  local mode = l.mode or "single_static"
  local lc = lighting_code_for(mode)
  local br = (mode == "off") and 0 or clamp_int(l.brightness or 6, 0, 7)
  local spd = clamp_int(l.speed or 3, 0, 5)
  local dir = clamp_int(l.direction or 0, 0, 3)
  local sym = (l.symmetry == nil) and true or (l.symmetry == true)

  local mask = 0x81
  if not lc.single then
    local m7 = bit32.band(clamp_int(l.user_color_mask or 0x7F, 0, 255), 0x7F)
    if m7 == 0 then m7 = 0x7F end
    mask = bit32.bor(0x80, m7)
  end

  local ms = (mode == "off") and 0x97 or bit32.bor(lc.mode, spd)
  local dz = bit32.bor(sym and 0x40 or 0x00, bit32.lshift(dir, 4), 0x0B)
  local inv_b = bit32.band(7 - br, 0x07)
  local flag = lc.ext and 0x80 or 0x00
  return { 0x07, 0x13, mask, ms, dz, inv_b, flag, 0x02 }
end

local function make_mem_pkt(op, addr, off, val, last)
  return {
    0x07, 0x18,
    bit32.band(op, 0xFF),
    bit32.band(off or 0, 0xFF),
    bit32.band(addr, 0xFF),
    bit32.band(bit32.rshift(addr, 8), 0xFF),
    bit32.band(val or 0, 0xFF),
    bit32.band(last or 0, 0xFF),
  }
end

local function default_state()
  return {
    buttons = {
      { id = "left_click", kind = "mouse", action = "left" },
      { id = "right_click", kind = "mouse", action = "right" },
      { id = "middle_click", kind = "mouse", action = "middle" },
      { id = "side_forward", kind = "mouse", action = "forward" },
      { id = "side_back", kind = "mouse", action = "back" },
      { id = "dpi_cycle", kind = "dpi", action = "cycle_up" },
    },
    active_dpi_stage = 1,
    dpi_stages = {
      { value = 600,  enabled = true, color = "#ff0000" },
      { value = 1200, enabled = true, color = "#ffff00" },
      { value = 1600, enabled = true, color = "#00ff00" },
      { value = 2400, enabled = true, color = "#00ffff" },
      { value = 3200, enabled = true, color = "#0000ff" },
      { value = 6400, enabled = true, color = "#ff00ff" },
    },
    polling_rate = 500,
    double_click_ms = 200,
    lighting = {
      mode = "single_static",
      color = "#0077ff",
      brightness = 6,
      speed = 3,
      direction = 0,
      symmetry = true,
      user_color_mask = 0x7F,
      react_button_mask = 0x3F,
      user_colors = { "#ff0000", "#ffff00", "#00ff00", "#00ffff", "#0000ff", "#ff00ff", "#ff00ff" },
    },
  }
end

local function deep_validate(raw, ctx)
  local st = default_state()
  if type(raw) ~= "table" then return st end

  if type(raw.buttons) == "table" and #raw.buttons == 6 then
    for i = 1, 6 do
      if type(raw.buttons[i]) == "table" then
        local bkind = tostring(raw.buttons[i].kind or "mouse")
        local baction = tostring(raw.buttons[i].action or "left")
        if st.buttons[i].id == "dpi_cycle" and
           (bkind == "keyboard" or bkind == "media" or bkind == "macro") then
          bkind = "dpi"
          baction = "cycle_up"
        end
        st.buttons[i] = {
          id = st.buttons[i].id,
          kind = bkind,
          action = baction,
        }
      end
    end
  end

  st.active_dpi_stage = clamp_int(raw.active_dpi_stage ~= nil and raw.active_dpi_stage or 1, 0, 5)
  local pr = clamp_int(raw.polling_rate or 500, 125, 1000)
  if pr ~= 125 and pr ~= 250 and pr ~= 500 and pr ~= 1000 then pr = 500 end
  st.polling_rate = pr
  st.double_click_ms = clamp_int(raw.double_click_ms or 200, 8, 300)

  local allowed = allowed_dpi_table(ctx)
  if type(raw.dpi_stages) == "table" and #raw.dpi_stages == 6 then
    local any_en = false
    for i = 1, 6 do
      local s = raw.dpi_stages[i] or {}
      local dpi = clamp_int(s.value or 800, 200, 12800)
      local best = allowed[1]
      local bd = math.abs(dpi - best)
      for _, cand in ipairs(allowed) do
        local d = math.abs(dpi - cand)
        if d < bd then best = cand; bd = d end
      end
      local en = (s.enabled == nil) and true or (s.enabled == true)
      if en then any_en = true end
      local col = is_valid_hex(s.color) and s.color or "#0077ff"
      st.dpi_stages[i] = { value = best, enabled = en, color = col }
    end
    if not any_en then st.dpi_stages[1].enabled = true end
  end

  if type(raw.lighting) == "table" then
    local rl = raw.lighting
    local sl = st.lighting
    sl.mode = tostring(rl.mode or "single_static")
    sl.color = is_valid_hex(rl.color) and rl.color or "#0077ff"
    sl.brightness = clamp_int(rl.brightness ~= nil and rl.brightness or 6, 0, 7)
    sl.speed = clamp_int(rl.speed ~= nil and rl.speed or 3, 0, 5)
    sl.direction = clamp_int(rl.direction ~= nil and rl.direction or 0, 0, 3)
    sl.symmetry = (rl.symmetry == nil) and true or (rl.symmetry == true)
    local mask = bit32.band(clamp_int(rl.user_color_mask ~= nil and rl.user_color_mask or 0x7F, 0, 255), 0x7F)
    sl.user_color_mask = (mask == 0) and 0x7F or mask
    local rmask = bit32.band(clamp_int(rl.react_button_mask ~= nil and rl.react_button_mask or 0x3F, 0, 255), 0x3F)
    sl.react_button_mask = (rmask == 0) and 0x3F or rmask
    if type(rl.user_colors) == "table" and (#rl.user_colors == 6 or #rl.user_colors == 7) then
      for i = 1, 6 do
        local uc = rl.user_colors[i]
        sl.user_colors[i] = is_valid_hex(uc) and uc or "#ff0000"
      end
      local u7 = rl.user_colors[7] or rl.user_colors[6]
      sl.user_colors[7] = is_valid_hex(u7) and u7 or sl.user_colors[6]
    end
    if type(rl.mode_palettes) == "table" then
      sl.mode_palettes = rl.mode_palettes
    end
    if type(rl.mode_colors) == "table" then
      sl.mode_colors = rl.mode_colors
    end
  end

  return st
end

local function hw_sleep(ctx, ms)
  if not (ctx and ctx.device and ctx.device.simulated) and ms > 0 then
    perry.sleep_ms(ms)
  end
end

local function is_unseeded_sim_reply(ctx, rep)
  if not (ctx and ctx.device and ctx.device.simulated) then return false end
  if #rep < 8 then return true end
  return rep[2] == 0 and rep[3] == 0 and rep[4] == 0 and rep[5] == 0 and rep[7] == 0 and rep[8] == 0
end

local function read_eeprom_range(ctx, addr, length)
  local last = length - 1
  local out = {}
  for i = 0, last do
    perry.send_feature(make_mem_pkt(0x03, addr, i, 0, last))
    hw_sleep(ctx, 2)
  end
  perry.send_feature(make_mem_pkt(0x00, addr))
  hw_sleep(ctx, 4)

  for i = 0, last do
    perry.send_feature(make_mem_pkt(0x05, addr, i, 0, last))
    hw_sleep(ctx, 2)
    local rep = perry.get_feature(0x07, 8)
    if is_unseeded_sim_reply(ctx, rep) then
      table.insert(out, sim_shadow[addr + i] or 0)
    else
      table.insert(out, (#rep >= 2) and rep[2] or 0)
    end
  end
  hw_sleep(ctx, 4)
  perry.send_feature(make_mem_pkt(0x00, 0x0000))
  hw_sleep(ctx, 16)
  return out
end

local function read_eeprom_all(ctx)
  local mem = {}
  for addr = 0x0000, 0x0038, 8 do
    local blk = read_eeprom_range(ctx, addr, 8)
    for i = 1, 8 do mem[addr + i - 1] = blk[i] end
  end
  return mem
end

local function build_desired_fragments(st)
  local frags = {}
  local btns = st.buttons

  -- 1. Buttons (0x0008..0x000D) — preserve 0x000E..0x000F
  local f08 = {}
  for reg = 1, 6 do
    local ui = BUTTON_REG_ORDER[reg]
    local b = btns[ui]
    local host_rule = (b.kind == "keyboard" or b.kind == "media" or b.kind == "macro")
    f08[reg] = (ui <= 5 and host_rule) and DEFAULT_BUTTON_CODES[reg] or button_code_for_binding(b.kind, b.action)
  end
  frags[0x0008] = f08

  -- 2. DPI values & high bits (0x0013 len 1, 0x0015..0x0017 len 3)
  local stages = st.dpi_stages
  local high_mask, en_mask = 0, 0
  local lo = {}
  for i = 1, 6 do
    local c5 = dpi_to_5bit(stages[i].value)
    if bit32.band(c5, 0x10) ~= 0 then high_mask = bit32.bor(high_mask, bit32.lshift(1, i - 1)) end
    lo[i] = bit32.band(c5, 0x0F)
    if stages[i].enabled then en_mask = bit32.bor(en_mask, bit32.lshift(1, i - 1)) end
  end
  frags[0x0013] = { high_mask }
  frags[0x0015] = {
    bit32.bor(bit32.lshift(lo[1], 4), lo[2]),
    bit32.bor(bit32.lshift(lo[3], 4), lo[4]),
    bit32.bor(bit32.lshift(lo[5], 4), lo[6]),
  }

  -- 3. Active stage, enabled mask, double click, lighting mode, mask, polling (0x0018..0x001E)
  local dc = clamp_int(st.double_click_ms, 8, 300)
  local l = st.lighting
  local mode = l.mode or "single_static"
  local lc = lighting_code_for(mode)
  local spd = clamp_int(l.speed or 3, 0, 5)
  local byte_1c = (mode == "off") and 0x97 or bit32.bor(lc.mode, spd)
  local m7 = bit32.band(clamp_int(l.user_color_mask or 0x7F, 0, 255), 0x7F)
  if m7 == 0 then m7 = 0x7F end
  local byte_1d = lc.single and 0x81 or bit32.bor(0x80, m7)
  frags[0x0018] = {
    0x18 + clamp_int(st.active_dpi_stage, 0, 5),
    (en_mask == 0) and 0x01 or en_mask,
    bit32.band(dc, 0xFF),
    bit32.band(bit32.rshift(dc, 8), 0xFF),
    byte_1c,
    byte_1d,
    polling_divisor(st.polling_rate),
  }

  -- 4. Stage colors & User colors 0..5 (0x0020..0x0031), hardware channel order (G, R, B)
  -- When in single_* / mono_water modes, write `l.color` to all hardware slots 0..5 (and u6)
  -- so firmware always renders the exact selected color while keeping saved user_colors intact.
  local sync_stage = (mode == "dpi_static" or mode == "dpi_breathing")
  local seq = {}
  for i = 1, 6 do
    local u_hex = lc.single and l.color
        or (sync_stage and stages[i].color or l.user_colors[i])
    local d_hex = stages[i].color
    local uc = perry.parse_hex(is_valid_hex(u_hex) and u_hex or "#0077ff")
    local sc = perry.parse_hex(is_valid_hex(d_hex) and d_hex or "#0077ff")
    table.insert(seq, bit32.bor(bit32.lshift(inv_nibble(uc.g), 4), inv_nibble(sc.g)))
    table.insert(seq, bit32.bor(bit32.lshift(inv_nibble(uc.r), 4), inv_nibble(sc.r)))
    table.insert(seq, bit32.bor(bit32.lshift(inv_nibble(uc.b), 4), inv_nibble(sc.b)))
  end
  frags[0x0020] = { seq[1], seq[2], seq[3], seq[4], seq[5], seq[6], seq[7], seq[8] }
  frags[0x0028] = { seq[9], seq[10], seq[11], seq[12], seq[13], seq[14], seq[15], seq[16] }
  frags[0x0030] = { seq[17], seq[18] }

  -- 5. Extended flag, direction/sym, user6 & brightness
  frags[0x0033] = { lc.ext and 0xBF or 0x3F }
  local dir = clamp_int(l.direction or 0, 0, 3)
  local sym = (l.symmetry == nil) and true or (l.symmetry == true)
  frags[0x003A] = { bit32.bor(sym and 0x40 or 0x00, bit32.lshift(dir, 4), 0x0B) }

  local u6_hex = lc.single and l.color or (sync_stage and stages[6].color or (l.user_colors[7] or l.user_colors[6]))
  local u6 = perry.parse_hex(is_valid_hex(u6_hex) and u6_hex or "#ff00ff")
  local br = (mode == "off") and 0 or clamp_int(l.brightness or 6, 0, 7)
  frags[0x003E] = {
    bit32.bor(bit32.lshift(inv_nibble(u6.g), 4), inv_nibble(u6.r)),
    bit32.bor(bit32.lshift(bit32.band(7 - br, 0x07), 4), inv_nibble(u6.b)),
  }

  return frags
end

local PROFILE_BLOCKS = { 0x0008, 0x0010, 0x0018, 0x0020, 0x0028, 0x0030, 0x0038 }

local function ordered_addrs(tbl)
  local keys = {}
  for k in pairs(tbl) do table.insert(keys, k) end
  table.sort(keys)
  return keys
end

-- Merge fragments into 8-byte aligned hardware EEPROM blocks while preserving reserved
-- bytes and reserved low bits (matching Instant A825 firmware expectations).
local function plan_block_writes(before_mem, st)
  local frags = build_desired_fragments(st)
  local merged = {}
  for _, blk_addr in ipairs(PROFILE_BLOCKS) do
    local b = {}
    for i = 0, 7 do b[i + 1] = before_mem[blk_addr + i] or 0 end
    merged[blk_addr] = b
  end

  for faddr, data in pairs(frags) do
    for off = 0, #data - 1 do
      local abs = faddr + off
      local blk = math.floor(abs / 8) * 8
      local idx = (abs - blk) + 1
      local val = data[off + 1]
      if merged[blk] then
        local old = merged[blk][idx]
        if abs == 0x0033 then
          local low7 = bit32.band(old, 0x7F)
          local base = (low7 ~= 0) and low7 or 0x3F
          merged[blk][idx] = bit32.bor(base, bit32.band(val, 0x80))
        elseif abs == 0x003A then
          local low4 = bit32.band(old, 0x0F)
          local base = (low4 ~= 0) and bit32.band(old, 0x8F) or 0x0B
          merged[blk][idx] = bit32.bor(base, bit32.band(val, 0x70))
        else
          merged[blk][idx] = val
        end
      end
    end
  end

  local writes = {}
  for _, blk_addr in ipairs(PROFILE_BLOCKS) do
    local desired_blk = merged[blk_addr]
    for i = 0, 7 do
      if (before_mem[blk_addr + i] or 0) ~= desired_blk[i + 1] then
        writes[blk_addr] = desired_blk
        break
      end
    end
  end
  return writes
end

local function stage_eeprom_block(ctx, addr, bytes)
  local last = #bytes - 1
  for i = 0, last do
    perry.send_feature(make_mem_pkt(0x03, addr, i, bytes[i + 1], last))
    if ctx and ctx.device and ctx.device.simulated then
      sim_shadow[addr + i] = bytes[i + 1]
    end
    hw_sleep(ctx, 2)
  end
  hw_sleep(ctx, 16)
  perry.send_feature(make_mem_pkt(0x09, addr, 0, 0, last))
  hw_sleep(ctx, 16)
  perry.send_feature(make_mem_pkt(0x00, addr))
  hw_sleep(ctx, 16)
end

local function commit_and_verify_blocks(ctx, writes)
  local addrs = ordered_addrs(writes)
  if #addrs == 0 then return 0 end

  local ok, err = pcall(function()
    for _, addr in ipairs(addrs) do
      stage_eeprom_block(ctx, addr, writes[addr])
    end
    perry.send_feature(make_mem_pkt(0x10, 0x0000))
    hw_sleep(ctx, 16)
    perry.send_feature(make_mem_pkt(0x00, 0x0000))
    hw_sleep(ctx, 16)
    perry.send_feature({ 0x07, 0x20, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00 })
    hw_sleep(ctx, 16)
  end)
  if not ok then
    pcall(perry.send_feature, make_mem_pkt(0x00, 0x0000))
    error(err)
  end

  for _, addr in ipairs(addrs) do
    local blk = writes[addr]
    local actual = read_eeprom_range(ctx, addr, #blk)
    for i = 1, #blk do
      if actual[i] ~= blk[i] then
        error(string.format("EEPROM verification failed at 0x%04x", addr))
      end
    end
  end
  return #addrs
end

local function push_live_lighting(ctx, st)
  local l = st.lighting
  local mode = l.mode or "single_static"
  local lc = lighting_code_for(mode)
  local single_color = lc.single
  local dpi_mode = (mode == "dpi_static" or mode == "dpi_breathing")

  for slot = 0, 5 do
    local stage_col = st.dpi_stages[slot + 1] and st.dpi_stages[slot + 1].color
    local col = single_color and l.color
        or (dpi_mode and stage_col or l.user_colors[slot + 1])
    perry.send_feature(encode_color_packet(slot, is_valid_hex(col) and col or "#0077ff"))
    hw_sleep(ctx, 2)
  end
  perry.send_feature(encode_lighting_packet(l))
  hw_sleep(ctx, 4)
end

local function decode_mode_from_bytes(b1c, b1d, b33, prev_mode)
  local spd = bit32.band(b1c, 0x07)
  if spd == 7 then return "off" end
  local ext = bit32.band(b33, 0x80) ~= 0
  local hi4 = bit32.band(b1c, 0xF0)
  if ext then
    if hi4 == 0x80 then return "flicker" end
    if hi4 == 0x90 then return "star_trek" end
    if hi4 == 0xA0 then return "ripple" end
    if hi4 == 0xB0 then return "enraptured" end
    return "flicker"
  end
  if bit32.band(b1c, 0xF8) == 0x98 then return "reactive" end
  if hi4 == 0x80 then return "dpi_breathing" end
  if hi4 == 0x90 then
    if b1d == 0x81 then return "single_breathing" end
    return "cycle_breathing"
  end
  if hi4 == 0xA0 then
    return (b1d == 0x81) and "single_static" or "dpi_static"
  end
  if hi4 == 0xB0 then return "flowing_water" end
  if hi4 == 0xC0 then return "mono_water" end
  if hi4 == 0xD0 then return "comet" end
  if hi4 == 0xE0 then return "neon" end
  if hi4 == 0xF0 then return "ambilight" end
  return prev_mode or "single_static"
end

local function update_hw_snap_from_frags(frags)
  if not frags or not frags[0x0018] then
    last_hw_snap = nil
    return
  end
  last_hw_snap = {
    b18 = frags[0x0018][1],
    b19 = frags[0x0018][2],
    b1a = frags[0x0018][3],
    b1b = frags[0x0018][4],
    b1c = frags[0x0018][5],
    b1d = frags[0x0018][6],
    b1e = frags[0x0018][7],
    b33 = frags[0x0033] and frags[0x0033][1] or 0x3F,
    b3a = frags[0x003A] and frags[0x003A][1] or 0x4B,
    b3f = frags[0x003E] and frags[0x003E][2] or 0x00,
  }
end

local function decode_eeprom_to_state(mem, fallback)
  local st = fallback
  for reg = 1, 6 do
    local ui = BUTTON_REG_ORDER[reg]
    local prev_b = st.buttons[ui]
    local is_host_rule = prev_b and (prev_b.kind == "keyboard" or prev_b.kind == "media" or prev_b.kind == "macro")
    local raw_code = mem[0x0008 + reg - 1] or DEFAULT_BUTTON_CODES[reg]
    if not (is_host_rule and raw_code == DEFAULT_BUTTON_CODES[reg]) then
      local k, a = binding_for_button_code(raw_code)
      st.buttons[ui].kind = k
      st.buttons[ui].action = a
    end
  end

  local hi = mem[0x0013] or 0
  local lo = {
    bit32.rshift(mem[0x0015] or 0, 4), bit32.band(mem[0x0015] or 0, 0x0F),
    bit32.rshift(mem[0x0016] or 0, 4), bit32.band(mem[0x0016] or 0, 0x0F),
    bit32.rshift(mem[0x0017] or 0, 4), bit32.band(mem[0x0017] or 0, 0x0F),
  }
  for i = 1, 6 do
    local c5 = bit32.bor(lo[i], (bit32.band(bit32.rshift(hi, i - 1), 1) ~= 0) and 0x10 or 0)
    local dv = dpi_from_5bit(c5)
    if dv then st.dpi_stages[i].value = dv end
  end

  local b18 = mem[0x0018] or 0x19
  if b18 >= 0x18 and b18 <= 0x1D then st.active_dpi_stage = b18 - 0x18 end
  local en = mem[0x0019] or 0x3F
  for i = 1, 6 do st.dpi_stages[i].enabled = bit32.band(bit32.rshift(en, i - 1), 1) ~= 0 end
  st.double_click_ms = clamp_int(bit32.bor(mem[0x001A] or 0xC8, bit32.lshift(mem[0x001B] or 0, 8)), 8, 300)
  st.polling_rate = polling_from_divisor(mem[0x001E] or 1)

  local b1c = mem[0x001C] or 0xA3
  local b1d = mem[0x001D] or 0x81
  local b33 = mem[0x0033] or 0x3F
  local b3a = mem[0x003A] or 0x4B
  local spd = bit32.band(b1c, 0x07)
  if spd <= 5 then st.lighting.speed = spd end
  st.lighting.mode = decode_mode_from_bytes(b1c, b1d, b33, st.lighting.mode)
  st.lighting.symmetry = bit32.band(b3a, 0x40) ~= 0
  st.lighting.direction = bit32.band(bit32.rshift(b3a, 4), 0x03) == 0 and 0 or 1
  local single_mode = (st.lighting.mode == "single_static" or st.lighting.mode == "single_breathing")
  local dpi_mode = (st.lighting.mode == "dpi_static" or st.lighting.mode == "dpi_breathing")
  local mask = bit32.band(b1d, 0x7F)
  if mask ~= 0 and not single_mode then st.lighting.user_color_mask = mask end

  for s = 0, 5 do
    local b0 = mem[0x0020 + 3 * s] or 0
    local b1 = mem[0x0020 + 3 * s + 1] or 0
    local b2 = mem[0x0020 + 3 * s + 2] or 0
    -- Hardware stores active-low (G, R, B) nibbles per slot
    st.dpi_stages[s + 1].color = decode_inv_rgb(bit32.band(b1, 0x0F), bit32.band(b0, 0x0F), bit32.band(b2, 0x0F))
    if s == 0 and single_mode then
      st.lighting.color = decode_inv_rgb(bit32.rshift(b1, 4), bit32.rshift(b0, 4), bit32.rshift(b2, 4))
    elseif not single_mode and not dpi_mode then
      st.lighting.user_colors[s + 1] = decode_inv_rgb(bit32.rshift(b1, 4), bit32.rshift(b0, 4), bit32.rshift(b2, 4))
    end
  end

  local b3e = mem[0x003E] or 0
  local b3f = mem[0x003F] or 0
  if st.lighting.mode ~= "off" then
    st.lighting.brightness = 7 - bit32.band(bit32.rshift(b3f, 4), 0x07)
  end
  if not single_mode and not dpi_mode then
    st.lighting.user_colors[7] = decode_inv_rgb(bit32.band(b3e, 0x0F), bit32.rshift(b3e, 4), bit32.band(b3f, 0x0F))
  end
  return st
end

local function update_hw_snap_from_mem(mem)
  local b18 = mem[0x0018] or 0x19
  local b1c = mem[0x001C] or 0xA3
  local b1d = mem[0x001D] or 0x81
  local b1e = mem[0x001E] or 0x01
  local b33 = mem[0x0033] or 0x3F
  local b3a = mem[0x003A] or 0x4B
  local b3f = mem[0x003F] or 0x00
  last_hw_snap = {
    b18 = b18,
    b19 = mem[0x0019] or 0x3F,
    b1a = mem[0x001A] or 0xC8,
    b1b = mem[0x001B] or 0x00,
    b1c = b1c,
    b1d = b1d,
    b1e = b1e,
    b33 = b33,
    b3a = b3a,
    b3f = b3f,
  }
end

-- ---------------------------------------------------------------------------
-- Module Lifecycle & Facets
-- ---------------------------------------------------------------------------

function M.init(ctx)
  for k, v in pairs(FACTORY_SEED) do sim_shadow[k] = v end
  local frags = build_desired_fragments(default_state())
  for addr, bytes in pairs(frags) do
    for i = 1, #bytes do sim_shadow[addr + i - 1] = bytes[i] end
  end
end

function M.describe(ctx)
  local wireless = is_wireless(ctx)
  local allowed = allowed_dpi_table(ctx)
  local function make_preset(id, name, desc, dpi_vals, active_idx, polling, color)
    local pst = default_state()
    for i = 1, #dpi_vals do pst.dpi_stages[i].value = dpi_vals[i] end
    pst.active_dpi_stage = active_idx
    pst.polling_rate = polling
    pst.lighting.color = color
    return { id = id, name = name, description = desc, state = pst }
  end

  return {
    device_id = "org.perry.evofox-phantom-air",
    display_name = "EvoFox Phantom Air",
    manufacturer = "Amkette / EvoFox",
    model_number = wireless and "Instant S203 (Wireless)" or "Instant A825 (Wired)",
    firmware_version = wireless and "S203" or "A825",
    transport_name = wireless and "USB 2.4GHz HID" or "USB HID",
    category = "mouse",
    default_state = default_state(),
    builtin_presets = {
      make_preset("Default", "Default", "Balanced 600–6400 DPI @ 500 Hz", {600, 1200, 1600, 2400, 3200, 6400}, 1, 500, "#0077FF"),
      make_preset("FPS", "FPS", "Precision 600–3200 DPI @ 1000 Hz", {600, 800, 1200, 1600, 2400, 3200}, 1, 1000, "#FF2222"),
      make_preset("MOBA", "MOBA", "Quick snap 1200–4800 DPI @ 1000 Hz", {1200, 1600, 2400, 3200, 4000, 4800}, 2, 1000, "#00FF88"),
      make_preset("RTS", "RTS / Strategy", "Wide map panning 1000–5600 DPI @ 1000 Hz", {1000, 1600, 2400, 3200, 4800, 5600}, 2, 1000, "#FFAA00"),
      make_preset("Creative", "Creative Precision", "Pixel-accurate 600–2400 DPI @ 500 Hz", {600, 800, 1000, 1200, 1600, 2400}, 0, 500, "#00FFFF"),
      make_preset("Work", "Office / Work", "Calm desktop pacing @ 500 Hz", {800, 1200, 1600, 2000, 2400, 3200}, 1, 500, "#8AB4F8"),
      make_preset("High-DPI", "High-DPI", "Ultra-fast up to 12,800 DPI @ 1000 Hz", {1600, 3200, 4800, 6400, 9600, 12800}, 3, 1000, "#FF00FF"),
      make_preset("Power-Saver", "Power Saver", "Low polling 800–4800 DPI @ 125 Hz", {800, 1200, 1600, 2400, 3200, 4800}, 1, 125, "#00FF00"),
    },
    controls = {
      remap_allowed = true,
      inputs = {
        { id = "left_click",   label = "Left Click",   svg_element_id = "plate-left",  anchor_x = 0.388, anchor_y = 0.245, kind = "button", programmable = true, supports_macros = true },
        { id = "right_click",  label = "Right Click",  svg_element_id = "plate-right", anchor_x = 0.614, anchor_y = 0.245, kind = "button", programmable = true, supports_macros = true },
        { id = "middle_click", label = "Scroll Wheel", svg_element_id = "wheel-tread", anchor_x = 0.502, anchor_y = 0.268, kind = "wheel",  programmable = true, supports_macros = true },
        { id = "side_forward", label = "Forward",      svg_element_id = "forward-cap", anchor_x = 0.292, anchor_y = 0.422, kind = "button", programmable = true, supports_macros = true },
        { id = "side_back",    label = "Back",         svg_element_id = "back-cap",    anchor_x = 0.301, anchor_y = 0.562, kind = "button", programmable = true, supports_macros = true },
        { id = "dpi_cycle",    label = "DPI Switch",   svg_element_id = "dpi-cap",     anchor_x = 0.508, anchor_y = 0.424, kind = "button", programmable = true, supports_macros = false, physical_summary = "Native hardware actions only" },
      },
      available_actions = {
        { id = "mouse:left", label = "Left Click", category = "Mouse", kind = "mouse", action = "left" },
        { id = "mouse:right", label = "Right Click", category = "Mouse", kind = "mouse", action = "right" },
        { id = "mouse:middle", label = "Middle Click", category = "Mouse", kind = "mouse", action = "middle" },
        { id = "mouse:back", label = "Back (Thumb)", category = "Mouse", kind = "mouse", action = "back" },
        { id = "mouse:forward", label = "Forward (Thumb)", category = "Mouse", kind = "mouse", action = "forward" },
        { id = "mouse:double_click", label = "Double Click", category = "Mouse", kind = "mouse", action = "double_click" },
        { id = "mouse:rapid_fire", label = "Rapid Fire", category = "Mouse", kind = "mouse", action = "rapid_fire" },
        { id = "dpi:cycle_up", label = "Cycle DPI Up", category = "DPI", kind = "dpi", action = "cycle_up" },
        { id = "dpi:cycle_down", label = "Cycle DPI Down", category = "DPI", kind = "dpi", action = "cycle_down" },
        { id = "lighting:next", label = "Next Lighting Mode", category = "Lighting", kind = "lighting", action = "next" },
        { id = "profile:next", label = "Next Profile", category = "Profile", kind = "profile", action = "next" },
        { id = "kb:copy", label = "Copy (Ctrl+C)", category = "Shortcuts", kind = "keyboard", action = "chord:LEFTCTRL+C", host_only = true },
        { id = "kb:paste", label = "Paste (Ctrl+V)", category = "Shortcuts", kind = "keyboard", action = "chord:LEFTCTRL+V", host_only = true },
        { id = "media:play_pause", label = "Play / Pause", category = "Media", kind = "media", action = "PLAYPAUSE", host_only = true },
        { id = "disabled", label = "Disabled", category = "Other", kind = "disabled", action = "disabled" },
      },
    },
    lighting = {
      color_range = {
        kind = "rgb4bit", bit_depth = 4, max_distinct_colors = 4096,
        indexed_stops = { "#FF0000", "#FFFF00", "#00FF00", "#00FFFF", "#0000FF", "#8000FF", "#FF00FF" },
        supports_wheel = true,
        range_label = "4-bit active-low RGB (4,096 colors)",
      },
      min_brightness = 0, max_brightness = 7, min_speed = 0, max_speed = 5,
      supports_palette = true, palette_variable_size = false, default_palette_slots = 7, max_palette_slots = 7,
      miniature_svg_highlights = { "dpi-cap" },
      zones = { { id = "primary", name = "Logo & Scroll", svg_zone_id = "" } },
      effects = {
        { id = "single_static",    name = "Static",       preview_pattern = "static",    uses_color = true,  uses_palette = false, uses_speed = false, uses_brightness = true,  uses_direction = false, uses_reactive_mask = false },
        { id = "single_breathing", name = "Breathing",    preview_pattern = "breathing", uses_color = true,  uses_palette = false, uses_speed = true,  uses_brightness = true,  uses_direction = false, uses_reactive_mask = false },
        { id = "dpi_static",       name = "DPI Color",    preview_pattern = "static",    uses_color = false, uses_palette = false, uses_speed = false, uses_brightness = true,  uses_direction = false, uses_reactive_mask = false },
        { id = "dpi_breathing",    name = "DPI Breath",   preview_pattern = "breathing", uses_color = false, uses_palette = false, uses_speed = true,  uses_brightness = true,  uses_direction = false, uses_reactive_mask = false },
        { id = "flowing_water",    name = "Flow",         preview_pattern = "palette",   uses_color = true,  uses_palette = true,  uses_speed = true,  uses_brightness = true,  uses_direction = true,  uses_reactive_mask = false },
        { id = "cycle_breathing",  name = "Cycle Breath", preview_pattern = "palette",   uses_color = true,  uses_palette = true,  uses_speed = true,  uses_brightness = true,  uses_direction = false, uses_reactive_mask = false },
        { id = "mono_water",       name = "Mono Water",   preview_pattern = "mono_water", uses_color = true,  uses_palette = false, uses_speed = true,  uses_brightness = true,  uses_direction = true,  uses_reactive_mask = false },
        { id = "comet",            name = "Comet",        preview_pattern = "palette",   uses_color = true,  uses_palette = true,  uses_speed = true,  uses_brightness = true,  uses_direction = true,  uses_reactive_mask = false },
        { id = "neon",             name = "Neon",         preview_pattern = "neon",      uses_color = false, uses_palette = false, uses_speed = true,  uses_brightness = true,  uses_direction = false, uses_reactive_mask = false },
        { id = "ambilight",        name = "Ambilight",    preview_pattern = "wave",      uses_color = false, uses_palette = false, uses_speed = true,  uses_brightness = true,  uses_direction = false, uses_reactive_mask = false },
        { id = "flicker",          name = "Flicker",      preview_pattern = "wave",      uses_color = false, uses_palette = false, uses_speed = true,  uses_brightness = true,  uses_direction = false, uses_reactive_mask = false },
        { id = "star_trek",        name = "Star Trek",    preview_pattern = "static",    uses_color = false, uses_palette = false, uses_speed = false, uses_brightness = true,  uses_direction = false, uses_reactive_mask = false },
        { id = "ripple",           name = "Ripple",       preview_pattern = "wave",      uses_color = false, uses_palette = false, uses_speed = true,  uses_brightness = true,  uses_direction = false, uses_reactive_mask = false },
        { id = "enraptured",       name = "Enraptured",   preview_pattern = "wave",      uses_color = false, uses_palette = false, uses_speed = true,  uses_brightness = true,  uses_direction = false, uses_reactive_mask = false },
        { id = "reactive",         name = "Response",     preview_pattern = "reactive",  uses_color = false, uses_palette = false, uses_speed = true,  uses_brightness = true,  uses_direction = false, uses_reactive_mask = true },
        { id = "off",              name = "LED Off",      preview_pattern = "off",       uses_color = false, uses_palette = false, uses_speed = false, uses_brightness = false, uses_direction = false, uses_reactive_mask = false },
      },
    },
    performance_sections = {
      {
        id = "dpi", title = "Sensor DPI Stages",
        subtitle = wireless and "Instant S203 discrete hardware DPI table (200–12,800 DPI)"
                            or  "Instant A825 discrete hardware DPI table (600–12,800 DPI)",
        items = {
          { key = "dpi_stages", label = "DPI Stages", type = "dpi_stages", discrete_steps = allowed },
        },
      },
      {
        id = "tuning", title = "Polling & Timing",
        items = {
          { key = "polling_rate", label = "USB Polling Rate", unit = "Hz", type = "segmented",
            choices = { {"125", "125 Hz"}, {"250", "250 Hz"}, {"500", "500 Hz"}, {"1000", "1000 Hz"} } },
          { key = "double_click_ms", label = "Double Click Speed", unit = "ms", type = "slider", min_val = 8, max_val = 300, step = 1 },
        },
      },
    },
    onboard = {
      has_onboard_memory = true,
      onboard_profile_slots = 1,
      memory_summary = "64-byte EEPROM (0x0000..0x003F)",
      firmware_capabilities = { "Hardware DPI Stages", "Active-Low RGB EEPROM", "Native Button Table (0x0008)" },
    },
    maintenance_actions = {
      { id = "repair_buttons", label = "Repair Button Table (0x0008)", description = "Restore factory button register mapping", destructive = true },
      { id = "factory_defaults", label = "Reset to Official Defaults", description = "Restore local profile and EEPROM defaults", destructive = true },
    },
  }
end

function M.validate_state(ctx, state)
  return deep_validate(state, ctx)
end

function M.read_bindings(ctx, state)
  local out = perry.array({})
  if type(state.buttons) ~= "table" then return out end
  for _, b in ipairs(state.buttons) do
    table.insert(out, {
      control_id = b.id,
      kind = b.kind,
      action = b.action,
      label = label_for_binding(b.kind, b.action),
    })
  end
  return out
end

function M.build_host_rules(ctx, state)
  local out = perry.array({})
  if type(state.buttons) ~= "table" then return out end
  for _, b in ipairs(state.buttons) do
    if b.kind == "keyboard" or b.kind == "media" or b.kind == "macro" then
      local code = nil
      if b.id == "left_click" then code = 0x110
      elseif b.id == "right_click" then code = 0x111
      elseif b.id == "middle_click" then code = 0x112
      elseif b.id == "side_back" then code = 0x113
      elseif b.id == "side_forward" then code = 0x114
      end
      if code then
        table.insert(out, {
          source_input_kind = "mouse_button",
          source_code = code,
          target_kind = b.kind,
          target_action = b.action,
          allow_keyboard_remap = false,
        })
      end
    end
  end
  return out
end

function M.write_binding(ctx, state, control_id, binding)
  local st = deep_validate(state, ctx)
  if type(binding) ~= "table" then return st end
  local kind = tostring(binding.kind or "mouse")
  local action = tostring(binding.action or "left")
  if control_id == "dpi_cycle" and (kind == "keyboard" or kind == "media" or kind == "macro") then
    error("DPI Switch supports native hardware actions only")
  end
  for i = 1, #st.buttons do
    if st.buttons[i].id == control_id then
      st.buttons[i].kind = kind
      st.buttons[i].action = action
      st.buttons[i].label = tostring(binding.label or "")
      break
    end
  end
  return st
end

function M.describe_live_color(ctx, state, hex, slot)
  local q = quantize_4bit_hex(hex)
  local c = perry.parse_hex(q)
  local s = clamp_int(slot or 0, 0, 6)
  local pkt = encode_color_packet(s, q)
  local phex = perry.hex_packet(pkt)
  local r4 = math.floor((c.r + 8) / 17)
  local g4 = math.floor((c.g + 8) / 17)
  local b4 = math.floor((c.b + 8) / 17)
  if s == 6 then
    return {
      quantized_hex = q,
      hardware_readout = string.format(
        "Mouse takes (S7, EEPROM 0x3E): %s · R=%d G=%d B=%d (commit via Apply)",
        q, r4, g4, b4),
      packet_hex = phex,
    }
  end
  return {
    quantized_hex = q,
    hardware_readout = string.format("Mouse takes (S%d): %s · R=%d G=%d B=%d · HID %s",
                                     s + 1, q, r4, g4, b4, phex),
    packet_hex = phex,
  }
end

function M.apply_live_lighting(ctx, state)
  local st = deep_validate(state, ctx)
  push_live_lighting(ctx, st)
end

function M.apply_state(ctx, state, mode)
  local st = deep_validate(state, ctx)
  if mode == "preview" then
    push_live_lighting(ctx, st)
    return "Updated live lighting preview"
  end

  local before = read_eeprom_all(ctx)
  if (before[0x0019] or 0) == 0 then
    error("Controller returned invalid EEPROM read (DPI mask 0); wait a moment and retry")
  end
  local writes = plan_block_writes(before, st)
  local count = commit_and_verify_blocks(ctx, writes)

  push_live_lighting(ctx, st)
  update_hw_snap_from_frags(build_desired_fragments(st))
  return string.format("Committed %d verified 8-byte EEPROM block(s) + live lighting sync", count)
end

function M.dry_run_summary(ctx, state)
  local st = deep_validate(state, ctx)
  local c_pkt = perry.hex_packet(encode_color_packet(0, st.lighting.color))
  local l_pkt = perry.hex_packet(encode_lighting_packet(st.lighting))
  return "Planned live HID packets (brokered):\n  0x07 0x14 -> " .. c_pkt .. "\n  0x07 0x13 -> " .. l_pkt .. "\n"
end

function M.poll_telemetry(ctx)
  poll_ticks = poll_ticks + 1
  local active = perry.poll_activity()
  local is_sim = (ctx and ctx.device and ctx.device.simulated) == true

  -- In simulator mode, stay event-driven so mock input tests don't add unexpected polls;
  -- on real hardware, check on any HID event AND periodically every ~1.3s to catch internal DPI/LED button presses.
  if is_sim then
    if not active then return {} end
    local out = { reactive_input_triggered = true }
    local bytes = read_eeprom_range(ctx, 0x0018, 1)
    if #bytes >= 1 and bytes[1] >= 0x18 and bytes[1] <= 0x1D then
      out.active_dpi_stage = bytes[1] - 0x18
    end
    return out
  end

  if not active and (poll_ticks % 2 ~= 0) then
    return {}
  end

  -- Fast 1-byte active-DPI check (0x0018) on idle hardware ticks; only inspect extra
  -- state registers when input activity occurred or active DPI / periodic sync triggers.
  local out = {}
  if active then out.reactive_input_triggered = true end

  if not last_hw_snap or active or (poll_ticks % 6 == 0) then
    local blk = read_eeprom_range(ctx, 0x0018, 7)
    if #blk < 7 then return out end
    local b18, b19, b1a, b1b, b1c, b1d, b1e =
        blk[1], blk[2], blk[3], blk[4], blk[5], blk[6], blk[7]

    if not last_hw_snap then
      local b33 = (read_eeprom_range(ctx, 0x0033, 1)[1]) or 0x3F
      local b3a = (read_eeprom_range(ctx, 0x003A, 1)[1]) or 0x4B
      local b3f = (read_eeprom_range(ctx, 0x003F, 1)[1]) or 0x00
      last_hw_snap = {
        b18 = b18, b19 = b19, b1a = b1a, b1b = b1b,
        b1c = b1c, b1d = b1d, b1e = b1e,
        b33 = b33, b3a = b3a, b3f = b3f,
      }
      if b18 >= 0x18 and b18 <= 0x1D then
        out.active_dpi_stage = b18 - 0x18
      end
      return out
    end

    local patch = {}
    local any_change = false

    if b18 ~= last_hw_snap.b18 and b18 >= 0x18 and b18 <= 0x1D then
      local stage = b18 - 0x18
      out.active_dpi_stage = stage
      patch.active_dpi_stage = stage
      any_change = true
    end

    if b1e ~= last_hw_snap.b1e then
      patch.polling_rate = polling_from_divisor(b1e)
      any_change = true
    end

    if b1a ~= last_hw_snap.b1a or b1b ~= last_hw_snap.b1b then
      patch.double_click_ms = clamp_int(bit32.bor(b1a, bit32.lshift(b1b, 8)), 8, 300)
      any_change = true
    end

    if b1c ~= last_hw_snap.b1c or b1d ~= last_hw_snap.b1d then
      local b33 = (read_eeprom_range(ctx, 0x0033, 1)[1]) or last_hw_snap.b33
      local b3a = (read_eeprom_range(ctx, 0x003A, 1)[1]) or last_hw_snap.b3a
      local b3f = (read_eeprom_range(ctx, 0x003F, 1)[1]) or last_hw_snap.b3f
      local lpatch = {
        mode = decode_mode_from_bytes(b1c, b1d, b33, nil),
        symmetry = bit32.band(b3a, 0x40) ~= 0,
        direction = bit32.band(bit32.rshift(b3a, 4), 0x03) == 0 and 0 or 1,
      }
      local spd = bit32.band(b1c, 0x07)
      if spd <= 5 then lpatch.speed = spd end
      if spd ~= 7 then lpatch.brightness = 7 - bit32.band(bit32.rshift(b3f, 4), 0x07) end
      local single_mode = (lpatch.mode == "single_static" or lpatch.mode == "single_breathing")
      local mask = bit32.band(b1d, 0x7F)
      if mask ~= 0 and not single_mode then lpatch.user_color_mask = mask end
      patch.lighting = lpatch
      last_hw_snap.b33 = b33
      last_hw_snap.b3a = b3a
      last_hw_snap.b3f = b3f
      any_change = true
    end

    last_hw_snap.b18 = b18
    last_hw_snap.b19 = b19
    last_hw_snap.b1a = b1a
    last_hw_snap.b1b = b1b
    last_hw_snap.b1c = b1c
    last_hw_snap.b1d = b1d
    last_hw_snap.b1e = b1e

    if any_change then
      out.state_patch = patch
    end
    return out
  end

  local b18 = read_eeprom_range(ctx, 0x0018, 1)[1]
  if b18 and b18 >= 0x18 and b18 <= 0x1D and b18 ~= last_hw_snap.b18 then
    last_hw_snap.b18 = b18
    local stage = b18 - 0x18
    out.active_dpi_stage = stage
    out.state_patch = { active_dpi_stage = stage }
  end
  return out
end

function M.run_diagnostics(ctx, state)
  local st = deep_validate(state, ctx)
  local live = read_eeprom_all(ctx)
  if (live[0x0019] or 0) == 0 then
    return {
      ok = false,
      in_sync = false,
      summary = "Controller returned invalid EEPROM read (DPI mask 0); wait a moment and retry diagnostics.",
      packet_log = "",
    }
  end
  local needed = plan_block_writes(live, st)
  local needed_keys = ordered_addrs(needed)
  local lines = {}
  for addr = 0x0000, 0x0038, 8 do
    local b = {}
    for i = 0, 7 do table.insert(b, live[addr + i] or 0) end
    table.insert(lines, string.format("0x%04x: %s", addr, perry.hex_packet(b)))
  end
  return {
    ok = true,
    in_sync = (#needed_keys == 0),
    summary = (#needed_keys == 0)
        and "Controller EEPROM is in sync with active profile."
        or  string.format("%d EEPROM block(s) differ from local profile.", #needed_keys),
    packet_log = table.concat(lines, "\n") .. "\n",
  }
end

function M.pull_from_device(ctx, state)
  local st = deep_validate(state, ctx)
  local live = read_eeprom_all(ctx)
  if (live[0x0019] or 0) == 0 then
    error("Controller returned invalid EEPROM read (DPI mask 0); wait a moment and retry")
  end
  update_hw_snap_from_mem(live)
  return { state = decode_eeprom_to_state(live, st) }
end

function M.run_maintenance_action(ctx, action_id, state)
  local st = deep_validate(state, ctx)
  if action_id == "repair_buttons" then
    st.buttons = default_state().buttons
  elseif action_id == "factory_defaults" then
    st = default_state()
  else
    error("Unknown maintenance action: " .. tostring(action_id))
  end

  local RESERVED_DEFAULTS = {
    [0x000E] = { 0x00, 0x00 },
    [0x0010] = { 0x00, 0x00, 0x00 },
    [0x0014] = { 0x08 },
    [0x001F] = { 0x00 },
    [0x0032] = { 0xFF },
    [0x0033] = { 0x3F },
    [0x0034] = { 0x00, 0x00, 0x00, 0x00 },
    [0x0038] = { 0x00, 0x00 },
    [0x003A] = { 0x0B },
    [0x003B] = { 0x00, 0x00, 0x00 },
  }

  local live = read_eeprom_all(ctx)
  local healed = {}
  for k, v in pairs(live) do healed[k] = v end

  local fixed = 0
  for _, addr in ipairs(ordered_addrs(RESERVED_DEFAULTS)) do
    local target = RESERVED_DEFAULTS[addr]
    for i = 1, #target do
      if healed[addr + i - 1] ~= target[i] then
        fixed = fixed + 1
      end
      healed[addr + i - 1] = target[i]
    end
  end

  -- Merge both reserved repairs and target state into 8-byte aligned blocks against original live EEPROM
  local writes = plan_block_writes(healed, st)
  for _, blk_addr in ipairs(PROFILE_BLOCKS) do
    local dirty = false
    local blk = {}
    for i = 0, 7 do
      local v = writes[blk_addr] and writes[blk_addr][i + 1] or healed[blk_addr + i] or 0
      blk[i + 1] = v
      if (live[blk_addr + i] or 0) ~= v then dirty = true end
    end
    writes[blk_addr] = dirty and blk or nil
  end

  local wcount = commit_and_verify_blocks(ctx, writes)
  push_live_lighting(ctx, st)
  update_hw_snap_from_frags(build_desired_fragments(st))

  return {
    state = st,
    message = string.format("Restored %d reserved byte(s) across %d verified 8-byte block(s)", fixed, wcount),
  }
end

return M
