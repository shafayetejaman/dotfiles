-- User binding overrides (replaces ~/.config/hypr/bindings.conf)
-- Use o.rebind to replace defaults; hl.unbind only for removals

----------------------------------------------------------------------
-- Application bindings
----------------------------------------------------------------------

-- File manager
o.rebind("SUPER + SHIFT + F", "File manager", "uwsm-app -- nautilus --new-window ~/Downloads")
o.rebind(
	"SUPER + ALT + SHIFT + F",
	"File manager (cwd)",
	'uwsm-app -- nautilus --new-window "$(omarchy-cmd-terminal-cwd)"'
)

-- Browser
o.rebind("SUPER + SHIFT + B", "Browser", "omarchy-launch-browser")
o.rebind("SUPER + SHIFT + ALT + B", "Browser (private)", "omarchy-launch-browser --private")

-- Editor
o.rebind("SUPER + SHIFT + N", "Editor", "omarchy-launch-tui ~/dotfiles/.local/bin/launch-nvim-tmux")

-- Docker
o.rebind("SUPER + SHIFT + ALT + D", "Docker", "omarchy-launch-tui lazydocker")

-- Obsidian
o.bind(
	"SUPER + SHIFT + O",
	"Obsidian",
	'omarchy-launch-or-focus ^obsidian$ "uwsm-app -- obsidian -disable-gpu --enable-wayland-ime"'
)

-- YouTubeDownloader
o.rebind("SUPER + SHIFT + Y", "YouTubeDownloader", "omarchy-launch-tui --app-id=TUI.wideFloat yt-server")
o.rebind(
	"SUPER + SHIFT + ALT + Y",
	"YouTubeDownloader playlist",
	"omarchy-launch-tui --app-id=TUI.wideFloat yt-server --playlist=true"
)
----------------------------------------------------------------------
-- Web apps
----------------------------------------------------------------------

o.rebind("SUPER + SHIFT + A", "Chatbot Select", "omarchy-launch-tui --app-id=TUI.float omarchy-chatbot-select")
o.rebind("SUPER + SHIFT + ALT + A", "Grok", "omarchy-launch-webapp 'https://grok.com'")
o.rebind(
	"SUPER + SHIFT + C",
	"Calendar",
	"omarchy-launch-webapp 'https://calendar.google.com/calendar/u/0/r/month?trp=false'"
)
o.bind("SUPER + SHIFT + M", "Manual", "omarchy-launch-webapp 'https://quickref.me'")
o.rebind("SUPER + SHIFT + W", "Draw", "omarchy-launch-webapp 'https://excalidraw.com'")
o.bind("SUPER + SHIFT + H", "Healp", "omarchy-launch-webapp 'https://quickref.me'")
o.rebind("SUPER + SHIFT + E", "Email", "omarchy-launch-webapp 'https://mail.google.com/mail/u/0/##inbox'")
o.rebind(
	"SUPER + SHIFT + ALT + E",
	"Email Compose",
	"omarchy-launch-webapp 'https://mail.google.com/mail/u/0/?view=cm&fs=1&to=recipient@gmail.com'"
)

o.bind("SUPER + SHIFT + PERIOD", "Gmailer", "omarchy-shell shell toggle shafayet.gmailer '{}'")
o.bind(
	"SUPER + SHIFT + L",
	"Translate",
	"omarchy-launch-webapp 'https://translate.google.com/?sl=en&tl=bn&op=translate'"
)
o.rebind("SUPER + SHIFT + G", "Messenger", "omarchy-launch-or-focus-webapp Messenger 'https://www.messenger.com'")
o.rebind(
	"SUPER + SHIFT + D",
	"Drive",
	"omarchy-launch-or-focus-webapp Drive 'https://drive.google.com/drive/u/0/folders/1nn_k1ZBLLXDLhmLtej2msOI1tjPMGnIO'"
)

----------------------------------------------------------------------
-- Utilities
----------------------------------------------------------------------

o.rebind("SUPER + Y", "Yazi File Manager", "omarchy-launch-tui --app-id=TUI.wideFloat yazi ~/Downloads")

-- Apps list (replaces the stock dock app grid on SUPER+ALT+SPACE)
o.rebind("SUPER + ALT + SPACE", "Apps", { menu = "apps" })

-- Clipboard: remove default SUPER+CTRL+V, bind to SUPER+E
hl.unbind("SUPER + CTRL + V")
o.bind("SUPER + E", "Clipboard", "omarchy-shell shell toggle omarchy.clipboard")

-- Proton VPN
o.bind("SUPER + CTRL + V", "Proton VPN panel", "omarchy-shell shell toggle io.github.bramvera.proton-vpn")
o.bind(
	"SUPER + CTRL + ALT + V",
	"Proton VPN toggle connect",
	[[bash -c 's=$(omarchy-shell io.github.bramvera.proton-vpn status); if [ "$s" = "Connected" ]; then omarchy-shell io.github.bramvera.proton-vpn disconnect; else omarchy-shell io.github.bramvera.proton-vpn up; fi']]
)

