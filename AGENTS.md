# Repository Guidelines

## Working Practices

- Read the files relevant to the task. Keep changes focused and preserve unrelated work.
- Preserve existing behavior and keybindings unless the task calls for a change.
- Explain significant architectural decisions before implementing them.
- Summarize changes, verification results and any remaining limitations.

## Configuration Architecture

`early-init.el` runs before startup. `init.el` sets up load paths, loads the optional
`custom.el` and loads modules in dependency order. Preserve that order and document
non-obvious dependencies. Add a module only for a distinct responsibility.

- Use standard Emacs Lisp indentation and lexical binding. Prefix repository functions, commands and variables with `dk/`. Document public definitions.
- Name modules `src/dk-<area>.el` and end each with a matching `provide` form.
- Put user-adjustable settings and shared variables in `src/dk-vars.el`. Preserve the override behavior documented in `init.el`.
- Put reusable helpers in `src/dk-functions.el`. Keep feature-specific implementation details and private state in the owning module.
- Put general keybindings in `src/dk-keymap.el` and package bindings in the relevant `use-package` declaration.
- Keep bundled themes in `themes/` and maintenance notes in `notes/`. Keep generated packages, grammars, compiled files, backups, autosaves and `custom.el` out of source control.

## Packages and Reliability

- Support Emacs 30.1 and newer. Guard newer features and preserve working fallbacks.
- Prefer built-in functionality when it covers the workflow. Explain the benefit of adding a package that overlaps with an existing one.
- Declare third-party packages with `use-package` and keep `dk/package-list` in `src/dk-packages.el` in sync. Use `:ensure nil` for built-ins and extensions shipped with another declared package.
- Prefer public APIs. Avoid unnecessary eager loading and blocking work during startup.
- Use named hook helpers. Reloading a module must not duplicate hooks, timers or advice.

## Verification

There is no separate build step. See [installation and provisioning](install.md#9-post-install-inside-emacs)
for packages, pinned grammars and optional byte compilation.

After configuration changes, run the startup smoke test from the repository root.
Inspect warnings and errors even if Emacs prints `startup OK`. A first run may install packages.

```bash
emacs --batch --init-directory="$PWD" --load early-init.el \
  --eval '(package-activate-all)' --load init.el \
  --eval '(message "startup OK")'
```

- Run the relevant [ERT regression tests](install.md#ert-regression-tests). Add coverage for testable logic and bug fixes in `test/<module>-test.el`.
- Test affected commands interactively. Use a matching GUI or terminal session for UI, keymap, completion, theme and language-mode changes.
- When changing optional integrations, check behavior with the tool or grammar missing.
- Documentation-only edits do not require startup testing. Verify changed commands and links.

## Documentation and Commits

- Update `install.md` for dependency or setup changes and `cheatsheet.md` for keybinding or workflow changes.
- Create or update `update.md` only when existing installations need migration steps or prior upgrade instructions need correction.
- Keep commits focused. Use short imperative subjects such as `Fix package bootstrap on clean install`. Explain non-obvious changes in the body.
- Pull requests should summarize the user-visible effect, verification and new packages or tools. Include screenshots only for visual theme or UI changes.
