#!/usr/bin/env bash
set -euo pipefail

# Require root/sudo at startup
if [[ "${EUID}" -ne 0 ]]; then
    echo "Error: This script must be run with sudo." >&2
    echo "Usage: sudo $0 [--dry-run] [--force]" >&2
    exit 1
fi

# Resolve the invoking user's home directory even when run via sudo
TARGET_USER="${SUDO_USER:-$USER}"
TARGET_HOME="$(getent passwd "$TARGET_USER" | cut -d: -f6)"
if [[ -z "$TARGET_HOME" || ! -d "$TARGET_HOME" ]]; then
    echo "Error: Could not resolve home directory for user '$TARGET_USER'." >&2
    exit 1
fi

DRY_RUN=false
FORCE=false

for arg in "$@"; do
    case "$arg" in
    --dry-run) DRY_RUN=true ;;
    --force | -y) FORCE=true ;;
    --help | -h)
        echo "Usage: sudo $0 [--dry-run] [--force]"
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
        printf '[dry-run]'
        printf ' %q' "$@"
        printf '\n'
    else
        "$@"
    fi
}

run_as_user() {
    if [[ "$TARGET_USER" != "root" ]]; then
        run_cmd sudo -u "$TARGET_USER" HOME="$TARGET_HOME" "$@"
    else
        run_cmd "$@"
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

confirm_strong() {
    local warning="$1"
    if [[ "$FORCE" == true || "$DRY_RUN" == true ]]; then
        return 0
    fi
    echo ""
    echo "⚠️  WARNING: $warning"
    read -r -p "Type 'YES' (in all caps) to confirm: " reply
    [[ "$reply" == "YES" ]]
}

echo "=== Disk Usage Before Cleanup ==="
df -h / /home 2>/dev/null || df -h /

echo ""
echo "--- 1. Pacman & Yay Caches ---"
if command -v pacman &>/dev/null; then
    echo "Pacman cache size: $(human_size /var/cache/pacman/pkg)"
    if command -v paccache &>/dev/null; then
        run_cmd paccache -rk2
        run_cmd paccache -ruk0
    elif confirm "paccache not found. Wipe entire /var/cache/pacman/pkg?"; then
        run_cmd pacman -Scc --noconfirm
    fi
fi

if command -v yay &>/dev/null; then
    yay_cache="${TARGET_HOME}/.cache/yay"
    echo "Yay cache size: $(human_size "$yay_cache")"
    run_as_user yay -Scc --noconfirm
fi

echo ""
echo "--- 2. npm & Bun Caches ---"
if command -v npm &>/dev/null; then
    npm_cache="${TARGET_HOME}/.npm"
    echo "npm cache size: $(human_size "$npm_cache")"
    run_as_user npm cache clean --force
fi

if command -v bun &>/dev/null || [[ -d "${TARGET_HOME}/.bun" ]]; then
    bun_cache="${TARGET_HOME}/.bun/install/cache"
    echo "Bun cache size: $(human_size "$bun_cache")"
    if [[ -d "$bun_cache" ]]; then
        run_cmd rm -rf "${bun_cache:?}"
    fi
fi

echo ""
echo "--- 3. Thumbnail Cache ---"
thumb_dir="${TARGET_HOME}/.cache/thumbnails"
echo "Thumbnail cache size: $(human_size "$thumb_dir")"
if [[ -d "$thumb_dir" ]]; then
    if [[ "$DRY_RUN" == true ]]; then
        echo "[dry-run] rm -rf ${thumb_dir:?}/*"
    else
        rm -rf "${thumb_dir:?}/"*
    fi
fi

echo ""
echo "--- 4. Trash ---"
trash_dir="${TARGET_HOME}/.local/share/Trash"
if command -v trash-empty &>/dev/null; then
    echo "Trash size: $(human_size "$trash_dir")"
    if confirm "Permanently empty all trashed files for $TARGET_USER?"; then
        run_as_user trash-empty -f
    else
        echo "Skipped Trash"
    fi
else
    echo "trash-empty not found; skipping."
fi

echo ""
echo "--- 5. Docker (Containers, Images, ALL Volumes, Build Cache) ---"
if command -v docker &>/dev/null && docker info &>/dev/null; then
    docker system df
    echo ""
    echo "Current Docker volumes:"
    docker volume ls

    if confirm_strong "This will permanently delete ALL Docker containers, images, networks, build cache, AND ALL VOLUMES (including database/app data)!"; then
        containers="$(docker ps -aq)"
        if [[ -n "$containers" ]]; then
            if [[ "$DRY_RUN" == true ]]; then
                echo "[dry-run] docker rm -f <all containers>"
            else
                # shellcheck disable=SC2086
                docker rm -f $containers
            fi
        fi

        run_cmd docker system prune -af

        volumes="$(docker volume ls -q)"
        if [[ -n "$volumes" ]]; then
            if [[ "$DRY_RUN" == true ]]; then
                echo "[dry-run] docker volume rm -f <all volumes>"
            else
                # shellcheck disable=SC2086
                docker volume rm -f $volumes
            fi
        fi

        echo ""
        echo "Remaining Docker volumes:"
        docker volume ls
    else
        echo "Skipped Docker cleanup."
    fi
else
    echo "Docker daemon not running or not installed; skipping."
fi

echo ""
echo "=== Disk Usage After Cleanup ==="
df -h / /home 2>/dev/null || df -h /
