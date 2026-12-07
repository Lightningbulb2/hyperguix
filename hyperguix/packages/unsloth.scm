;;; hyperguix --- Unsloth Desktop, running and training AI models locally
;;;
;;; The desktop app is built from source: a Tauri shell in Rust (crates in
;;; unsloth-crates.scm) around a React interface (npm tarballs in
;;; unsloth-npm.scm, see js-offline.scm).
;;;
;;; Its Python backend is not packaged.  On the first start the app runs
;;; upstream's install.sh, as it does everywhere, which puts Python, PyTorch
;;; with CUDA, llama.cpp and the rest into ~/.unsloth (several GB).  Those are
;;; prebuilt for conventional distributions, so they need
;;;   * the conventional dynamic loader, /lib64/ld-linux-x86-64.so.2, which
;;;     the operating system's services can provide (see the description);
;;;   * a few libraries, and the NVIDIA driver's, which the wrapper puts on
;;;     LD_LIBRARY_PATH.

(define-module (hyperguix packages unsloth)
  #:use-module (guix packages)
  #:use-module (guix gexp)
  #:use-module (guix git-download)
  #:use-module (guix build-system cargo)
  #:use-module (guix build-system glib-or-gtk)
  #:use-module ((guix licenses) #:prefix license:)
  #:use-module (gnu packages bash)
  #:use-module (gnu packages cmake)
  #:use-module (gnu packages compression)
  #:use-module (gnu packages curl)
  #:use-module (gnu packages freedesktop)
  #:use-module (gnu packages gcc)
  #:use-module (gnu packages glib)
  #:use-module (gnu packages gnome)
  #:use-module (gnu packages gstreamer)
  #:use-module (gnu packages gtk)
  #:use-module (gnu packages linux)
  #:use-module (gnu packages node)
  #:use-module (gnu packages perl)
  #:use-module (gnu packages pkg-config)
  #:use-module (gnu packages rust)
  #:use-module (gnu packages tls)
  #:use-module (gnu packages version-control)
  #:use-module (gnu packages virtualization)
  #:use-module (gnu packages vulkan)
  #:use-module (gnu packages webkit)
  #:use-module (hyperguix packages cargo-git)
  #:use-module (hyperguix packages js-offline)
  #:use-module (hyperguix packages unsloth-crates)
  #:use-module (hyperguix packages unsloth-npm))

;; The NVIDIA driver's libraries must match the running kernel module, so
;; they come from the system profile.  Only these names are linked, not the
;; whole directory, which would shadow every other library.
(define %unsloth-driver-libraries
  '("libcuda.so" "libcuda.so.1"
    "libnvidia-ml.so" "libnvidia-ml.so.1"
    "libnvidia-ptxjitcompiler.so.1"
    "libnvidia-encode.so.1" "libnvcuvid.so.1"))

