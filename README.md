# dotfiles

Ben's tmux, vim, and nvim configs, plus an idempotent installer. Canonical
checkout lives at `~/Projects/dotfiles` on impulse; everywhere else, clone to
`~/dotfiles`.

```
tmux/tmux.conf   -> ~/.tmux.conf      (symlink)
vim/vimrc        -> ~/.vimrc          (symlink)
nvim/            -> ~/.config/nvim    (symlink on machines, copy in containers)
```

`nvim/` is the LazyVim config; `nvim/lazy-lock.json` pins every plugin version,
so a fresh install reproduces the exact setup.

## Install

**New machine / cluster / VM:**

```bash
git clone https://github.com/ben-cobb/dotfiles ~/dotfiles && ~/dotfiles/install.sh --with-nvim
```

**Update an existing machine:**

```bash
git -C ~/dotfiles pull --ff-only && ~/dotfiles/install.sh
```

**Running claude-sandbox container** (no clone needed; `~/Projects` is already
mounted read-only at `/host/projects`):

```bash
docker exec -u agent <name>-sandbox bash -lc '/host/projects/dotfiles/install.sh --with-nvim'
```

Note: this installs from the host working tree, so uncommitted edits propagate too.

**Generic Dockerfile** (needs git, curl, tar, gcc; run as the final non-root user):

```dockerfile
RUN git clone https://github.com/ben-cobb/dotfiles ~/dotfiles \
 && ~/dotfiles/install.sh --with-nvim
# optional: bake the pinned plugins into the image layer
RUN ~/.local/bin/nvim --headless "+Lazy! restore" +qa
```

`install.sh` is safe to re-run any time. Pre-existing real configs are backed
up once to `~/.dotfiles-backup/<timestamp>/`. Flags: `--with-nvim` (install
neovim to `~/.local` if missing), `--copy` / `--link` (force nvim-config mode),
`--no-restore` (skip plugin sync).

## Update flow

1. Edit configs on impulse. The live files are symlinks into this repo, so
   changes apply immediately (`tmux source-file ~/.tmux.conf` to reload a
   running server, or just re-run `install.sh`).
2. `git commit && git push` from `~/Projects/dotfiles`.
3. On whichever targets you care about, run the matching one-liner above.

## Plugin lock policy (nvim)

- Run `:Lazy update` **on impulse only**, then commit the changed
  `nvim/lazy-lock.json`.
- Everywhere else: pull, then `install.sh` runs
  `nvim --headless "+Lazy! restore" +qa` automatically when the lock changed.
  `restore` installs and pins to the lock; it never advances it.
- Containers get a *copy* of the config, so any lock writes inside a container
  are ephemeral and discarded on the next install. That is intentional.
- If a remote machine's checkout diverged (someone ran `:Lazy update` there):
  `git -C ~/dotfiles checkout -- nvim/lazy-lock.json` to discard, or commit and
  push if intentional, then restore everywhere. Merge conflicts in the lock are
  one JSON line per plugin; usually take the newer commit.

## Troubleshooting

- **`terminfo lacks tmux-256color`** (old RHEL/cluster boxes): build it
  user-level once:
  `infocmp -x tmux-256color > /tmp/t.ti` on a good machine, copy it over, then
  `tic -x /tmp/t.ti` (writes to `~/.terminfo`).
- **Treesitter/Mason**: parsers compile and LSP servers download on first
  interactive nvim use per language; needs network plus a C compiler.
  `install.sh` warns if `cc` is missing.
- **Old glibc** (nvim tarball won't run): grab the appimage instead:
  `curl -LO https://github.com/neovim/neovim/releases/download/v0.12.4/nvim-linux-x86_64.appimage`,
  `chmod +x`, move to `~/.local/bin/nvim` (needs FUSE, or extract with
  `--appimage-extract`).
- **lazy.nvim "luarocks not installed" health warning**: benign, ignore.
