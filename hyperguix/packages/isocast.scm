;;; hyperguix --- Isocast, a screen recorder that records every
;;; source as its own file
;;;
;;; A Rust workspace: the engine (isocastd) and its VST2 plug-in host, its
;;; media helper, the CLI, the app (isocast-rune, drawn with Anomaly's Rune
;;; toolkit on wgpu, installed as isocast-ui) and the WebKitGTK helper for
;;; browser sources, the same programs as upstream's Arch PKGBUILD.  Its
;;; crates.io and git dependencies come from isocast-crates.scm.
;;;
;;; At run time OpenH264 (libopenh264.so.8, the app's software decoder),
;;; PipeWire (upstream's pipewire-sys resolves it with dlopen()) and the
;;; windowing and GPU libraries are dlopen()ed, so they are added to RUNPATH;
;;; GStreamer finds its plugins through the wrapper.

(define-module (hyperguix packages isocast)
  #:use-module (guix packages)
  #:use-module (guix gexp)
  #:use-module (guix git-download)
  #:use-module (guix build-system cargo)
  #:use-module ((guix licenses) #:prefix license:)
  #:use-module (gnu packages)
  #:use-module (gnu packages admin)
  #:use-module (gnu packages audio)
  #:use-module (gnu packages cmake)
  #:use-module (gnu packages compression)
  #:use-module (gnu packages elf)
  #:use-module (gnu packages fontutils)
  #:use-module (gnu packages freedesktop)
  #:use-module (gnu packages gl)
  #:use-module (gnu packages glib)
  #:use-module (gnu packages gnome)
  #:use-module (gnu packages gstreamer)
  #:use-module (gnu packages gtk)
  #:use-module (gnu packages icu4c)
  #:use-module (gnu packages image)
  #:use-module (gnu packages linux)
  #:use-module (gnu packages llvm)
  #:use-module (gnu packages pkg-config)
  #:use-module (gnu packages python)
  #:use-module (gnu packages rust)
  #:use-module (gnu packages tls)
  #:use-module (gnu packages video)
  #:use-module (gnu packages vulkan)
  #:use-module (gnu packages webkit)
  #:use-module (gnu packages xdisorg)
  #:use-module (gnu packages xiph)
  #:use-module (gnu packages xml)
  #:use-module (gnu packages xorg)
  #:use-module (hyperguix packages cargo-git)
  #:use-module (hyperguix packages isocast-crates))

;; Libraries dlopen()ed at run time; added to RUNPATH.
(define %isocast-runtime-libraries
  (list libx11 libxcb libxcursor libxi libxrandr libxkbcommon mesa
        openh264 pipewire vulkan-loader wayland))

(define-public isocast
  (let ((commit "bdb6d64d0d510e5e4424b1f7a9e37ea217b0b0c9")
        (revision "0")
        (base-version "0.0.16")
        (binaries '("isocast" "isocastd" "isocast-ui" "isocast-browser"
                    "isocast-media" "isocast-vst2")))
    (package
      (name "isocast")
      (version (git-version base-version revision commit))
      (source
       (origin
         (method git-fetch)
         (uri (git-reference
               (url "https://github.com/anomalyco/isocast")
               (commit commit)))
         (file-name (git-file-name name version))
         (sha256
          (base32 "0h2y965nh8wl9jpqi7aw3f8mfiiw1znirycgb6xaqp1j4psaw3lz"))
         (patches
          (list
           ;; Settings in $XDG_CONFIG_HOME, logs in $XDG_STATE_HOME.
           (local-file "aux-files/isocast-xdg-folders.patch")
           ;; Screen capture on COSMIC, whose portal offers one fixed rate.
           (local-file "aux-files/isocast-any-capture-rate.patch")))))
      (build-system cargo-build-system)
      (arguments
       (list
        #:rust rust-1.97
        #:install-source? #f
        ;; The test suites need a GPU, a display and capture devices.
        #:tests? #f
        #:cargo-build-flags
        ''("--release"
           "--package" "isocast-media" "--package" "isocast-cli"
           "--package" "isocast-daemon" "--package" "isocast-rune"
           "--package" "isocast-browser")
        #:modules '((guix build cargo-build-system)
                    (guix build utils)
                    (ice-9 match))
        #:phases
        #~(modify-phases %standard-phases
            #$@(vendor-git-crates-phases isocast-git-crates
                                         #:in-checkouts? #t)
            #$@(fast-cargo-release-phases)
            #$@(cargo-progress-phases)
            (add-after 'vendor-git-crates-in-checkouts 'rune-for-rust-1.98
              ;; Rune pins Rust 1.99, Guix has 1.98: Option::map_or_default
              ;; is the one newer call it makes.
              (lambda _
                (let ((file (string-append "guix-vendor/rune-0.0.1-git/src/"
                                           "runtime/scroll/drag_edge.rs")))
                  (substitute* file
                    (("\\.map_or_default\\(\\|\\(px, py\\)\\| self\\.drag_edges_at\\(px, py\\)\\);")
                     ".map(|(px, py)| self.drag_edges_at(px, py)).unwrap_or_default();"))
                  (when (string-contains (call-with-input-file file
                                           (@ (ice-9 textual-ports)
                                              get-string-all))
                                         "map_or_default")
                    (error "rune-for-rust-1.98: the pattern no longer matches")))))
            (add-after 'unpack 'use-system-opus
              (lambda _
                ;; The bundled libopus is built with cmake; link Guix's.
                (substitute* '("crates/isocast-daemon/Cargo.toml"
                               "crates/isocast-engine/Cargo.toml")
                  (("(opus2 = \\{ version = \"=0.4.0\"), features = \\[\"bundled\"\\]"
                    _ head)
                   head))))
            (add-before 'build 'find-libclang
              ;; For bindgen (pipewire-sys and others).
              (lambda* (#:key inputs #:allow-other-keys)
                (setenv "LIBCLANG_PATH"
                        (dirname (search-input-file inputs
                                                    "lib/libclang.so")))))
            (add-before 'build 'set-build-info
              (lambda _
                ;; Upstream's build scripts read these from .git, which a
                ;; Guix checkout lacks.
                (setenv "ISOCAST_GIT_SHA" #$commit)
                (setenv "VERGEN_GIT_SHA" #$commit)))
            (replace 'install
              (lambda _
                (let* ((bin (string-append #$output "/bin"))
                       (share (string-append #$output "/share"))
                       (doc (string-append share "/doc/isocast-"
                                           #$(package-version this-package))))
                  ;; As packaging/arch/PKGBUILD does: the app is
                  ;; isocast-rune (scripts/native-app-target.sh), which the
                  ;; launchers and the .desktop file call isocast-ui.
                  (for-each (lambda (program)
                              (install-file
                               (string-append "target/release/" program)
                               bin))
                            (delete "isocast-ui" '#$binaries))
                  (copy-file "target/release/isocast-rune"
                             (string-append bin "/isocast-ui"))
                  (install-file "packaging/linux/dev.isocast.Isocast.desktop"
                                (string-append share "/applications"))
                  (copy-recursively "packaging/linux/icons/hicolor"
                                    (string-append share "/icons/hicolor"))
                  (for-each (lambda (file) (install-file file doc))
                            '("README.md" "LICENSE-MIT" "LICENSE-APACHE"
                              "THIRD_PARTY_NOTICES"
                              "packaging/linux/CISCO_H264_LICENSE.txt")))))
            (add-after 'install 'add-dlopen-runpath
              (lambda _
                (let ((runpath
                       (string-join
                        (list #$@(map (lambda (lib) (file-append lib "/lib"))
                                      %isocast-runtime-libraries))
                        ":")))
                  (for-each
                   (lambda (program)
                     (invoke "patchelf" "--add-rpath" runpath
                             (string-append #$output "/bin/" program)))
                   '#$binaries))))
            (add-after 'add-dlopen-runpath 'wrap-programs
              (lambda _
                ;; The programs find one another next to their own
                ;; executable, so the wrappers stay in bin/ beside them.
                (let ((gst (getenv "GST_PLUGIN_SYSTEM_PATH")))
                  (for-each
                   (lambda (program)
                     (wrap-program (string-append #$output "/bin/" program)
                       `("GST_PLUGIN_SYSTEM_PATH" ":" prefix (,gst))))
                   '#$binaries)))))))
      (native-inputs
       ;; cmake: libxaac-sys builds its bundled libxaac (not in Guix).
       ;; python: the vendor-git-crates phase.
       (list clang cmake-minimal patchelf pkg-config python))
      (inputs
       (append
        (list alsa-lib
              eudev
              expat
              fontconfig
              freetype
              gst-libav
              gst-plugins-bad            ;AV1 decoding (isocast doctor)
              gst-plugins-base
              gst-plugins-good
              gstreamer
              gtk
              harfbuzz
              icu4c
              libdrm
              libinput
              libjpeg-turbo
              libpng
              libseat
              libwebp
              openssl
              opus
              vulkan-headers
              webkitgtk
              zlib)
        %isocast-runtime-libraries
        isocast-cargo-inputs))
      (supported-systems '("x86_64-linux" "aarch64-linux"))
      (home-page "https://isocast.com")
      (synopsis "Screen recorder and streaming app that records every source")
      (description
       "Isocast records and streams like OBS Studio, with scenes, sources,
transitions and an audio mixer, and also saves each screen, window and camera
as its own full-quality file (ISO recording), all on one clock.  It imports
OBS scene collections, answers obs-websocket clients, streams to several
RTMP destinations at once and has a replay buffer and a virtual camera.  The
@command{isocast} command and an MCP server drive the same engine as the
app.")
      (license (list license:expat license:asl2.0)))))