(define-public unsloth
  (package
    (name "unsloth")
    (version "0.1.930-beta")
    (source
     (origin
       (method git-fetch)
       (uri (git-reference
             (url "https://github.com/unslothai/unsloth")
             (commit (string-append "v" version))))
       (file-name (git-file-name name version))
       (sha256
        (base32 "0n98ys2hs0q3550yvba5x841x6l5p25g2ns88rpnnbvy6v8psdwb"))))
    (build-system cargo-build-system)
    (arguments
     (list
      #:rust rust-1.97
      #:install-source? #f
      #:tests? #f                       ;they need a display and a backend
      #:imported-modules `(,@%cargo-build-system-modules
                           ,@%glib-or-gtk-build-system-modules)
      #:modules '((guix build cargo-build-system)
                  ((guix build glib-or-gtk-build-system) #:prefix gtk:)
                  (guix build utils)
                  (ice-9 match)
                  (ice-9 rdelim)
                  (ice-9 regex))
      #:phases
      #~(modify-phases %standard-phases
          #$@(fast-cargo-release-phases)
          #$@(cargo-progress-phases)
          (add-after 'unpack 'set-versions
            ;; What upstream's release workflow sets: the app's version, and
            ;; the version of the PyPI package the app installs.
            (lambda _
              (substitute* "studio/src-tauri/Cargo.toml"
                (("^version = \"[^\"]+\"")
                 (string-append "version = \"" #$version "\"")))
              (setenv "UNSLOTH_DESKTOP_BACKEND_VERSION"
                      (call-with-input-file "unsloth/_version.py"
                        (lambda (port)
                          (match:substring
                           (string-match "__version__ = \"([^\"]+)\""
                                         (read-string port))
                           1))))))
          (add-after 'set-versions 'use-store-paths
            (lambda _
              ;; Tauri looks for an app's files in /usr/lib/NAME.
              (substitute* "studio/src-tauri/src/install.rs"
                (("\\.resolve\\(name, tauri::path::BaseDirectory::Resource\\)" all)
                 (string-append all "\n            .map(|_| PathBuf::from(\""
                                #$output "/share/unsloth\").join(name))")))
              ;; "Run at login" and the unsloth:// handler record this
              ;; program, not its wrapper: go through the wrapper then.
              (substitute* "studio/src-tauri/src/main.rs"
                (("^fn main\\(\\) \\{" all)
                 (string-append all "
    if std::env::var_os(\"UNSLOTH_GUIX_WRAPPED\").is_none() {
        use std::os::unix::process::CommandExt;
        let error = std::process::Command::new(\"" #$output "/bin/unsloth-studio\")
            .args(std::env::args_os().skip(1))
            .exec();
        eprintln!(\"cannot start the wrapper: {error}\");
    }")))))
          (add-after 'use-store-paths 'keep-shell-profiles
            ;; The installer adds ~/.local/bin to ~/.profile and others,
            ;; which Guix Home manages.  The app doesn't need it.
            (lambda _
              (substitute* "install.sh"
                (("^_persist_(login|fish)_path_dir\\(\\) \\{" all)
                 (string-append all "\n    return 0  # Guix")))))
          (add-after 'keep-shell-profiles 'check-patches
            ;; `substitute*' is silent when nothing matches.
            (lambda _
              (for-each
               (match-lambda
                 ((file text)
                  (invoke "grep" "-qF" text file)))
               `(("install.sh" "return 0  # Guix")
                 ("studio/src-tauri/Cargo.toml"
                  ,(string-append "version = \"" #$version "\""))
                 ("studio/src-tauri/src/install.rs"
                  ,(string-append #$output "/share/unsloth"))
                 ("studio/src-tauri/src/main.rs" "UNSLOTH_GUIX_WRAPPED")))))
          (add-after 'check-patches 'build-frontend
            (lambda _
              (setenv "HOME" (string-append (getcwd) "/.home"))
              (setenv "npm_config_cache" (string-append (getcwd) "/.npm-cache"))
              (with-directory-excursion "studio/frontend"
                (let ((registry #$(start-offline-npm-registry
                                   (offline-npm-registry
                                    "unsloth" unsloth-npm-tarballs))))
                  (invoke "npm" "ci" "--ignore-scripts" "--no-audit" "--no-fund")
                  (kill registry SIGTERM))
                ;; package.json's "build" without the type check.
                (invoke "node" "node_modules/vite/bin/vite.js" "build"))))
          (add-after 'build-frontend 'enter-tauri-dir
            (lambda _ (chdir "studio/src-tauri")))
          (replace 'build
            (lambda _
              (invoke "cargo" "build" "--offline" "--release")))
          (replace 'install
            (lambda _
              (let ((bin (string-append #$output "/bin"))
                    (share (string-append #$output "/share"))
                    (driver (string-append #$output "/share/unsloth/driver")))
                (install-file
                 (match (filter (lambda (file)
                                  (string-suffix? "/release/unsloth-studio" file))
                                (find-files "target" "^unsloth-studio$"))
                   ((program _ ...) program))
                 bin)
                (install-file "../../install.sh"
                              (string-append share "/unsloth"))
                (for-each
                 (lambda (icon)
                   (let ((dir (string-append share "/icons/hicolor/"
                                             (basename icon ".png") "/apps")))
                     (mkdir-p dir)
                     (copy-file icon (string-append dir "/unsloth-studio.png"))))
                 (find-files "icons/linux" "^[0-9]+x[0-9]+\\.png$"))
                (mkdir-p driver)
                (for-each
                 (lambda (library)
                   (symlink (string-append "/run/current-system/profile/lib/"
                                           library)
                            (string-append driver "/" library)))
                 '#$%unsloth-driver-libraries)
                (mkdir-p (string-append share "/applications"))
                (call-with-output-file
                    (string-append share "/applications/unsloth-studio.desktop")
                  (lambda (port)
                    (format port "[Desktop Entry]
Type=Application
Name=Unsloth
Comment=Run and train AI models locally
Exec=~a/unsloth-studio %u
Icon=unsloth-studio
Terminal=false
Categories=Development;Science;
MimeType=x-scheme-handler/unsloth;
StartupWMClass=unsloth-studio
" bin))))))
          (add-after 'install 'glib-or-gtk-wrap
            (assoc-ref gtk:%standard-phases 'glib-or-gtk-wrap))
          (add-after 'glib-or-gtk-wrap 'wrap-program
            (lambda* (#:key inputs #:allow-other-keys)
              (wrap-program (string-append #$output "/bin/unsloth-studio")
                '("UNSLOTH_GUIX_WRAPPED" = ("1"))
                '("UV_NO_MODIFY_PATH" = ("1")) ;see keep-shell-profiles
                `("GST_PLUGIN_SYSTEM_PATH" ":" suffix
                  ,(search-path-as-list '("lib/gstreamer-1.0")
                                        (map cdr inputs)))
                ;; For the backend's prebuilt programs and wheels; the tray
                ;; icon also dlopen()s libappindicator3.
                `("LD_LIBRARY_PATH" ":" suffix
                  (,(string-append (ungexp gcc "lib") "/lib")
                   ,#$(file-append zlib "/lib")
                   ,#$(file-append openssl "/lib") ;llama.cpp's server
                   ,#$(file-append vulkan-loader "/lib")
                   ,#$(file-append libappindicator "/lib")
                   ,(string-append #$output "/share/unsloth/driver")))
                ;; install.sh downloads with curl; git and bubblewrap are
                ;; optional (faster training kernels, sandboxed tools).
                `("PATH" ":" suffix
                  ,(map (lambda (command)
                          (dirname (search-input-file
                                    inputs (string-append "bin/" command))))
                        '("bash" "bwrap" "curl" "git" "xdg-open")))))))))
    (native-inputs (list cmake-minimal node-lts perl pkg-config))
    (inputs
     (append
      (list bash-minimal
            bubblewrap
            curl
            dbus
            git-minimal
            glib-networking
            gsettings-desktop-schemas
            gst-plugins-base
            gst-plugins-good
            gstreamer
            gtk+
            libappindicator
            librsvg
            openssl
            vulkan-loader
            webkitgtk-for-gtk3
            xdg-utils
            zlib)
      unsloth-cargo-inputs))
    (supported-systems '("x86_64-linux"))
    (home-page "https://unsloth.ai")
    (synopsis "Run and train AI models locally")
    (description
     "Unsloth Desktop is an application for running and fine-tuning language,
image and audio models on your own computer, with chat, tool calling, dataset
preparation and an OpenAI-compatible server.

On its first start it downloads its Python backend (Python, PyTorch,
llama.cpp and more, several gigabytes) into @file{~/.unsloth}.  These prebuilt
programs need the conventional dynamic loader path, which Guix System can
provide with @code{(extra-special-file \"/lib64/ld-linux-x86-64.so.2\"
(file-append glibc \"/lib/ld-linux-x86-64.so.2\"))} in the operating system's
services.")
    ;; The app and its backend ("studio") are AGPL, the rest Apache.
    (license (list license:agpl3 license:asl2.0))))
