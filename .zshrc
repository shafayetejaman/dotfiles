
# ~/.zshrc - Full Ghostty/Omerchy + minimal tmux setup

# ------------------------------------------
# Only run in interactive shells
[[ $- != *i* ]] && return

# Load shared shell configuration (aliases, functions, environment, tool init)
[[ -f /usr/share/omarchy-zsh/shell/all ]] && source /usr/share/omarchy-zsh/shell/all

# Add your own customizations below


if [[ "${widgets[zle-keymap-select]#user:}" == "starship_zle-keymap-select" || \
      "${widgets[zle-keymap-select]#user:}" == "starship_zle-keymap-select-wrapped" ]]; then
    zle -N zle-keymap-select "";
fi


# ------------------------------------------
# Exports
# export GDK_SCALE=1
# export GDK_DPI_SCALE=0.5
# export QT_AUTO_SCREEN_SCALE_FACTOR=1
# export QT_SCALE_FACTOR=1
# export QT_FONT_DPI=192
# export XCURSOR_SIZE=48
# export MOZ_ENABLE_WAYLAND=1
export EDITOR=nvim
export VISUAL=nvim
export PATH="$PATH:$HOME/Android/Sdk/platform-tools"

# ------------------------------------------
# Plugins
ZSH_AUTOSUGGEST_HIGHLIGHT_STYLE="fg=242"
source ~/.zsh/zsh-autosuggestions/zsh-autosuggestions.zsh
source ~/.zsh/fzf-suggestion/fzf-tab.plugin.zsh
source ~/.zsh/.zsh-syntax-highlighting/zsh-syntax-highlighting.zsh
eval $(thefuck --alias fk)
source /usr/share/zsh/plugins/zsh-vi-mode/zsh-vi-mode.plugin.zsh
fpath+=('/home/shafayet/.local/share/zsh/site-functions')
autoload -U compinit; compinit
eval "$(starship init zsh)"
eval "$(atuin init zsh)"
eval "$(zoxide init zsh)"
export PATH="$HOME/.config/composer/vendor/bin:$PATH"
export OPENTUI_NOTIFICATION_PROTOCOL=osc777

# ------------------------------------------
# Aliases
alias reload="source ~/.zshrc"
alias vi="nvim"
alias vim="nvim"
alias nano="nvim"
alias rm="trash-put"
alias py="python3.13"
alias python="python3.13"
alias cat="bat"
alias sudo='sudo '
alias ch='cht.sh'
alias grep="rg"
alias find="fd"
alias zed="zeditor"
alias python='python3'
alias t='tmux attach || tmux new -s Personal'
alias mkdir="mkdir -p"
alias lst="eza --tree --level 4 --all"
alias sail='sh $([ -f sail ] && echo sail || echo vendor/bin/sail)'

# ------------------------------------------
# Functions

function trash() {
    case "$1" in
        list)
            trash-list
            ;;
        restore)
            trash-restore
            ;;
        empty)
            trash-empty "${@:2}"
            ;;
        rm)
            trash-rm "${@:2}"
            ;;
        "")
            command trash --help
            ;;
        *)
            command trash "$@"
            ;;
    esac
}

function work() {
    local no_switch=0
    local OPTIND=1
    local opt

    # Parse short (-n) and long (--no-switch) flags
    while getopts "n-:" opt; do
        case "$opt" in
            n) no_switch=1 ;;
            -)
                case "${OPTARG}" in
                    no-switch) no_switch=1 ;;
                    *) echo "Invalid option: --${OPTARG}"; return 1 ;;
                esac
                ;;
            \?) return 1 ;;
        esac
    done
    shift $((OPTIND - 1))

    # Determine session name from remaining positional argument or PWD
    local session="$(echo "${1:-$(basename "$PWD")}" | tr '.' '_')"

    # Handle existing session
    if tmux has-session -t "$session" 2>/dev/null; then
        if [[ "$no_switch" -eq 1 ]]; then
            echo "✓ Session '$session' already exists."
            return 0
        fi
        echo "✓ Session '$session' exists. Attaching..."
        if [[ -n $TMUX ]]; then
            tmux switch-client -t "$session"
        else
            tmux attach-session -t "$session"
        fi
        return 0
    fi

    # Create new session structure
    tmux new-session -d -s "$session" -n "opencode"

    # Window 1: opencode
    tmux send-keys -t "$session:1" "opencode" C-m

    # Window 2: nvim
    tmux new-window -t "$session" -n "nvim"
    tmux send-keys -t "$session:2" "nvim ." C-m

    # Window 3: Empty shell
    tmux new-window -t "$session" -n "shell"

    # Go back to first window
    tmux select-window -t "$session:1"

    echo "✅ Tmux session '$session' created successfully!"

    # Exit early if --no-switch was requested
    if [[ "$no_switch" -eq 1 ]]; then
        return 0
    fi

    # Attach or switch
    if [[ -n $TMUX ]]; then
        tmux switch-client -t "$session" 
        return 0
    fi
    tmux attach-session -t "$session"
}


