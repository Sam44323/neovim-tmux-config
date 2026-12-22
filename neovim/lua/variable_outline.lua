local M = {}

local ns_id = vim.api.nvim_create_namespace "variable_outline"
local hl_group = "VariableOutlineHighlight"
local data_file = vim.fn.stdpath "data" .. "/variable_outlines.json"

-- In-memory map: notes[bufnr][extmark_id] = "info text"
local notes = {}
local info_win = nil

-- Set salmon background (#FA8072) and white foreground (#FFFFFF)
local function set_highlight()
  vim.api.nvim_set_hl(0, hl_group, {
    bg = "#FA8072",
    fg = "#FFFFFF",
    bold = true,
  })
end

-- UTF-8 safe byte length of character at 0-indexed column
local function char_byte_len(line, col0)
  if col0 >= #line then return 0 end
  local b = line:byte(col0 + 1)
  if not b then return 0 end
  if b < 0x80 then
    return 1
  elseif b < 0xE0 then
    return 2
  elseif b < 0xF0 then
    return 3
  else
    return 4
  end
end

-- Persistence helpers
local function read_all_saved()
  local f = io.open(data_file, "r")
  if not f then return {} end
  local content = f:read "*a"
  f:close()
  if not content or content == "" then return {} end
  local ok, decoded = pcall(vim.json.decode, content)
  return ok and type(decoded) == "table" and decoded or {}
end

local function save_buffer_outlines(bufnr)
  local path = vim.api.nvim_buf_get_name(bufnr)
  if path == "" then return end

  local all = read_all_saved()
  local marks = vim.api.nvim_buf_get_extmarks(bufnr, ns_id, 0, -1, { details = true })
  local buf_notes = notes[bufnr] or {}
  local serialized = {}

  for _, m in ipairs(marks) do
    local id, s_row, s_col, details = m[1], m[2], m[3], m[4]
    if buf_notes[id] then
      table.insert(serialized, {
        s_row = s_row,
        s_col = s_col,
        e_row = details.end_row or s_row,
        e_col = details.end_col or s_col,
        info = buf_notes[id],
      })
    end
  end

  if #serialized > 0 then
    all[path] = serialized
  else
    all[path] = nil
  end

  local f = io.open(data_file, "w")
  if f then
    f:write(vim.json.encode(all))
    f:close()
  end
end

local function load_buffer_outlines(bufnr)
  local path = vim.api.nvim_buf_get_name(bufnr)
  if path == "" then return end

  local all = read_all_saved()
  local entries = all[path]
  if not entries then return end

  vim.api.nvim_buf_clear_namespace(bufnr, ns_id, 0, -1)
  notes[bufnr] = {}

  local line_count = vim.api.nvim_buf_line_count(bufnr)
  for _, item in ipairs(entries) do
    if item.s_row < line_count and item.e_row < line_count then
      local s_line = vim.api.nvim_buf_get_lines(bufnr, item.s_row, item.s_row + 1, false)[1] or ""
      local e_line = vim.api.nvim_buf_get_lines(bufnr, item.e_row, item.e_row + 1, false)[1] or ""
      local s_col = math.min(item.s_col, #s_line)
      local e_col = math.min(item.e_col, #e_line)

      local id = vim.api.nvim_buf_set_extmark(bufnr, ns_id, item.s_row, s_col, {
        end_row = item.e_row,
        end_col = e_col,
        hl_group = hl_group,
        priority = 200,
      })
      notes[bufnr][id] = item.info
    end
  end
end

-- Locate an outlined variable under the cursor
local function find_outline_at_cursor(bufnr)
  local cursor = vim.api.nvim_win_get_cursor(0)
  local row, col = cursor[1] - 1, cursor[2]
  local marks = vim.api.nvim_buf_get_extmarks(bufnr, ns_id, 0, -1, { details = true })

  for _, m in ipairs(marks) do
    local id, s_row, s_col, details = m[1], m[2], m[3], m[4]
    local e_row = details.end_row or s_row
    local e_col = details.end_col or s_col

    local in_range = false
    if row >= s_row and row <= e_row then
      if s_row == e_row and s_col == e_col then
        in_range = (col == s_col)
      elseif row == s_row and row == e_row then
        in_range = (col >= s_col and col < e_col)
      elseif row == s_row then
        in_range = (col >= s_col)
      elseif row == e_row then
        in_range = (col < e_col)
      else
        in_range = true
      end
    end

    if in_range then
      return {
        id = id,
        s_row = s_row,
        s_col = s_col,
        e_row = e_row,
        e_col = e_col,
        info = notes[bufnr] and notes[bufnr][id] or "",
      }
    end
  end
  return nil
end

-- Floating dialogue box for adding / editing variable info
local function open_input_dialog(title, initial_text, on_submit)
  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].filetype = "markdown"

  local initial_lines = initial_text and vim.split(initial_text, "\n", { plain = true }) or { "" }
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, initial_lines)

  local width = math.min(64, math.floor(vim.o.columns * 0.7))
  local height = 6
  local win = vim.api.nvim_open_win(buf, true, {
    relative = "editor",
    width = width,
    height = height,
    row = math.floor((vim.o.lines - height) / 2) - 1,
    col = math.floor((vim.o.columns - width) / 2),
    style = "minimal",
    border = "rounded",
    title = " " .. title .. " ",
    title_pos = "center",
    footer = " <C-s>: Save | <Esc>/q (Normal): Cancel ",
    footer_pos = "center",
  })

  vim.wo[win].wrap = true
  vim.cmd "startinsert!"

  local function close_dialog()
    vim.cmd "stopinsert"
    if vim.api.nvim_win_is_valid(win) then vim.api.nvim_win_close(win, true) end
  end

  local function submit()
    local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
    local text = vim.trim(table.concat(lines, "\n"))
    close_dialog()
    on_submit(text)
  end

  local opts = { buffer = buf, silent = true, nowait = true }
  vim.keymap.set({ "i", "n" }, "<C-s>", submit, opts)
  vim.keymap.set("n", "<CR>", submit, opts)
  vim.keymap.set("n", "q", close_dialog, opts)
  vim.keymap.set("n", "<Esc>", close_dialog, opts)
end

-- vha: Add variable outline on visual selection
function M.add()
  local bufnr = vim.api.nvim_get_current_buf()
  local mode = vim.fn.mode()
  local p1 = vim.fn.getpos "v"
  local p2 = vim.fn.getpos "."

  -- Exit visual mode cleanly before opening dialog
  vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<Esc>", true, false, true), "nx", false)

  local s_row, s_col = p1[2] - 1, p1[3] - 1
  local e_row, e_col = p2[2] - 1, p2[3] - 1

  -- Normalize order when selecting backwards
  if s_row > e_row or (s_row == e_row and s_col > e_col) then
    s_row, e_row = e_row, s_row
    s_col, e_col = e_col, s_col
  end

  local end_line = vim.api.nvim_buf_get_lines(bufnr, e_row, e_row + 1, false)[1] or ""
  if mode == "V" then
    s_col = 0
    e_col = #end_line
  else
    e_col = math.min(e_col + char_byte_len(end_line, e_col), #end_line)
  end

  open_input_dialog("Add Variable Outline", "", function(text)
    if text == "" then
      vim.notify("Variable outline cancelled (empty note).", vim.log.levels.INFO)
      return
    end

    notes[bufnr] = notes[bufnr] or {}
    local id = vim.api.nvim_buf_set_extmark(bufnr, ns_id, s_row, s_col, {
      end_row = e_row,
      end_col = e_col,
      hl_group = hl_group,
      priority = 200,
    })
    notes[bufnr][id] = text
    save_buffer_outlines(bufnr)
  end)
end

-- vhe: Edit existing variable outline under cursor
function M.edit()
  local bufnr = vim.api.nvim_get_current_buf()
  local outline = find_outline_at_cursor(bufnr)
  if not outline then
    vim.notify("No variable outline under cursor.", vim.log.levels.WARN)
    return
  end

  open_input_dialog("Edit Variable Outline", outline.info, function(text)
    if text == "" then
      vim.notify("Empty note ignored. Use 'vhd' to delete.", vim.log.levels.WARN)
      return
    end
    notes[bufnr][outline.id] = text
    save_buffer_outlines(bufnr)
  end)
end

-- vhd: Delete outlined variable under cursor
function M.delete()
  local bufnr = vim.api.nvim_get_current_buf()
  local outline = find_outline_at_cursor(bufnr)
  if not outline then
    vim.notify("No variable outline under cursor.", vim.log.levels.WARN)
    return
  end

  vim.api.nvim_buf_del_extmark(bufnr, ns_id, outline.id)
  if notes[bufnr] then notes[bufnr][outline.id] = nil end
  save_buffer_outlines(bufnr)
  vim.notify("Variable outline deleted.", vim.log.levels.INFO)
end

-- vhi: Show popup with variable outline info
function M.info()
  -- Pressing vhi while popup is open focuses it for scrolling/copying
  if info_win and vim.api.nvim_win_is_valid(info_win) then
    vim.api.nvim_set_current_win(info_win)
    return
  end

  local bufnr = vim.api.nvim_get_current_buf()
  local outline = find_outline_at_cursor(bufnr)
  if not outline then
    vim.notify("No variable outline under cursor.", vim.log.levels.INFO)
    return
  end

  local lines = vim.split(outline.info, "\n", { plain = true })
  local max_width = 24
  for _, l in ipairs(lines) do
    max_width = math.max(max_width, vim.fn.strdisplaywidth(l) + 2)
  end
  local width = math.min(max_width, 60)
  local height = math.min(#lines, 15)

  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].filetype = "markdown"
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false

  info_win = vim.api.nvim_open_win(buf, false, {
    relative = "cursor",
    row = 1,
    col = 0,
    width = width,
    height = height,
    style = "minimal",
    border = "rounded",
    title = " Variable Info ",
    title_pos = "center",
  })
  vim.wo[info_win].wrap = true

  local function close_info()
    if info_win and vim.api.nvim_win_is_valid(info_win) then vim.api.nvim_win_close(info_win, true) end
    info_win = nil
  end

  vim.keymap.set("n", "q", close_info, { buffer = buf, silent = true })
  vim.keymap.set("n", "<Esc>", close_info, { buffer = buf, silent = true })

  vim.api.nvim_create_autocmd({ "CursorMoved", "CursorMovedI", "BufLeave", "InsertEnter" }, {
    buffer = bufnr,
    once = true,
    callback = close_info,
  })
end

function M.setup()
  set_highlight()

  local group = vim.api.nvim_create_augroup("VariableOutlineGroup", { clear = true })
  vim.api.nvim_create_autocmd("ColorScheme", {
    group = group,
    callback = set_highlight,
  })
  vim.api.nvim_create_autocmd("BufReadPost", {
    group = group,
    callback = function(args) load_buffer_outlines(args.buf) end,
  })
  vim.api.nvim_create_autocmd("BufWritePost", {
    group = group,
    callback = function(args) save_buffer_outlines(args.buf) end,
  })

  -- Keymaps
  vim.keymap.set("x", "vha", M.add, { silent = true, desc = "Variable Outline: Add" })
  vim.keymap.set("n", "vhe", M.edit, { silent = true, desc = "Variable Outline: Edit" })
  vim.keymap.set("n", "vhd", M.delete, { silent = true, desc = "Variable Outline: Delete" })
  vim.keymap.set("n", "vhi", M.info, { silent = true, desc = "Variable Outline: Info" })
end

return M
