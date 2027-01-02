describe("editor_only_render_when_focused", function()
  local originals

  local unload = function()
    for name in pairs(package.loaded) do
      if name == "image" or name:match("^image/") then package.loaded[name] = nil end
    end
  end

  before_each(function()
    unload()
    originals = { schedule = vim.schedule, schedule_wrap = vim.schedule_wrap }
    vim.schedule = function(callback)
      callback()
    end
    vim.schedule_wrap = function(callback)
      return callback
    end
  end)

  after_each(function()
    vim.schedule = originals.schedule
    vim.schedule_wrap = originals.schedule_wrap
    unload()
  end)

  it("holds renders back while unfocused and replays them on focus", function()
    local image = require("image")
    local renderer = require("image/renderer")
    local disabled = {}
    for _, name in ipairs({ "markdown", "asciidoc", "typst", "neorg", "syslang", "html", "css", "org" }) do
      disabled[name] = { enabled = false }
    end
    image.setup({
      backend = "kitty",
      processor = "magick_cli",
      integrations = disabled,
      editor_only_render_when_focused = true,
    })

    local rendered = {}
    local original_render = renderer.render
    renderer.render = function(img)
      table.insert(rendered, img.id)
      return false
    end

    local path = vim.fn.fnamemodify("tests/test_data/100x100.png", ":p")
    local shown = image.from_file(path, { id = "shown" })
    local removed = image.from_file(path, { id = "removed" })

    vim.api.nvim_exec_autocmds("FocusLost", {})
    shown:render()
    removed:render()
    removed:clear()
    assert.are.same({}, rendered)

    vim.api.nvim_exec_autocmds("FocusGained", {})
    assert.are.same({ "shown" }, rendered)

    renderer.render = original_render
  end)
end)
