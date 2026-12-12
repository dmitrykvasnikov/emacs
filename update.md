# Upgrading this configuration

## Upgrading Python projects that use uv

If your project already has a `uv.lock`, Emacs now uses its local tools.
System-wide Black and Python no longer substitute for missing project tools.
Standalone scripts need no migration.

1. Follow the [uv setup](install.md#python-with-uv) in the existing workspace.
   Skip initialization. If the tools are already declared, run `uv sync`.
   Otherwise add the development dependencies first.
2. After reviewing the workspace, add its directory to `trusted-content`
   as described there. Restart Emacs and reopen a nested Python file.
3. Press `C-c C-p` and enter `import sys; print(sys.executable)`. Check
   `M-x list-processes` for the matching `.venv/bin/pylsp`. Try the
   [run and test commands](cheatsheet.md#python-with-uv).

## Keeping custom Corfu timing

If you previously saved a Corfu candidate delay in `custom.el`, move its
value from `corfu-auto-delay` to `dk/corfu-auto-delay` to keep that timing.
Use `dk/corfu-auto-prefix` for any ordinary prefix minimum you want to keep.
Follow the [completion settings](cheatsheet.md#corfu-completion-popup), restart
Emacs, and check the popup in a code buffer.
