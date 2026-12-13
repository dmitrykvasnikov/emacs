;; -*- lexical-binding: t; -*-

;;; Per-language settings
;;
;; Editor-wide programming support (eglot, flymake, apheleia) is in
;; dk-programming.el, and the grammar/remap plumbing is in dk-treesit.el.
;; This file only holds what differs per language.

(require 'treesit)                      ; `treesit-ready-p' in `dk/haskell-toggle-ts'
(require 'dk-functions)

(defvar eglot-server-programs)

;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;
;; LSP servers
;;
;; One `add-to-list' per server: the value is an alist of (MODES . CONTACT), so a
;; single call must not wrap them in an extra list -- and it must be quoted once,
;; not twice.  `add-to-list' prepends and eglot takes the first match, so these
;; win over eglot's built-in defaults.  Classic and ts modes are both named in
;; each entry so the lookup does not depend on how the modes are related.
(with-eval-after-load 'eglot
  (add-to-list 'eglot-server-programs
               '((haskell-mode haskell-ts-mode)
                 . ("haskell-language-server-wrapper" "--lsp")))
  (add-to-list 'eglot-server-programs
               '((rustic-mode rust-mode rust-ts-mode)
                 . ("rust-analyzer"
                    :initializationOptions (:check (:command "clippy")))))
  (add-to-list 'eglot-server-programs
               '((c-ts-mode c-mode c++-ts-mode c++-mode)
                 . ("clangd" "--clang-tidy"))))

;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;
;; Python -- uv owns installation.  Only use an already prepared environment.
(defvar-local dk/python-uv-root nil
  "Root of this buffer's local uv workspace, including unprepared ones.")

(defvar eglot-lsp-context)
(defvar apheleia-formatters)
(defvar python-flymake-command)
(defvar python-shell-interpreter)
(declare-function python-flymake "python" (report-fn &rest args))

(defun dk/python-find-uv-root (directory)
  "Find the nearest uv.lock above DIRECTORY without crossing a Git root.
Workspace members can have their own pyproject.toml but share a lock."
  (unless (file-remote-p directory)
    (let ((root (locate-dominating-file
                 directory
                 (lambda (dir)
                   (or (file-exists-p (expand-file-name "uv.lock" dir))
                       (file-exists-p (expand-file-name ".git" dir)))))))
      (when (and root (file-exists-p (expand-file-name "uv.lock" root)))
        (file-truename root)))))

(defun dk/python--eglot-project (_dir)
  ;; A global project marker would split ordinary C-x p operations in Git.
  (when (bound-and-true-p eglot-lsp-context)
    (cons 'transient dk/python-uv-root)))

(defun dk/python--tool (name)
  (expand-file-name (concat ".venv/bin/" name) dk/python-uv-root))

(defun dk/python--pylsp-program ()
  (executable-find (or dk/python-global-pylsp (dk/python--tool "pylsp"))))

(defun dk/python--trusted-p ()
  ;; Trusting a single source file does not grant trust to the workspace.
  (and (trusted-content-p)
       (let ((buffer-file-truename dk/python-uv-root))
         (trusted-content-p))
       (let ((buffer-file-truename (file-truename (dk/python--tool ""))))
         (trusted-content-p))))

(defun dk/python--pylsp (_interactive)
  ;; This contact also applies to an explicit M-x eglot.
  (unless (dk/python--trusted-p)
    (user-error "Untrusted uv workspace: %s" dk/python-uv-root))
  (unless (executable-find (dk/python--tool "python"))
    (user-error "Missing .venv Python, run uv sync in %s" dk/python-uv-root))
  (let ((pylsp (or (dk/python--pylsp-program)
                   (user-error "Cannot find pylsp at %s"
                               (or dk/python-global-pylsp
                                   (dk/python--tool "pylsp"))))))
    (if dk/python-global-pylsp
        (list "env" (concat "VIRTUAL_ENV="
                            (expand-file-name ".venv" dk/python-uv-root))
              pylsp)
      (list pylsp))))

(defun dk/python-setup ()
  "Select Python tools locally for both built-in Python modes."
  (when buffer-file-name
    (setq dk/python-uv-root (dk/python-find-uv-root default-directory))
    ;; Do not start a parallel pyflakes process while pylsp connects.
    (when (or dk/python-uv-root
              (not (executable-find (car python-flymake-command))))
      (remove-hook 'flymake-diagnostic-functions #'python-flymake t))
    (when dk/python-uv-root
      (require 'eglot)
      (let* ((trusted (or (dk/python--trusted-p)
                          (and (file-in-directory-p (dk/python--tool "") dk/python-uv-root)
                               (dk/offer-project-trust dk/python-uv-root)
                               (dk/python--trusted-p))))
             ;; Never fall back to a shared REPL or run an untrusted program.
             (python (if trusted (dk/python--tool "python") null-device))
             (ready (and trusted (executable-find python)))
             (black (and ready
                         (or (executable-find (dk/python--tool "black"))
                             (and dk/python-global-black
                                  (executable-find dk/python-global-black)))))
             (pylsp (and ready (dk/python--pylsp-program)))
             (black-args (cdr (alist-get 'black apheleia-formatters))))
        (setq-local python-interpreter python
                    python-shell-interpreter python
                    python-shell-buffer-name (format "Python[%s]" python)
                    eglot-server-programs
                    (cons '((python-mode python-ts-mode) . dk/python--pylsp)
                          eglot-server-programs))
        ;; Keep Apheleia's arguments and use the selected executable by path.
        (setq-local apheleia-formatters
                    (assq-delete-all 'black (copy-sequence apheleia-formatters)))
        (if black
            (push `(black ,black ,@black-args) apheleia-formatters)
          (setq-local apheleia-inhibit t))
        (when pylsp
          (add-hook 'project-find-functions #'dk/python--eglot-project nil t)
          (eglot-ensure))
        (cond
         ((not trusted)
          (message "Python tools disabled: review %s before adding it to trusted-content"
                   dk/python-uv-root))
         ((and ready dk/python-global-pylsp (not pylsp))
          (message "Cannot find the configured pylsp at %s" dk/python-global-pylsp))
         ((not (and ready pylsp))
          (message "Missing .venv %s, run uv sync in %s"
                   (if ready "pylsp" "Python") dk/python-uv-root))
         ((not black)
          (message "Black unavailable in %s. Add it with uv add --dev black or check dk/python-global-black"
                   dk/python-uv-root)))))))

