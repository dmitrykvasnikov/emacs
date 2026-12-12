;;; dk-functions-test.el --- Configuration regressions -*- lexical-binding: t; -*-
(require 'ert)
(require 'cl-lib)
(require 'dk-functions)
(require 'savehist)
(require 'warnings)
(defvar go-ts-mode-hook)
(defvar dk/eglot-connecting-server)

(ert-deftest dk/savehist-preserves-live-kill-ring ()
  (let* ((savehist-file (make-temp-file "dk-savehist-"))
         (savehist-additional-variables '(kill-ring))
         (savehist-save-minibuffer-history nil)
         (savehist-minibuffer-history-variables nil)
         (savehist-last-checksum nil)
         (savehist-mode t)
         (handler (list (lambda (text) (insert (upcase text)))))
         (entry (propertize "fixture" 'yank-handler handler 'face 'bold))
         (ring (list "newer" entry))
         (tail (cdr ring))
         (kill-ring ring)
         (kill-ring-yank-pointer tail)
         (advised (advice-member-p #'dk/savehist-with-plain-kill-ring
                                  'savehist-save)))
    (unwind-protect
        (cl-labels ((check-live-ring ()
                      (should (eq kill-ring ring))
                      (should (eq kill-ring-yank-pointer (cdr kill-ring)))
                      (should (eq kill-ring-yank-pointer tail))
                      (should (eq (car tail) entry))
                      (should (eq (get-text-property 0 'yank-handler entry)
                                  handler))))
          (unless advised
            (advice-add 'savehist-save :around #'dk/savehist-with-plain-kill-ring))
          (call-interactively #'savehist-save)
          (check-live-ring)
          (let (kill-ring)
            (load savehist-file nil t t)
            (should (equal-including-properties kill-ring
                                               '("newer" "fixture"))))
          ;; The parent of this target is a regular file, so writing fails.
          (let ((savehist-file (concat savehist-file "/unwritable"))
                (savehist-last-checksum nil))
            (condition-case nil
                (savehist-autosave)
              (file-error nil))
            (check-live-ring))
          (with-temp-buffer
            (let ((interprogram-paste-function nil))
              (call-interactively #'yank)
              (should (equal (buffer-string) "FIXTURE")))))
      (unless advised
        (advice-remove 'savehist-save #'dk/savehist-with-plain-kill-ring))
      (delete-file savehist-file))))

(ert-deftest dk/xref-disconnected-allows-fallback ()
  (with-temp-buffer
    (setq buffer-file-name "/tmp/example.go" major-mode 'go-ts-mode)
    (let ((go-ts-mode-hook '(eglot-ensure))
          (dk/eglot-connect-wait 0))
      (should-not (dk/xref-wait-for-eglot)))))

(ert-deftest dk/xref-waits-only-for-live-starting-server ()
  (with-temp-buffer
    (let ((dk/eglot-connecting-server 'server)
          (dk/eglot-connect-wait 1)
          (managed nil))
      (cl-letf (((symbol-function 'jsonrpc-running-p) (lambda (_) t))
                ((symbol-function 'dk/eglot-managed-p) (lambda () managed))
                ((symbol-function 'accept-process-output)
                 (lambda (&rest _) (setq managed t))))
        (dk/xref-wait-for-eglot)
        (should managed)))))

(ert-deftest dk/treesit-missing-grammars-preserve-classic-modes ()
  (let* ((variables '(major-mode-remap-alist auto-mode-alist
                      treesit-auto-install-grammar treesit-language-source-alist
                      treesit-font-lock-level rust-mode-treesitter-derive))
         (before (mapcar (lambda (variable)
                           (cons variable
                                 (and (boundp variable)
                                      (cons t (symbol-value variable)))))
                         variables))
         (warnings nil)
         (display-warning-function
          (symbol-function 'display-warning)))
    (unwind-protect
        (progn
          (cl-letf (((symbol-function 'treesit-language-available-p)
                     (lambda (&rest _) nil))
                    ((symbol-function 'display-warning)
                     (lambda (type message &optional level buffer-name)
                       (if (eq type 'dk-treesit)
                           (push (list type message level) warnings)
                         (funcall display-warning-function
                                  type message level buffer-name)))))
            ;; Requiring the module a second time must still exercise its setup.
            (let ((features (delq 'dk-treesit (copy-sequence features))))
              (load "dk-treesit" nil t))
            (should-not (alist-get 'c-mode major-mode-remap-alist))
            (should-not rust-mode-treesitter-derive)
            (should (eq treesit-auto-install-grammar 'never))
            (should (= (length warnings) 1))
            (should (string-match-p "Tree-sitter grammars missing:"
                                    (cadar warnings)))
            (should (eq (caddar warnings) :warning)))
          ;; A subsequent setup with available grammars still selects TS modes.
          (let ((features (delq 'dk-treesit (copy-sequence features))))
            (cl-letf (((symbol-function 'treesit-language-available-p)
                       (lambda (_language) t))
                      ((symbol-function 'display-warning)
                       (lambda (type message &optional level buffer-name)
                         (funcall display-warning-function
                                  type message level buffer-name))))
              (load "dk-treesit" nil t)
              (should (eq (alist-get 'c-mode major-mode-remap-alist)
                          'c-ts-mode)))))
      (dolist (entry before)
        (if (cdr entry)
            (set (car entry) (cdr (cdr entry)))
          (makunbound (car entry))))
      (dolist (entry before)
        (should (eq (boundp (car entry)) (and (cdr entry) t)))
        (when (cdr entry)
          (should (equal (symbol-value (car entry)) (cdr (cdr entry)))))))))