-- Move window to scratchpad (override default)
hl.unbind("SUPER + ALT + S")
o.rebind("SUPER + SHIFT + S", "Move window to scratchpad", function()
	hl.dispatch(hl.dsp.window.move({ workspace = "special:scratchpad", follow = false }))
end)

----------------------------------------------------------------------
-- Toggles
----------------------------------------------------------------------

o.rebind("SUPER + CTRL + N", "Night light toggle", function()
	local handle = io.popen("pgrep hyprsunset")
	local result = handle:read("*a")
	handle:close()

	if result and result ~= "" then
		hl.exec_cmd("pkill hyprsunset")
		hl.exec_cmd("omarchy osd -i '' -m 'Night Light Disabled'")
	else
		hl.exec_cmd("hyprsunset -t 2000")
		hl.exec_cmd("omarchy osd -i '' -m 'Night Light Enabled'")
	end
end)

o.rebind("SUPER + CTRL + I", "Lock screen on idle toggle", function()
	hl.exec_cmd("omarchy-toggle-idle")
	hl.exec_cmd("omarchy osd -i '' -m 'Toggle Idle Lock'")
end)

o.rebind("SUPER + L", "Toggle workspace layout", function()
	hl.exec_cmd("$HOME/.local/bin/hyprland-workspace-layout-toggle")
end)

----------------------------------------------------------------------
-- Workspace navigation
----------------------------------------------------------------------

-- Override default SUPER+TAB (was: next workspace, now: previous)
o.rebind("SUPER + TAB", "Switch to previous workspace", function()
	hl.dispatch(hl.dsp.focus({ workspace = "previous" }))
end)

-- Unbind mouse bindings
hl.unbind("SUPER + mouse_up")
hl.unbind("SUPER + mouse_down")

----------------------------------------------------------------------
-- Universal shortcuts
----------------------------------------------------------------------

-- Select all: Ghostty uses ALT+A, others CTRL+A
o.rebind("SUPER + A", "Universal select all", function()
	local w = hl.get_active_window()
	local cls = w and w.class or ""
	if cls:find("ghostty") then
		hl.dispatch(hl.dsp.send_shortcut({ mods = "ALT", key = "A" }))
	else
		hl.dispatch(hl.dsp.send_shortcut({ mods = "CTRL", key = "A" }))
	end
end)

-- Delete last word: Ghostty uses CTRL+DELETE, others CTRL+BACKSPACE
o.rebind("CTRL + BACKSPACE", "Universal delete last word", function()
	local w = hl.get_active_window()
	local cls = w and w.class or ""
	if cls:find("ghostty") then
		hl.dispatch(hl.dsp.send_shortcut({ mods = "CTRL", key = "Delete" }))
	else
		hl.dispatch(hl.dsp.send_shortcut({ mods = "CTRL", key = "BackSpace" }))
	end
end)

o.bind("SUPER + 1", "Open AI on workspace 1 if empty", function()
	local ws1 = hl.get_workspace(1)

	if ws1 == nil or ws1.windows == 0 then
		hl.exec_cmd("omarchy-launch-tui --app-id=TUI.float omarchy-chatbot-select", { workspace = "1 silent" })
	end
end)
----------------------------------------------------------------------
-- Misc overrides
----------------------------------------------------------------------

-- Rename files (F2)
o.bind("SUPER + R", "Rename Files", function()
	hl.dispatch(hl.dsp.send_shortcut({ mods = "", key = "F2" }))
end)

-- Mouse shortcuts
o.bind("SHIFT + mouse:273", "Send Backspace", function()
	hl.dispatch(hl.dsp.send_shortcut({ mods = "", key = "BackSpace" }))
end)
o.bind("CTRL + mouse:273", "Send Delete", function()
	hl.dispatch(hl.dsp.send_shortcut({ mods = "", key = "Delete" }))
end)

-- Fuzzy file finder with preview
o.rebind("SUPER + PERIOD", "File Finder", "omarchy-shell shell toggle shafayet.finder")

o.bind("SUPER + SHIFT + COMMA", "", "omarchy-shell shavanced.notification-center markRead")
o.rebind("SUPER + CTRL + COMMA", "Notification Center", { panel = "shafayet.notifications" })
hl.unbind("SUPER + SHIFT + ALT + COMMA")

-- Move active window to previous/next workspace (including empty ones)
o.rebind(
	"SUPER + ALT + Left",
	"Move window to previous workspace",
	hl.dsp.window.move({ workspace = "-1", follow = true })
)
o.rebind(
	"SUPER + ALT + Right",
	"Move window to next workspace",
	hl.dsp.window.move({ workspace = "+1", follow = true })
)
