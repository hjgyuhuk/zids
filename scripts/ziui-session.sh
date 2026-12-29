#!/usr/bin/env bash
# ziui-desktop real-hardware Wayland session launcher (greetd / display manager entry point)
#
# Usage in /etc/greetd/config.toml:
#   [default_session]
#   command = "tuigreet --cmd /usr/local/bin/ziui-session.sh"
#
# Or install scripts/ziui-desktop.desktop into /usr/share/wayland-sessions/

set -euo pipefail

export XDG_SESSION_TYPE=wayland
export XDG_CURRENT_DESKTOP=ziui
export XDG_SESSION_DESKTOP=ziui

# Wayland toolkit defaults
export MOZ_ENABLE_WAYLAND=1
export QT_QPA_PLATFORM="wayland;xcb"
export SDL_VIDEODRIVER=wayland
export ELECTRON_OZONE_PLATFORM_HINT=auto

# Input method (fcitx5) environment if installed
if command -v fcitx5 >/dev/null 2>&1; then
    export XMODIFIERS="@im=fcitx"
    export QT_IM_MODULE="fcitx"
    export SDL_IM_MODULE="fcitx"
fi

# Locate ziui-desktop binary (override via ZIUI_DESKTOP_BIN)
ZIUI_BIN="${ZIUI_DESKTOP_BIN:-$(command -v ziui-desktop || true)}"
if [[ -z "$ZIUI_BIN" ]]; then
    SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
    if [[ -x "$SCRIPT_DIR/../zig-out/bin/ziui-desktop" ]]; then
        ZIUI_BIN="$SCRIPT_DIR/../zig-out/bin/ziui-desktop"
    fi
fi

if [[ -z "$ZIUI_BIN" || ! -x "$ZIUI_BIN" ]]; then
    echo "ziui-session: ziui-desktop binary not found (set ZIUI_DESKTOP_BIN or install to PATH)" >&2
    exit 1
fi

# Background session helpers started inside River after WAYLAND_DISPLAY is ready
start_session_helpers() {
    # 1. Polkit authentication agent (pick first installed distro agent)
    for agent in \
        /usr/libexec/polkit-gnome-authentication-agent-1 \
        /usr/lib/polkit-gnome/polkit-gnome-authentication-agent-1 \
        /usr/libexec/kf6/polkit-kde-authentication-agent-1 \
        /usr/lib/polkit-kde-authentication-agent-1 \
        /usr/libexec/lxqt-policykit-agent \
        /usr/bin/lxpolkit; do
        if [[ -x "$agent" ]]; then
            "$agent" >/dev/null 2>&1 &
            break
        fi
    done

    # 2. Input method daemon (fcitx5)
    if command -v fcitx5 >/dev/null 2>&1 && ! pgrep -x fcitx5 >/dev/null 2>&1; then
        fcitx5 -d --replace >/dev/null 2>&1 &
    fi

    # 3. Idle screen lock & suspend handler (prefer bundled ziui-idle, fallback to swayidle)
    # Note: waylock uses -fork-on-lock (and swaylock uses -f) so `-w` waits until the lock surface
    # is committed before releasing the sleep inhibitor, without blocking subsequent timeouts.
    ZIUI_DIR="$(dirname "$ZIUI_BIN")"
    IDLE_BIN=""
    if [[ -x "$ZIUI_DIR/ziui-idle" ]]; then
        IDLE_BIN="$ZIUI_DIR/ziui-idle"
    elif command -v ziui-idle >/dev/null 2>&1; then
        IDLE_BIN="$(command -v ziui-idle)"
    elif command -v swayidle >/dev/null 2>&1; then
        IDLE_BIN="$(command -v swayidle)"
    fi
    if [[ -n "$IDLE_BIN" ]]; then
        pkill -u "$UID" -x ziui-idle 2>/dev/null || true
        pkill -u "$UID" -x swayidle 2>/dev/null || true
        LOCK_CMD=""
        if [[ -x "$ZIUI_DIR/waylock" ]]; then
            LOCK_CMD="$(printf '%q' "$ZIUI_DIR/waylock") -fork-on-lock -ignore-empty-password"
        elif command -v waylock >/dev/null 2>&1; then
            LOCK_CMD="waylock -fork-on-lock -ignore-empty-password"
        elif command -v swaylock >/dev/null 2>&1; then
            LOCK_CMD="swaylock -f"
        elif command -v hyprlock >/dev/null 2>&1; then
            LOCK_CMD="hyprlock"
        fi
        if [[ -n "$LOCK_CMD" ]]; then
            "$IDLE_BIN" -w \
                timeout 300 "$LOCK_CMD" \
                timeout 600 'wlopm --off "*" 2>/dev/null || true' \
                resume 'wlopm --on "*" 2>/dev/null || true' \
                before-sleep "$LOCK_CMD" >/dev/null 2>&1 &
        fi
    fi

    # 4. Refresh xdg-desktop-portal with updated Wayland environment
    if command -v systemctl >/dev/null 2>&1; then
        systemctl --user import-environment WAYLAND_DISPLAY XDG_CURRENT_DESKTOP XDG_SESSION_TYPE XDG_SESSION_DESKTOP >/dev/null 2>&1 || true
        systemctl --user try-restart xdg-desktop-portal.service >/dev/null 2>&1 || true
    fi
}

if [[ "${1:-}" == "--helpers" ]]; then
    start_session_helpers
    exit 0
fi

SELF_PATH="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/$(basename "${BASH_SOURCE[0]}")"
Q_SELF="$(printf '%q' "$SELF_PATH")"
Q_BIN="$(printf '%q' "$ZIUI_BIN")"

# Launch River with ziui-desktop as its window manager, starting helpers once Wayland is up
exec river -c "$Q_SELF --helpers & exec $Q_BIN"
