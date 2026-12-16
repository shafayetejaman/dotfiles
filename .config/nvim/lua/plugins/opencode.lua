return {
    "nickjvandyke/opencode.nvim",
    branch = "main", -- Required for OpenCode v2 (version = "*" only supports OpenCode v1)
    event = "VeryLazy",

    config = function()
        ---@type opencode.Opts
        vim.g.opencode_opts = {
            -- Your configuration, if any; goto definition on the type for details
        }

        -- `vim.g` cannot hold a table with mixed integer/string keys, so patch the
        -- resolved config directly. snacks.input defaults `<CR>` to
        -- `{ "cmp_accept", "confirm" }`; when a completion popup is visible the first
        -- Enter accepts the completion instead of submitting the prompt.
        local Config = require("opencode.config")
        Config.opts.ask.snacks.win.keys.i_cr = {
            "<cr>",
            "confirm",
            mode = { "i", "n" },
            expr = true,
            desc = "submit",
        }

        -- OpenCode v2 has no API to drive an attached TUI. Route the rendered
        -- prompt into the OpenCode TUI pane whose cwd matches Neovim's cwd, so
        -- the request lands in the TUI you are looking at instead of a session
        -- in some other directory. Never create a session here.
        local function find_tui_pane(cwd)
            if vim.fn.executable("tmux") ~= 1 or vim.fn.empty(vim.env.TMUX) == 1 then
                return nil
            end

            local panes = vim.fn.systemlist({
                "tmux",
                "list-panes",
                "-a",
                "-F",
                "#{pane_id}|#{pane_pid}|#{pane_current_command}|#{pane_current_path}",
            })

            for _, line in ipairs(panes) do
                local parts = vim.split(line, "|", { plain = true })
                local id, cmd, path = parts[1], parts[3], parts[4]
                if id and cmd and path == cwd and cmd:lower():find("opencode", 1, true) then
                    return id
                end
            end

            return nil
        end

        local function send_to_tui(pane, text)
            local buffer = "opencode-nvim-" .. vim.fn.getpid()
            vim.fn.system({ "tmux", "load-buffer", "-b", buffer, "-" }, text)
            vim.fn.system({ "tmux", "paste-buffer", "-b", buffer, "-t", pane })
            vim.fn.system({ "tmux", "send-keys", "-t", pane, "Enter" })
            vim.fn.system({ "tmux", "delete-buffer", "-b", buffer })
        end

        local ApiPrompt = require("opencode.api.prompt")
        function ApiPrompt.prompt(prompt, context)
            local Promise = require("opencode.promise")
            local cwd = vim.fn.getcwd()
            return (
                prompt:match("%.%.%.$") and require("opencode.ui.ask").ask(prompt:gsub("%.%.%.$", ""), context)
                or Promise.resolve(prompt)
            ):next(function(_prompt)
                local plaintext = context:render(_prompt).output:plaintext()
                local pane = find_tui_pane(cwd)
                if not pane then
                    return Promise.reject("No OpenCode TUI found for `" .. cwd .. "`.")
                end

                send_to_tui(pane, plaintext)
                context:clear()
            end):catch(function(err)
                context:resume()
                return Promise.reject(err)
            end)
        end

        -- Refactored keymaps using <leader>a
        vim.keymap.set({ "n", "x" }, "<leader>ai", function()
            require("opencode").ask("@this: ")
        end, { desc = "Ask OpenCode…" })

        vim.keymap.set({ "n", "x" }, "<leader>as", function()
            require("opencode").select()
        end, { desc = "Select OpenCode prompt/action…" })

        vim.keymap.set({ "n", "x" }, "<leader>ao", function()
            return require("opencode").operator("@this ")
        end, { desc = "Append range to OpenCode", expr = true })

        vim.keymap.set({ "n" }, "<leader>aa", function()
            return require("opencode").operator("@this ") .. "_"
        end, { desc = "Append line to OpenCode", expr = true })

        vim.keymap.set({ "n" }, "<leader>au", function()
            require("opencode").command("session.half.page.up")
        end, { desc = "Scroll OpenCode up" })

        vim.keymap.set({ "n" }, "<leader>ad", function()
            require("opencode").command("session.half.page.down")
        end, { desc = "Scroll OpenCode down" })

    end,
}
