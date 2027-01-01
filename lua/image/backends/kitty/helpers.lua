local codes = require("image/backends/kitty/codes")
local log = require("image/utils/logger").within("backend.kitty")
local utils = require("image/utils")

local uv = vim.uv
-- Allow for loop to be used on older versions
if not uv then uv = vim.loop end

local stdout = vim.loop.new_tty(1, false)
if not stdout then error("failed to open stdout") end

local is_SSH = (vim.env.SSH_CLIENT ~= nil) or (vim.env.SSH_TTY ~= nil)

-- https://github.com/edluffy/hologram.nvim/blob/main/lua/hologram/terminal.lua#L77
local DEFAULT_DIRECT_CHUNK_SIZE = 4096

local get_chunk_size = function(chunk_size)
  return type(chunk_size) == "number" and chunk_size > 0 and chunk_size or DEFAULT_DIRECT_CHUNK_SIZE
end

local get_chunked = function(str, chunk_size)
  chunk_size = get_chunk_size(chunk_size)
  local chunks = {}
  for i = 1, #str, chunk_size do
    local chunk = str:sub(i, i + chunk_size - 1):gsub("%s", "")
    table.insert(chunks, chunk)
  end
  return chunks
end

---@param data string
---@param tty? string
---@param escape? boolean
local write = function(data, tty, escape)
  if data == "" then return end

  local payload = data
  if escape and utils.tmux.is_tmux then payload = utils.tmux.escape(data) end
  log.debug("write", { payload_len = #payload, tty = tty })
  if tty then
    local handle = io.open(tty, "w")
    if not handle then error("failed to open tty") end
    local ok, err = pcall(function()
      handle:write(payload)
    end)
    local close_ok, close_err = pcall(function()
      handle:close()
    end)
    if not ok then error(err) end
    if not close_ok then error(close_err) end
  else
    -- vim.fn.chansend(vim.v.stderr, payload)
    stdout:write(payload)
  end
end

local build_control_payload = function(config)
  if config.transmit_medium ~= nil and config.transmit_medium ~= codes.control.transmit_medium.direct then
    error("unsupported kitty transmit medium: " .. tostring(config.transmit_medium))
  end

  local control_payload = ""

  for k, v in pairs(config) do
    if v ~= nil then
      local key = codes.control.keys[k]
      if key then
        -- kitty graphics control values are integers; drop fractional Lua number parts before writing.
        if type(v) == "number" then v = string.format("%d", v) end
        control_payload = control_payload .. key .. "=" .. v .. ","
      end
    end
  end

  return control_payload:sub(0, -2)
end

local graphics_control_sequence = function(config)
  return "\x1b_G" .. build_control_payload(config) .. "\x1b\\"
end

local move_cursor = function(x, y, save)
  if is_SSH and utils.tmux.is_tmux then
    -- When tmux is running over ssh, set-cursor sometimes doesn't actually get sent
    -- I don't know why this fixes the issue...
    utils.tmux.get_cursor_x()
    utils.tmux.get_cursor_y()
  end
  if save then write("\x1b[s") end
  write("\x1b[" .. y .. ";" .. x .. "H")
  uv.sleep(1)
end

local restore_cursor = function()
  write("\x1b[u")
end

local update_sync_start = function()
  write("\x1b[?2026h")
end

local update_sync_end = function()
  write("\x1b[?2026l")
end

---@param config KittyControlConfig
---@param data? string
---@param direct_chunk_size? number
-- https://github.com/edluffy/hologram.nvim/blob/main/lua/hologram/terminal.lua#L52
local write_graphics = function(config, data, direct_chunk_size)
  log.debug("write_graphics", { config = config, has_data = data ~= nil })

  local control_payload = build_control_payload(config)

  if data then
    if not config.transmit_medium then
      local direct_param = codes.control.keys.transmit_medium .. "=" .. codes.control.transmit_medium.direct
      control_payload = control_payload == "" and direct_param or (control_payload .. "," .. direct_param)
    end
    local file, open_err = io.open(data, "rb")
    if not file then error(open_err or ("failed to open file: " .. tostring(data))) end
    local ok, result = pcall(function()
      return file:read("*all")
    end)
    local close_ok, close_err = pcall(function()
      file:close()
    end)
    if not ok then error(result) end
    if not close_ok then error(close_err) end
    data = vim.base64.encode(result):gsub("%-", "/")
    local chunks = get_chunked(data, direct_chunk_size)
    local m = #chunks > 1 and 1 or 0
    control_payload = control_payload .. ",m=" .. m
    for i = 1, #chunks do
      write("\x1b_G" .. control_payload .. ";" .. chunks[i] .. "\x1b\\", config.tty, true)
      if i == #chunks - 1 then
        control_payload = "m=0"
      else
        control_payload = "m=1"
      end
      uv.sleep(1)
    end
  else
    log.debug("control payload", { payload = control_payload })
    write("\x1b_G" .. control_payload .. "\x1b\\", config.tty, true)
  end
end

local write_graphics_at = function(config, x, y)
  if utils.tmux.is_tmux then
    local pane_position = utils.tmux.get_pane_position()
    x = x + pane_position.left
    y = y + pane_position.top
  end

  local sequence = "\x1b[?2026h\x1b[s\x1b["
    .. y
    .. ";"
    .. x
    .. "H"
    .. graphics_control_sequence(config)
    .. "\x1b[u\x1b[?2026l"
  write(sequence, nil, true)
end

local write_placeholder = function(image_id, x, y, width, height)
  local foreground = "\x1b[38;5;" .. image_id .. "m"
  local restore = "\x1b[39m"

  write(foreground)
  for i = 0, height - 1 do
    move_cursor(x, y + i + 1)
    for j = 0, width - 1 do
      write(codes.placeholder .. codes.diacritics[i + 1] .. codes.diacritics[j + 1])
    end
  end
  write(restore)
end

return {
  move_cursor = move_cursor,
  restore_cursor = restore_cursor,
  write = write,
  write_graphics = write_graphics,
  write_graphics_at = write_graphics_at,
  write_placeholder = write_placeholder,
  update_sync_start = update_sync_start,
  update_sync_end = update_sync_end,
}