function gcm() {
  if [ $# -eq 0 ]; then
    echo "Usage: gac <commit message>"
    return 1
  fi
  git add .
  git commit -m "$*"
}

# fzf ZLE widgets
if command -v fzf &>/dev/null; then
  # fzf file/directory search widget (Ctrl+Alt+F)
  fzf-file-widget() {
    local fd_cmd=$(command -v fdfind || command -v fd || echo "fd")
    local current_token="${LBUFFER##* }"
    local expanded_token=""
    if [[ -n "$current_token" ]]; then
      expanded_token=$(eval echo "$current_token" 2>/dev/null || echo "$current_token")
    fi

    local selected
    if [[ "$expanded_token" == */ ]] && [[ -d "$expanded_token" ]]; then
      selected=$($fd_cmd --color=always --base-directory="$expanded_token" 2>/dev/null | \
        fzf --multi --ansi --prompt="Directory $expanded_token> " \
          --preview="[[ -d $expanded_token{} ]] && ls -lah $expanded_token{} || bat --color=always --style=numbers $expanded_token{} 2>/dev/null || cat $expanded_token{}")
      [[ -n "$selected" ]] && selected="${expanded_token}${selected}"
    else
      selected=$($fd_cmd --color=always 2>/dev/null | \
        fzf --multi --ansi --prompt="Directory> " --query="$expanded_token" \
          --preview="[[ -d {} ]] && ls -lah {} || bat --color=always --style=numbers {} 2>/dev/null || cat {}")
    fi

    if [[ -n "$selected" ]]; then
      selected=$(printf '%q' "$selected")
      LBUFFER="${LBUFFER%$current_token}${selected} "
    fi
    zle reset-prompt
  }
  zle -N fzf-file-widget
  bindkey '^[^F' fzf-file-widget  # Ctrl+Alt+F

  # fzf git log search widget (Ctrl+Alt+L)
  fzf-git-log-widget() {
    if ! git rev-parse --git-dir >/dev/null 2>&1; then
      echo "Not in a git repository." >&2
      return 1
    fi

    local selected
    selected=$(git log --no-show-signature --color=always \
      --format='%C(bold blue)%h%C(reset) - %C(cyan)%ad%C(reset) %C(yellow)%d%C(reset) %C(normal)%s%C(reset)  %C(dim normal)[%an]%C(reset)' \
      --date=short | \
      fzf --ansi --multi --scheme=history --prompt="Git Log> " \
        --preview='git show --color=always --stat --patch {1}' \
        --preview-window=right:50%:wrap | \
      awk '{print $1}' | \
      xargs -I {} git rev-parse {} 2>/dev/null | \
      tr '\n' ' ')

    if [[ -n "$selected" ]]; then
      LBUFFER="${LBUFFER}${selected}"
    fi
    zle reset-prompt
  }
  zle -N fzf-git-log-widget
  bindkey '^[^L' fzf-git-log-widget  # Ctrl+Alt+L

  # fzf variables search widget (Ctrl+V)
  fzf-variables-widget() {
    local current_token="${LBUFFER##* }"
    local cleaned_token="${current_token#\$}"

    local selected
    selected=$(typeset -p | awk '{print $1, $2}' | sort -u | awk '{print $2}' | \
      fzf --multi --prompt="Variables> " --preview-window=wrap \
        --preview='echo {} && typeset -p {} 2>/dev/null || echo "No details available"' \
        --query="$cleaned_token")

    if [[ -n "$selected" ]]; then
      if [[ "$current_token" == \$* ]]; then
        selected="\$${selected}"
      fi
      LBUFFER="${LBUFFER%$current_token}${selected} "
    fi
    zle reset-prompt
  }
  zle -N fzf-variables-widget
  bindkey '^V' fzf-variables-widget  # Ctrl+V
fi


function man() {
    command man "$@" | bat --language=man
}

function fs() {
    eval "sudo $(fc -ln -1)"
}

# yazi move to current dir function
function y() {
	local tmp="$(mktemp -t "yazi-cwd.XXXXXX")"
	
	# Inject the Ghostty identifier directly into the Yazi command here
	TERM_PROGRAM="ghostty" yazi "$@" --cwd-file="$tmp"
	
	if cwd="$(command cat -- "$tmp")" && [ -n "$cwd" ] && [ "$cwd" != "$PWD" ]; then
		builtin cd -- "$cwd"
	fi
	rm -f -- "$tmp"

	# --- Automatic Yazi Thumbnail Cleanup ---
	local cache_dir="$HOME/.cache/thumbnails/yazi"
	if [ -d "$cache_dir" ]; then
		local max_files=500
		local file_count=$(fd -d 1 -t f . "$cache_dir" | wc -l)

		if [ "$file_count" -gt "$max_files" ]; then
			local excess=$((file_count - max_files))
			\ls -1t "$cache_dir" | tail -n "$excess" | while IFS= read -r f; do \rm -f "$cache_dir/$f"; done
		fi
	fi
	# --------------------------------------
}


function clone_repo() {
    # 1. Target directory (defaults to ~/workspace)
    local target_dir="${1:-$HOME/workspace}"
    
    # 2. Check dependencies
    command -v gh >/dev/null 2>&1 || { echo "Error: 'gh' CLI is not installed."; return 1; }
    command -v fzf >/dev/null 2>&1 || { echo "Error: 'fzf' is not installed."; return 1; }

    # 3. Create and navigate into target directory (saving starting directory)
    mkdir -p "$target_dir" && pushd "$target_dir" >/dev/null || return 1

    # 4. Fetch personal repos, filter with fzf, and extract the repo name
    local repo
    repo=$(gh repo list --limit 100 --json name,description \
        --template '{{range .}}{{printf "%-30s\t%s\n" .name .description}}{{end}}' \
        | fzf --delimiter='\t' --preview='gh repo view {1}' --header='Select a repo to clone:' \
        | awk '{print $1}')

    # 5. Clone, enter repo, and start tmux session if selected
    if [[ -n "$repo" ]]; then
        gh repo clone "$repo"
        pushd "$repo" >/dev/null || return 1
        work --no-switch
        popd >/dev/null || return 1
    else
        echo "No repository selected."
    fi

    # 6. Return to starting directory
    popd >/dev/null || return 1
}

# ------------------------------------------
# Bindings
bindkey '^H' backward-kill-word
bindkey '^[[3;5~' backward-kill-word
bindkey -M vicmd '_' vi-digit-or-beginning-of-line
autoload -z edit-command-line
zle -N edit-command-line
bindkey "^[i" edit-command-line
bindkey -r '^T'

# Separate function just for Y (yank to end-of-line)
function clipboard_vi_yank_eol() {
  zle beginning-of-line
  zle vi-yank-eol      # Built-in: yank from cursor to EOL
  echo -n "$CUTBUFFER" | wl-copy
}
zle -N clipboard_vi_yank_eol
bindkey -M vicmd 'Y' clipboard_vi_yank_eol

function clipboard_vi_yank() {
  zle vi-yank
  echo -n "$CUTBUFFER" | wl-copy
}
zle -N clipboard_vi_yank
bindkey -M visual 'Y' clipboard_vi_yank

autoload -Uz add-zsh-hook
add-zsh-hook precmd bind_custom_key
# Delayed binding (after compinit and prompt)
bind_custom_key() {
  # Accept autosuggestion with Ctrl+N
  bindkey -M viins '^N' autosuggest-accept
  bindkey '^R' atuin-search
  bindkey -M vicmd '^R' atuin-search
  bindkey -M viins '^R' atuin-search

  # Open opencode mini with Shift+/ in Vim command mode
  run_opencode_mini() {
    zle push-line
    BUFFER="opencode mini --agent build --model opencode/nemotron-3.5-lightning-free --replay-limit 1 --prompt 'load skill @shell-cmd'"
    zle accept-line
  }
  zle -N run_opencode_mini
  bindkey -M viins '^_' run_opencode_mini
  bindkey -M vicmd '?' run_opencode_mini
}



# ----------------------- End ----------------------- 
# --- Create tmux session if not already running  ---
if [[ -n $PS1 ]] && [[ -z $TMUX ]] && [[ -z $SSH_CONNECTION ]]; then
    tmux has-session 2>/dev/null || tmux new -s Personal
fi


. "$HOME/.local/share/../bin/env"