(defun dk/python-highlight-trailing-whitespace ()
  "Highlight trailing whitespace after Python code and comments."
  (setq-local show-trailing-whitespace nil)
  (font-lock-add-keywords nil
                         '(("[^ \t\n]\\([ \t]+\\)$" (1 'trailing-whitespace prepend)))
                         t))

(use-package python
  :ensure nil
  :hook ((python-base-mode . dk/python-setup)
         (python-base-mode . dk/python-highlight-trailing-whitespace)))

(defun dk/python--run (args &optional interactive-input)
  (unless (derived-mode-p 'python-base-mode)
    (user-error "Run this from a Python buffer"))
  (when (and dk/python-uv-root (not (dk/python--trusted-p)))
    (user-error "Untrusted uv workspace: %s" dk/python-uv-root))
  (unless (executable-find python-shell-interpreter)
    (user-error "Missing %s%s" python-shell-interpreter
                (if dk/python-uv-root " (run uv sync)" "")))
  (let ((default-directory (or dk/python-uv-root default-directory)))
    (compilation-start (mapconcat #'shell-quote-argument
                                  (cons python-shell-interpreter args) " ")
                       interactive-input)))

(defun dk/python-run-file (&optional debug)
  "Run the saved Python file, with a prefix argument DEBUG under pdb."
  (interactive "P")
  (unless buffer-file-name (user-error "No file to run"))
  (dk/python--run (append (when debug '("-m" "pdb")) (list buffer-file-name))
                  (and debug t)))

(defun dk/python-test ()
  "Run unittest discovery from the uv root or current script directory."
  (interactive)
  (let ((default-directory (or dk/python-uv-root default-directory)))
    (dk/python--run (append '("-m" "unittest" "discover")
                            (when (file-directory-p "tests") '("-s" "tests"))))))

;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;
;; Haskell -- haskell-mode by default, haskell-ts-mode on demand
;;
;; `major-mode-remap-alist' is the only lever: no entry means haskell-mode, an
;; entry means haskell-ts-mode.  `dk/haskell-toggle-ts' flips it for the whole
;; session; `M-x haskell-ts-mode' switches a single buffer, and a
;; `-*- mode: haskell-ts -*-' cookie pins one file for good.
(use-package haskell-mode
  :mode ("\\.hs\\'" . haskell-mode)
  :bind (:map haskell-mode-map
              ("C-c C-l" . haskell-process-load-file)    ; load this file into the repl
              ("C-c C-z" . haskell-interactive-switch)   ; jump to the repl buffer
              ("C-c C-t" . haskell-mode-show-type-at))   ; type of the thing at point
  ;; Start the repl as `cabal repl' rather than a bare ghci, so the project's
  ;; dependencies and extensions are in scope.
  :custom (haskell-process-type 'cabal-repl))

(use-package haskell-ts-mode
  :defer t
  :custom
  (haskell-ts-use-indent t)             ; nil upstream -- no indent rules at all
  :bind (:map haskell-ts-mode-map
              ;; Mirror the haskell-mode keys above where an equivalent exists.
              ;; This mode drives a bare ghci, not a cabal repl.
              ("C-c C-l" . haskell-ts-compile-region-and-go)
              ("C-c C-z" . dk/haskell-ts-run-repl)
              ("C-c C-t" . eldoc-doc-buffer))
  :config
  ;; Both Haskell packages define `run-haskell'.  Capture this package's
  ;; implementation, not an alias to the shared symbol that can be replaced.
  ;; `fboundp' alone is not enough: the `:bind' above has already made the
  ;; symbol an autoload for this file by the time `:config' runs, so it is
  ;; bound but still undefined.  Once a real function has been captured, a
  ;; reload after inf-haskell has replaced `run-haskell' must keep it.
  (unless (and (fboundp 'dk/haskell-ts-run-repl)
               (not (autoloadp (symbol-function 'dk/haskell-ts-run-repl))))
    (defalias 'dk/haskell-ts-run-repl (symbol-function 'run-haskell)
      "Start the tree-sitter mode's GHCi independently of classic Haskell's REPL."))
  (keymap-set haskell-ts-mode-map "C-c C-r" #'dk/haskell-ts-run-repl)
  ;; Loading this file prepends ("\\.hs\\'" . haskell-ts-mode) to
  ;; `auto-mode-alist' as soon as the grammar is ready, which would hijack .hs
  ;; the first time the package is touched.  Drop it -- the remap alist decides.
  (setq auto-mode-alist (delete '("\\.hs\\'" . haskell-ts-mode) auto-mode-alist))
  ;; Upstream binds C-c C-f to `haskell-ts-format'.  apheleia already formats
  ;; on save in trees with a fourmolu.yaml (`dk/apheleia-inhibit-p'), and
  ;; M-x apheleia-format-buffer covers the rest -- not worth a key.  (It used
  ;; to shadow the global `consult-find' as well; that binding has since moved
  ;; to C-c f, so dropping this line no longer costs anything but the clutter.)
  (keymap-unset haskell-ts-mode-map "C-c C-f" t))

(defun dk/haskell-toggle-ts ()
  "Toggle Haskell between `haskell-mode' and `haskell-ts-mode'.
Flips the remap for files opened later, and re-applies it to the Haskell
buffers already open."
  (interactive)
  (unless (treesit-ready-p 'haskell t)
    (user-error "No Haskell grammar -- run M-x dk/treesit-install-all"))
  (require 'haskell-ts-mode)
  (let ((on (eq (alist-get 'haskell-mode major-mode-remap-alist)
                'haskell-ts-mode)))
    (if on
        (setf (alist-get 'haskell-mode major-mode-remap-alist nil t) nil)
      (setf (alist-get 'haskell-mode major-mode-remap-alist) 'haskell-ts-mode))
    (dolist (buf (buffer-list))
      (with-current-buffer buf
        ;; haskell-ts-mode registers haskell-mode as a parent via
        ;; `derived-mode-add-parents', so this catches buffers in either mode.
        (when (derived-mode-p 'haskell-mode)
          (if on (haskell-mode) (haskell-ts-mode)))))
    (message "Haskell: %s" (if on "haskell-mode" "haskell-ts-mode"))))

;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;
;; Rust -- rustic owns .rs and drives eglot, so rust-mode gets no eglot hook.
;; `rust-mode-treesitter-derive' (dk-treesit.el) makes rust-mode derive from
;; `rust-ts-mode', and rustic-mode derives from rust-mode, so rustic buffers
;; are tree-sitter buffers without needing a remap entry.
;; rust-mode must not be demand-loaded: loading it re-adds ("\\.rs\\'" .
;; rust-mode) to `auto-mode-alist' ahead of rustic's own autoloaded entry, and
;; .rs then opens in rust-mode -- which meant rustic never loaded and its
;; `eglot-ensure' hook never ran.  rustic pulls rust-mode in as its parent.
(use-package rust-mode
  :defer t)

(use-package rustic
  :mode ("\\.rs\\'" . rustic-mode)
  :hook (rustic-mode . eglot-ensure)
  :init
  ;; The hook above is the single owner of Eglot startup.  Rustic otherwise
  ;; installs `rustic-setup-lsp', which calls `eglot-ensure' a second time.
  (setq rustic-lsp-setup-p nil)
  :custom
  ;; rustic would otherwise start lsp-mode, which is not installed here.
  (rustic-lsp-client 'eglot)
  ;; Formatting is apheleia's job (rust-ts-mode -> rustfmt).
  (rustic-format-trigger nil))

;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;
;; Go -- go-ts-mode is built in but ships no `auto-mode-alist' entry, so
;; dk-treesit.el adds one pointing straight at it.  The go-mode package used to
;; be installed for that single entry and nothing else: with .go mapped to
;; go-mode and go-mode remapped to go-ts-mode, `set-auto-mode' resolved the
;; remap before dispatching and the package was never actually loaded.  go.mod
;; would otherwise open in `m2-mode', which dk-treesit.el also fixes.
(use-package go-ts-mode
  :ensure nil                           ; built-in
  :defer t
  ;; The offset is the indentation step; `dk/go-ts-tab-width' sets
  ;; `tab-width' to match, so one level is one tab displayed 4 wide both
  ;; while typing and after gofmt.  What gofmt writes is unaffected.
  :hook (go-ts-mode . dk/go-ts-tab-width)
  :custom (go-ts-mode-indent-offset 4))

;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;
;; C / C++ -- c-ts-mode does NOT derive from c-mode, so anything that used to
;; hang off `c-mode-hook' has to be re-pointed at the ts modes.  Formatting is
;; apheleia's, gated on .clang-format or _clang-format by
;; `dk/apheleia-inhibit-p'.
(use-package c-ts-mode
  :ensure nil                           ; built-in
  :defer t
  ;; Indentation step for both c-ts-mode and c++-ts-mode.  The overall style
  ;; (brace placement and the rest) comes from `c-ts-mode-set-style'; only the
  ;; width is overridden here.
  :custom (c-ts-mode-indent-offset 4))

;; Not used for format-on-save -- apheleia calls the clang-format binary itself.
;; This is kept for the interactive commands (`clang-format-buffer',
;; `clang-format-region'), which is why it is never demand-loaded.
(use-package clang-format
  :defer t)

(provide 'dk-languages)
;;; dk-languages.el ends here
