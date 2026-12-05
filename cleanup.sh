#!/usr/bin/env bash
set -euo pipefail

DRY_RUN=false
FORCE=false

for arg in "$@"; do
    case "$arg" in
    --dry-run) DRY_RUN=true ;;
    --force | -y) FORCE=true ;;
    --help | -h)
        echo "Usage: $0 [--dry-run] [--force]"
        echo "  --dry-run   Show what would be cleaned without deleting anything"
        echo "  --force     Skip confirmation prompts"
        exit 0
        ;;
    esac
done

human_size() {
    local target="$1"
    if [[ -e "$target" ]]; then
        du -sh "$target" 2>/dev/null | awk '{print $1}'
    else
        echo "0B"
    fi
}

run_cmd() {
    if [[ "$DRY_RUN" == true ]]; then
        echo "[dry-run] $*"
    else
        eval "$@"
    fi
}

confirm() {
    local prompt="$1"
    if [[ "$FORCE" == true || "$DRY_RUN" == true ]]; then
        return 0
    fi
    read -r -p "$prompt [y/N] " reply
    [[ "$reply" =~ ^[Yy]$ ]]
}

echo "=== Disk Usage Before Cleanup ==="
df -h / /home 2>/dev/null || df -h /

echo ""
echo "--- 1. Pacman & Yay Caches ---"
if command -v pacman &>/dev/null; then
    echo "Pacman cache size: $(human_size /var/cache/pacman/pkg)"
    if command -v paccache &>/dev/null; then
        run_cmd "sudo paccache -rk2 && sudo paccache -ruk0"
    elif confirm "paccache not found. Wipe entire /var/cache/pacman/pkg?"; then
        run_cmd "sudo pacman -Scc --noconfirm"
    fi
fi

if command -v yay &>/dev/null; then
    echo "Yay cache size: $(human_size "${XDG_CACHE_HOME:-$HOME/.cache}/yay")"
    run_cmd "yay -Scc --noconfirm"
fi

echo ""
echo "--- 2. npm & Bun Caches ---"
if command -v npm &>/dev/null; then
    echo "npm cache size: $(human_size "${npm_config_cache:-$HOME/.npm}")"
    run_cmd "npm cache clean --force"
fi

if command -v bun &>/dev/null; then
    local_bun_cache="${BUN_INSTALL:-$HOME/.bun}/install/cache"
    echo "Bun cache size: $(human_size "$local_bun_cache")"
    run_cmd "rm -rf \"$local_bun_cache\""
fi

echo ""
echo "--- 3. Thumbnail Cache ---"
thumb_dir="${XDG_CACHE_HOME:-$HOME/.cache}/thumbnails"
echo "Thumbnail cache size: $(human_size "$thumb_dir")"
run_cmd "rm -rf \"$thumb_dir\"/*"

echo ""
echo "--- 4. Trash ---"
trash_dir="${XDG_DATA_HOME:-$HOME/.local/share}/Trash"
if command -v trash-empty &>/dev/null; then
    echo "Trash size: $(human_size "$trash_dir")"
    if confirm "Permanently empty all trashed files (trash-empty -f)?"; then
        run_cmd "trash-empty -f"
    else
        echo "Skipped Trash"
    fi
else
    echo "trash-empty not found; skipping."
fi

echo ""
echo "--- 5. Docker (Images, Volumes, Build Cache) ---"
if command -v docker &>/dev/null && docker info &>/dev/null; then
    docker system df
    if confirm "Prune unused Docker images, volumes, and build cache (docker system prune -af --volumes)?"; then
        run_cmd "docker system prune -af --volumes"
    else
        echo "Skipped Docker prune"
    fi
else
    echo "Docker daemon not running or not installed; skipping."
fi

echo ""
echo "=== Disk Usage After Cleanup ==="
df -h / /home 2>/dev/null || df -h /
