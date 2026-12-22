-- Needs Neovim 0.12+ and OpenCode 2+
return {
  {
    "nickjvandyke/opencode.nvim",
    -- Remember the directory nvim was launched from (the project root).
    init = function() vim.g.opencode_root = vim.fn.getcwd() end,
    config = function()
      local function root() return vim.g.opencode_root or vim.fn.getcwd() end

      -- The plugin matches sessions by Neovim's cwd, so keep it equal to the
      -- directory OpenCode runs in, even if AstroNvim's rooter/autochdir moved it.
      local function pin_cwd()
        if vim.fn.getcwd() ~= root() then vim.cmd("lcd " .. vim.fn.fnameescape(root())) end
      end

      local oc_tab, prev_tab
      local function oc_tab_valid() return oc_tab and vim.api.nvim_tabpage_is_valid(oc_tab) end

      -- Open (or jump to) a tab running `opencode` in the project root.
      local function open_tab()
        if oc_tab_valid() then
          vim.api.nvim_set_current_tabpage(oc_tab)
          vim.cmd.startinsert()
          return
        end

        vim.cmd.tabnew()
        vim.cmd("tcd " .. vim.fn.fnameescape(root()))
        oc_tab = vim.api.nvim_get_current_tabpage()

        local job_opts = {
          cwd = root(),
          on_exit = function()
            vim.schedule(function()
              if oc_tab_valid() and #vim.api.nvim_list_tabpages() > 1 then
                vim.cmd("tabclose " .. vim.api.nvim_tabpage_get_number(oc_tab))
              end
              oc_tab = nil
            end)
          end,
        }
        job_opts.term = true
        vim.fn.jobstart({ "opencode" }, job_opts)
        vim.cmd.startinsert()
      end

      -- Switch between the OpenCode tab and the tab you came from.
      local function toggle_tab()
        local cur = vim.api.nvim_get_current_tabpage()
        if oc_tab_valid() and cur == oc_tab then
          if prev_tab and vim.api.nvim_tabpage_is_valid(prev_tab) then
            vim.api.nvim_set_current_tabpage(prev_tab)
          else
            vim.cmd.tabprevious()
          end
        else
          prev_tab = cur
          open_tab()
        end
      end

      vim.o.autoread = true

      -- Add the current line, the selection, or the whole file to OpenCode's prompt.
      local function mention(whole_file)
        local path = vim.api.nvim_buf_get_name(0)
        if path == "" or vim.bo.buftype ~= "" then
          vim.notify("Current buffer is not a file.", vim.log.levels.ERROR, { title = "opencode" })
          return
        end

        local from, to
        if not whole_file then
          from, to = vim.fn.line "v", vim.fn.line "."
        end
        if vim.fn.mode() ~= "n" then vim.api.nvim_feedkeys(vim.keycode "<Esc>", "n", false) end

        pin_cwd()
        require("opencode").mention(path, from, to)
      end

      vim.keymap.set({ "n", "x" }, "<leader>oa", function() mention(false) end, { desc = "Mention lines in opencode" })
      vim.keymap.set("n", "<leader>og", function() mention(true) end, { desc = "Mention file in opencode" })
      vim.keymap.set("n", "<leader>ot", toggle_tab, { desc = "Toggle opencode tab" })
      vim.keymap.set({ "n", "t" }, "<C-;>", toggle_tab, { desc = "Toggle opencode tab" })
    end,
  },
}
