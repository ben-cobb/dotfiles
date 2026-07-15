#!/usr/bin/env bash
# install.sh — idempotent installer for ben's dotfiles (tmux, vim, nvim).
#
# Usage: ./install.sh [options]
#   --with-nvim       Install neovim (pinned tarball) to ~/.local if missing
#   --copy            Force copy mode for the nvim config dir
#   --link            Force symlink mode for the nvim config dir
#   --no-restore      Skip the headless `Lazy! restore` plugin sync
#
# Default nvim-config mode is auto: symlink when this repo is writable
# (normal machines), copy when it is not (e.g. a read-only bind mount
# inside a container, where lazy.nvim's lock-file writes would hit EROFS).
#
# Safe to re-run: pre-existing real files are backed up once to
# ~/.dotfiles-backup/<timestamp>/, then everything is a no-op.
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
NVIM_VERSION="v0.12.4"
BACKUP_DIR="$HOME/.dotfiles-backup/$(date -u +%Y%m%dT%H%M%SZ)"
STATE_DIR="${XDG_STATE_HOME:-$HOME/.local/state}/dotfiles"
MARKER=".managed-by-dotfiles"

WITH_NVIM=0; NVIM_MODE="auto"; RESTORE=1
while [[ $# -gt 0 ]]; do
    case "$1" in
        --with-nvim) WITH_NVIM=1; shift ;;
        --copy) NVIM_MODE="copy"; shift ;;
        --link) NVIM_MODE="link"; shift ;;
        --no-restore) RESTORE=0; shift ;;
        -h|--help) awk 'NR==1{next} /^#/{sub(/^# ?/,"");print;next} {exit}' "${BASH_SOURCE[0]}"; exit 0 ;;
        *) echo "ERROR: unknown option: $1" >&2; exit 1 ;;
    esac
done

log()  { printf '  %s\n' "$*"; }
warn() { printf 'WARN: %s\n' "$*" >&2; }

# Back up $1 unless it is already ours (symlink into $REPO, or a copy
# carrying our marker file). Returns 0 if the path is clear afterwards.
backup_unless_ours() {
    local target="$1"
    if [[ -L "$target" ]]; then
        case "$(readlink "$target")" in
            "$REPO"/*) return 0 ;;                # our symlink already
            *) rm -f "$target"; return 0 ;;       # foreign symlink: drop, no data loss
        esac
    fi
    [[ -e "$target" ]] || return 0
    if [[ -d "$target" && -e "$target/$MARKER" ]]; then
        rm -rf "$target"                          # our previous copy: replace freely
        return 0
    fi
    mkdir -p "$BACKUP_DIR"
    mv "$target" "$BACKUP_DIR/"
    log "backed up $target -> $BACKUP_DIR/"
}

link_file() {
    local src="$1" dst="$2"
    backup_unless_ours "$dst"
    if [[ "$(readlink "$dst" 2>/dev/null)" != "$src" ]]; then
        ln -sfn "$src" "$dst"
        log "linked $dst -> $src"
    else
        log "ok: $dst"
    fi
}

# ---- optional: install neovim to ~/.local ---------------------------------
if [[ $WITH_NVIM -eq 1 ]] && ! command -v nvim >/dev/null 2>&1; then
    if [[ "$(uname -sm)" != "Linux x86_64" ]]; then
        warn "--with-nvim only supports Linux x86_64 (this is $(uname -sm)); skipping"
    else
        log "installing neovim $NVIM_VERSION to ~/.local ..."
        url="https://github.com/neovim/neovim/releases/download/$NVIM_VERSION/nvim-linux-x86_64.tar.gz"
        mkdir -p "$HOME/.local/opt" "$HOME/.local/bin"
        if curl -fsSL "$url" | tar xz -C "$HOME/.local/opt"; then
            ln -sfn "$HOME/.local/opt/nvim-linux-x86_64" "$HOME/.local/opt/nvim"
            ln -sf "$HOME/.local/opt/nvim/bin/nvim" "$HOME/.local/bin/nvim"
            case ":$PATH:" in
                *":$HOME/.local/bin:"*) ;;
                *) warn "~/.local/bin is not on PATH (add it to your shell rc)" ;;
            esac
            export PATH="$HOME/.local/bin:$PATH"   # so the restore step below finds nvim
        else
            warn "neovim download failed (old glibc? try the appimage — see README)"
        fi
    fi
fi

# ---- tmux + vim: always symlinks (read-only configs) -----------------------
link_file "$REPO/tmux/tmux.conf" "$HOME/.tmux.conf"
link_file "$REPO/vim/vimrc" "$HOME/.vimrc"

# ---- nvim config: symlink on machines, copy in containers ------------------
if [[ "$NVIM_MODE" == "auto" ]]; then
    if [[ -w "$REPO/nvim" ]]; then NVIM_MODE="link"; else NVIM_MODE="copy"; fi
fi
NVIM_CFG="${XDG_CONFIG_HOME:-$HOME/.config}/nvim"
mkdir -p "$(dirname "$NVIM_CFG")"
if [[ "$NVIM_MODE" == "link" ]]; then
    link_file "$REPO/nvim" "$NVIM_CFG"
else
    backup_unless_ours "$NVIM_CFG"
    cp -a "$REPO/nvim" "$NVIM_CFG"
    touch "$NVIM_CFG/$MARKER"
    log "copied nvim config -> $NVIM_CFG (container/read-only mode)"
fi

# ---- nvim plugins: restore to the lock file when it changed ----------------
if command -v nvim >/dev/null 2>&1; then
    if [[ $RESTORE -eq 1 ]]; then
        stamp="$STATE_DIR/lazy-lock.sha256"
        want="$(sha256sum "$REPO/nvim/lazy-lock.json" | cut -d' ' -f1)"
        have="$(cat "$stamp" 2>/dev/null || true)"
        if [[ "$want" != "$have" ]]; then
            log "syncing nvim plugins to lazy-lock.json (first run takes a few minutes) ..."
            if nvim --headless "+Lazy! restore" +qa; then
                mkdir -p "$STATE_DIR"; printf '%s' "$want" > "$stamp"
                log "plugins restored"
            else
                warn "nvim plugin restore failed; run manually: nvim --headless \"+Lazy! restore\" +qa"
            fi
        else
            log "ok: nvim plugins match lock file"
        fi
    fi
else
    warn "nvim not found (re-run with --with-nvim, or install it yourself)"
fi

# ---- environment checks (warn only) -----------------------------------------
command -v cc >/dev/null 2>&1 || command -v gcc >/dev/null 2>&1 || \
    warn "no C compiler: treesitter parsers won't compile on first use"
command -v rg >/dev/null 2>&1 || warn "ripgrep (rg) missing: nvim grep/pickers degraded"
command -v fd >/dev/null 2>&1 || command -v fdfind >/dev/null 2>&1 || \
    warn "fd missing: nvim file pickers degraded"
if command -v tmux >/dev/null 2>&1; then
    ver="$(tmux -V | grep -oE '[0-9]+\.[0-9]+' | head -1 || true)"
    [[ -n "$ver" ]] && awk "BEGIN{exit !($ver < 3.1)}" && \
        warn "tmux $ver < 3.1: some tmux.conf syntax may not parse"
    infocmp tmux-256color >/dev/null 2>&1 || \
        warn "terminfo lacks tmux-256color (see README troubleshooting for the tic fix)"
    # reload a running server so config changes take effect immediately
    if tmux ls >/dev/null 2>&1; then
        tmux source-file "$HOME/.tmux.conf" && log "reloaded running tmux server"
    fi
else
    warn "tmux not installed"
fi

log "done."
