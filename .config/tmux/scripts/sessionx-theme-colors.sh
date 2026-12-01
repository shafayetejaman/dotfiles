#!/usr/bin/env bash
# Keep tmux-sessionx's fzf popup on the current Omarchy theme.
# Called from tmux.conf on startup and from the theme-set hook.

set -u

COLORS_TOML="$HOME/.local/state/omarchy/current/theme/colors.toml"
[[ -f $COLORS_TOML ]] || exit 0

declare -A C=()
while IFS=$'\t' read -r key value; do
  [[ -n $key && -n $value ]] && C[$key]=$value
done < <(omarchy-theme-color --file "$COLORS_TOML" --all 2>/dev/null)

(( ${#C[@]} )) || exit 0

# Prefer the values Omarchy already synced into tmux; fall back to colors.toml.
tmux_env() {
  local line
  line=$(tmux show-environment -g "$1" 2>/dev/null) || return 0
  [[ $line == *=* ]] || return 0
  printf '%s' "${line#*=}"
}

fg="${C[foreground]:-${C[fg]:-#ffffff}}"
bg="${C[background]:-${C[bg]:-#000000}}"
accent="${C[accent]:-${C[blue]:-#89b4fa}}"
fg_current="${C[bright_foreground]:-$fg}"
bg_current=$(tmux_env GUM_FILTER_SELECTED_BACKGROUND)
[[ -n $bg_current ]] || bg_current="${C[color8]:-$bg}"
muted="${C[muted]:-${C[color8]:-$fg}}"
pointer="${C[color1]:-${C[bright_red]:-$accent}}"
marker="${C[color2]:-${C[bright_green]:-$accent}}"

# fzf role:theme-token mapping. `--color` is passed as two argv entries, just
# like sessionx's own default, so the plugin's eval keeps it intact.
spec="fg:$fg,bg:$bg,fg+:$fg_current,bg+:$bg_current"
spec+=",hl:$accent,hl+:$accent,pointer:$pointer,marker:$marker"
spec+=",spinner:$accent,prompt:$accent,query:$fg_current,header:$fg"
spec+=",info:$muted,border:$accent,list-border:$muted,scrollbar:$muted,label:$fg_current"
spec+=",preview-bg:$bg,gutter:$bg,selected-bg:$bg_current"

# fzf-tmux creates the popup before fzf paints its own palette. Match tmux's
# popup surface to the theme so there is no default-colour flash on open.
tmux set-option -g popup-style "bg=$bg,fg=$fg" 2>/dev/null || true
tmux set-option -g popup-border-style "bg=$bg,fg=$accent" 2>/dev/null || true

tmux set-option -g @sessionx-additional-options "--color $spec" 2>/dev/null || true

# sessionx.sh reads this prebuilt argv; refresh it too so theme changes apply
# without re-sourcing the plugin.
fzf_opts=(--color "$spec")
built=$(declare -p fzf_opts)
tmux set-option -g @sessionx-_built-fzf-opts "$built" 2>/dev/null || true
