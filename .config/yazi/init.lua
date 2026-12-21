-- ~/.config/yazi/init.lua
require("relative-motions"):setup({ show_numbers = "relative", show_motion = true, enter_mode = "first" })
require("sshfs"):setup()
require("sduf"):setup()

function Status:length()
	local style = self:style()

	local text
	if self._tab.mode.is_select then
		local files = self._current.files
		local n = #files
		local count = 0
		if n > 0 then
			local cursor = math.min(self._current.cursor, n - 1)

			local left, l = 0, cursor
			while files[l + 1]:is_marked() == 1 do
				left = left + 1
				l = l - 1
				if l < 0 then
					l = n - 1
				end
				if l == cursor then
					break
				end
			end

			local right = 0
			if left < n then
				local r = cursor
				while true do
					r = r + 1
					if r >= n then
						r = 0
					end
					if r == cursor or files[r + 1]:is_marked() ~= 1 then
						break
					end
					right = right + 1
				end
			end
			count = left + right
		end
		text = tostring(count)
	else
		local h = self._current.hovered
		text = ya.readable_size(h and h.cha.len or 0)
	end

	return ui.Line({
		ui.Span(" " .. text .. " "):style(style.alt),
		ui.Span(th.status.sep_left.close):fg(style.alt:bg()),
	})
end

-- Task progress bar, styled the same as the sduf disk indicator:
-- filled part uses progress_normal, unfilled #45475A, with powerline caps.
local progress_style = {
	unfilled_bg = "#45475A",
	border_open = "",
	border_close = "",
}

function Progress:redraw()
	local summary = cx.tasks.summary
	if summary.total == 0 then
		return {}
	end

	local slot = self._area
	if slot.w < 3 then
		return {}
	end

	local total, success, failed = summary.total, summary.success, summary.failed
	local percent = summary.percent

	local label
	if percent then
		percent = math.floor(percent)
		label = string.format("%3d%%, %d left", percent, total - success)
	else
		percent = 0
		label = string.format("%d left", total - success)
	end

	local display = " " .. label .. " "
	local max_text = slot.w - 2
	if #display > max_text then
		display = display:sub(1, max_text)
	end
	local len = #display

	local normal, error = th.status.progress_normal, th.status.progress_error
	local filled_bg, filled_fg, unfilled_fg
	if failed == 0 then
		filled_bg = normal:bg() or "#1e1e2e"
		filled_fg = th.status.progress_label:fg() or "#000000"
		unfilled_fg = th.status.progress_label:fg() or "#000000"
	else
		filled_bg = error:bg() or "#f38ba8"
		filled_fg = error:fg() or "#1e1e2e"
		unfilled_fg = th.status.progress_label:fg() or "#000000"
	end
	local unfilled_bg = progress_style.unfilled_bg

	local split = math.floor((percent / 100) * len)

	local line = ui.Line({
		ui.Span(progress_style.border_open):fg((split > 0) and filled_bg or unfilled_bg),
		ui.Span(display:sub(1, split)):bg(filled_bg):fg(filled_fg):bold(),
		ui.Span(display:sub(split + 1)):bg(unfilled_bg):fg(unfilled_fg):bold(),
		ui.Span(progress_style.border_close):fg((split < len) and unfilled_bg or filled_bg),
	})

	return {
		ui.Clear(slot),
		line:area(ui.Rect({
			x = slot.x + slot.w - (len + 2),
			y = slot.y,
			w = len + 2,
			h = slot.h,
		})),
	}
end

-- Same sduf styling for the progress bar inside the task manager modal (w).
-- Task manager modal: keep the plain gauge, only recolor it like sduf.
function Tasks:progress_redraw(snap, y)
	local label, count, failed = self:progress(snap)
	if not label then
		return {
			ui.Line(self:status(snap)):fg("gray"):area(self._chunks[1]({ y = y, h = 1 })),
		}
	end

	local src = failed and th.status.progress_error or th.status.progress_normal
	local fill = src:bg() or "#1e1e2e"

	return {
		ui.Gauge()
			:area(self._chunks[1]({ y = y, h = 1 }))
			:percent(snap.percent)
			:label(ui.Span(label):style(th.status.progress_label))
			:gauge_style(ui.Style():fg(fill):bg(progress_style.unfilled_bg)),
		ui.Line(count):fg("gray"):area(self._chunks[2]({ y = y, h = 1 })):align(ui.Align.RIGHT),
	}
end
