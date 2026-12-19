describe("tmux queries", function()
  local system = vim.fn.system
  local tmux_env = vim.env.TMUX

  after_each(function()
    vim.fn.system = system
    vim.env.TMUX = tmux_env
  end)

  it("stops before listing panes or windows when the session query fails", function()
    vim.env.TMUX = "test"
    local commands = {}
    vim.fn.system = function(args)
      table.insert(commands, args[2])
      return system({ "sh", "-c", "echo 'no current target' >&2; exit 1" })
    end
    local tmux = dofile("lua/image/utils/tmux.lua")
    assert.is_nil(tmux.get_pane_tty())
    assert.is_nil(tmux.get_window_id())
    assert.same({ "show", "display-message", "display-message" }, commands)
  end)
end)
