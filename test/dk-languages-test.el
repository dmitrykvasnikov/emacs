;;; dk-languages-test.el --- Python configuration after init -*- lexical-binding: t; -*-
(require 'ert)
(require 'ert-x)
(require 'eglot)
(require 'python)

(ert-deftest dk/python-trailing-whitespace-skips-blank-lines ()
  (dolist (mode (if (treesit-ready-p 'python t)
                    '(python-mode python-ts-mode)
                  '(python-mode)))
    (with-temp-buffer
      (insert "def f():\n    pass \t\n \t \n    # comment  \n")
      (funcall mode)
      (font-lock-ensure)
      (should-not show-trailing-whitespace)
      (goto-char (point-min))
      (forward-line 1)
      (should-not (memq 'trailing-whitespace
                        (ensure-list (get-text-property (point) 'face))))
      (end-of-line)
      (should (memq 'trailing-whitespace
                    (ensure-list (get-text-property (1- (point)) 'face))))
      (forward-line 1)
      (should-not (memq 'trailing-whitespace
                        (ensure-list (get-text-property (point) 'face))))
      (forward-line 1)
      (end-of-line)
      (should (memq 'trailing-whitespace
                    (ensure-list (get-text-property (1- (point)) 'face)))))))

(defun dk/test-python-project (root &rest tools)
  "Create a nested source file and inert TOOLS in a locked workspace at ROOT."
  (let ((default-directory root))
    (make-directory "pkg/src" t)
    (with-temp-file "uv.lock")
    (with-temp-file "pkg/pyproject.toml")
    (dolist (tool tools)
      (let ((path (concat ".venv/bin/" tool)))
        (make-directory ".venv/bin" t)
        (with-temp-file path (insert "#!/bin/sh\nexit 1\n"))
        (set-file-modes path #o700)))
    (with-temp-file "pkg/src/main.py" (insert "def f():\n    return 1\n"))
    (expand-file-name "pkg/src/main.py")))

(defmacro dk/test-with-python-file (file &rest body)
  "Visit disposable FILE, run BODY in its buffer and close it afterwards."
  (declare (indent 1))
  `(with-current-buffer (find-file-noselect ,file)
     (unwind-protect (progn ,@body)
       (kill-buffer (current-buffer)))))

(ert-deftest dk/python-uv-root-respects-git-and-workspace-boundaries ()
  (ert-with-temp-directory root
    (let ((dir (file-name-directory (dk/test-python-project root))))
      (should (equal (dk/python-find-uv-root dir) (file-truename root)))
      (make-directory (expand-file-name "pkg/.git" root))
      (should-not (dk/python-find-uv-root dir))
      (with-temp-file (expand-file-name "pkg/uv.lock" root))
      (should (equal (dk/python-find-uv-root dir)
                     (file-truename (expand-file-name "pkg/" root)))))))

(ert-deftest dk/python-standalone-keeps-default-interpreter ()
  (ert-with-temp-directory root
    (let ((file (expand-file-name "script.py" root)))
      (make-directory (expand-file-name ".git" root))
      (with-temp-file file (insert "print(42)\n"))
      (dk/test-with-python-file file
        (should-not dk/python-uv-root)
        (should (equal python-shell-interpreter
                       (default-value 'python-shell-interpreter)))
        (should-not (local-variable-p 'eglot-server-programs))
        (should-not (local-variable-p 'apheleia-formatters))))))

(ert-deftest dk/python-uv-runs-tests-from-root-with-quoted-interpreter ()
  (ert-with-temp-directory temp
    (let* ((root (file-truename (expand-file-name "has spaces/" temp)))
           (trusted-content (list (abbreviate-file-name root)))
           (file (dk/test-python-project root "python")))
      (make-directory (expand-file-name "tests" root))
      (dk/test-with-python-file file
        (cl-letf (((symbol-function 'compilation-start)
                   (lambda (command &rest _) (list default-directory command))))
          (should (equal (dk/python-test)
                         (list root
                               (concat (shell-quote-argument python-shell-interpreter)
                                       " -m unittest discover -s tests")))))))))

(ert-deftest dk/python-uv-isolates-same-named-projects ()
  (ert-with-temp-directory temp
    (let ((path (getenv "PATH"))
          (original-exec-path exec-path)
          (trusted-content (list (abbreviate-file-name (file-truename temp))))
          (dk/python-global-pylsp nil)
          names)
      (dolist (dir '("a/project/" "b/project/"))
        (let* ((root (file-truename (expand-file-name dir temp)))
               (file (dk/test-python-project root "python" "pylsp" "black"))
               (bin (concat root ".venv/bin/"))
               (starts 0))
          (cl-letf (((symbol-function 'eglot-ensure) (lambda () (cl-incf starts))))
            (dk/test-with-python-file file
              (should (= starts 1))
              (should (equal python-shell-interpreter (concat bin "python")))
              (should (equal python-interpreter python-shell-interpreter))
              (should-not (member python-shell-buffer-name names))
              (push python-shell-buffer-name names)
              (should (equal (dk/python--pylsp nil) (list (concat bin "pylsp"))))
              (should (equal (car (alist-get 'black apheleia-formatters))
                             (concat bin "black")))
              (should-not (memq 'python-flymake flymake-diagnostic-functions))
              (should-not (dk/python--eglot-project default-directory))
              (let ((eglot-lsp-context t))
                (should (equal root (project-root (project-current)))))))))
      (should (equal (getenv "PATH") path))
      (should (equal exec-path original-exec-path)))))

(ert-deftest dk/python-uv-requires-workspace-trust ()
  (ert-with-temp-directory root
    (let* ((file (dk/test-python-project root "python" "black" "pylsp"))
           (trusted-content (list (abbreviate-file-name (file-truename file)))))
      (cl-letf (((symbol-function 'eglot-ensure) (lambda () (ert-fail "Started Eglot"))))
        (dk/test-with-python-file file
          (should (trusted-content-p))
          (should-not (executable-find python-shell-interpreter))
          (should-not apheleia-mode)
          (should-error (dk/python--pylsp nil) :type 'user-error)
          (should-error (dk/python-run-file) :type 'user-error))))))

(ert-deftest dk/python-uv-offers-to-save-workspace-trust-once ()
  (ert-with-temp-directory temp
    (let* ((existing (list (abbreviate-file-name (expand-file-name "existing/" temp))))
           (trusted-content existing)
           (dk/project--trust-prompted-roots nil)
           (dk/python-global-pylsp nil)
           (accepted-root (file-name-as-directory (expand-file-name "yes" temp)))
           (declined-root (file-name-as-directory (expand-file-name "no" temp)))
           (accepted-file (dk/test-python-project accepted-root "python" "pylsp" "black"))
           (declined-file (dk/test-python-project declined-root "python" "pylsp" "black"))
           (starts 0)
           (prompts 0)
           (saves 0)
           answer)
      (cl-letf (((symbol-function 'y-or-n-p)
                 (lambda (_prompt) (cl-incf prompts) answer))
                ((symbol-function 'customize-save-variable)
                 (lambda (variable value)
                   (should (eq variable 'trusted-content))
                   (setq trusted-content value)
                   (cl-incf saves)))
                ((symbol-function 'eglot-ensure) (lambda () (cl-incf starts))))
        (let ((noninteractive nil))
          (dotimes (_ 2)
            (dk/test-with-python-file declined-file
              (should-not (dk/python--trusted-p))))
          (should (= prompts 1))
          (should (= saves 0))
          (should (= starts 0))
          (setq answer t)
          (dk/test-with-python-file accepted-file
            (should (dk/python--trusted-p)))
          (should (= prompts 2))
          (should (= saves 1))
          (should (= starts 1))
          (should (equal trusted-content
                         (cons (abbreviate-file-name accepted-root) existing))))))))

(ert-deftest dk/python-uv-missing-tools-never-use-path ()
  (ert-with-temp-directory temp
    (let ((trusted-content (list (abbreviate-file-name (file-truename temp))))
          (dk/python-global-pylsp nil)
          (dk/python-global-black nil))
      (dolist (tool '(nil "black" "pylsp"))
        (let* ((root (expand-file-name (format "%s/" tool) temp))
               (file (apply #'dk/test-python-project root
                            (when tool (list "python" tool))))
               started)
          (cl-letf (((symbol-function 'eglot-ensure) (lambda () (setq started t))))
            (dk/test-with-python-file file
              (should (eq started (equal tool "pylsp")))
              (unless started (should-error (dk/python--pylsp nil) :type 'user-error))
              (unless (equal tool "black")
                (should-not apheleia-mode)
                (should-not (alist-get 'black apheleia-formatters)))
              (unless tool
                (should-error (dk/python-test) :type 'user-error)
                (should-not (file-exists-p (expand-file-name ".venv" root)))))))))))

(ert-deftest dk/python-uv-prefers-local-black-and-falls-back-to-shared-black ()
  (ert-with-temp-directory temp
    (let* ((root (file-name-as-directory (file-truename temp)))
           (trusted-content (list (abbreviate-file-name root)))
           (file (dk/test-python-project root "python" "black"))
           (local-black (expand-file-name ".venv/bin/black" root))
           (dk/python-global-black (expand-file-name "shared-black" root))
           (dk/python-global-pylsp nil))
      (write-region "#!/bin/sh\n" nil dk/python-global-black nil 'silent)
      (set-file-modes dk/python-global-black #o700)
      (dk/test-with-python-file file
        (should (equal (car (alist-get 'black apheleia-formatters)) local-black)))
      (delete-file local-black)
      (dk/test-with-python-file file
        (should apheleia-mode)
        (should (equal (car (alist-get 'black apheleia-formatters))
                       dk/python-global-black)))
      (delete-file dk/python-global-black)
      (dk/test-with-python-file file
        (should-not apheleia-mode)
        (should-not (alist-get 'black apheleia-formatters))))))

(ert-deftest dk/python-uv-uses-shared-pylsp-with-workspace-venv ()
  (ert-with-temp-directory temp
    (let* ((root (file-name-as-directory (file-truename temp)))
           (trusted-content (list (abbreviate-file-name root)))
           (file (dk/test-python-project root "python"))
           (dk/python-global-pylsp (expand-file-name "shared-pylsp" root))
           started)
      (write-region "#!/bin/sh\n" nil dk/python-global-pylsp nil 'silent)
      (set-file-modes dk/python-global-pylsp #o700)
      (cl-letf (((symbol-function 'eglot-ensure) (lambda () (setq started t))))
        (dk/test-with-python-file file
          (should started)
          (should (equal (dk/python--pylsp nil)
                         (list "env" (concat "VIRTUAL_ENV=" root ".venv")
                               dk/python-global-pylsp))))))))
