;;; hyperguix --- Discord Phoenix, Discord's native client in Rust
;;;
;;; The alpha build Discord's own CDN serves for its "development" channel,
;;; repackaged: a brotli-compressed tar with one big executable (the GPUI
;;; interface), helpers for calls and video, and a Chromium (CEF) for the few
;;; pages that need a browser.  Nothing is built from source.
;;;
;;; Upstream's layout is kept under opt/discord-phoenix, because the program
;;; looks for its helpers relative to itself.  The executables are only given
;;; Guix's dynamic loader and a RUNPATH; bin/discord-phoenix starts them.
;;;
;;; Updating: the newest version and its SHA-256 are in
;;; https://updates.discord.com/distributions/phoenix/manifests/latest?channel=development&platform=linux&arch=x64

(define-module (hyperguix packages discord-phoenix)
  #:use-module (guix packages)
  #:use-module (guix gexp)
  #:use-module (guix download)
  #:use-module (guix build-system gnu)
  #:use-module ((nonguix licenses) #:prefix license:)
  #:use-module (gnu packages base)
  #:use-module (gnu packages bash)
  #:use-module (gnu packages compression)
  #:use-module (gnu packages cups)
  #:use-module (gnu packages elf)
  #:use-module (gnu packages fontutils)
  #:use-module (gnu packages freedesktop)
  #:use-module (gnu packages gcc)
  #:use-module (gnu packages gl)
  #:use-module (gnu packages glib)
  #:use-module (gnu packages gtk)
  #:use-module (gnu packages linux)
  #:use-module (gnu packages nss)
  #:use-module (gnu packages pulseaudio)
  #:use-module (gnu packages video)
  #:use-module (gnu packages vulkan)
  #:use-module (gnu packages xdisorg)
  #:use-module (gnu packages xml)
  #:use-module (gnu packages xorg))

;; Linked or dlopen()ed by the client, its helpers or CEF.
(define %discord-phoenix-libraries
  (list alsa-lib at-spi2-core cairo cups dbus eudev expat fontconfig glib
        libva libx11 libxcb libxcomposite libxdamage libxext libxfixes
        libxkbcommon libxrandr mesa nspr pango pipewire pulseaudio vulkan-loader
        wayland))

(define-public discord-phoenix
  (package
    (name "discord-phoenix")
    (version "2.0.2")
    (source
     (origin
       (method url-fetch)
       (uri (string-append "https://development.dl2.discordapp.net/distro/"
                           "phoenix/development/linux/x64/" version
                           "/full.distro"))
       (file-name (string-append "discord-phoenix-" version ".distro"))
       (sha256
        (base32 "117hiy4879kyj9ninxgdfjc7pcwqvxsk96rl61q59jywkd3yd2an"))))
    (build-system gnu-build-system)
    (arguments
     (list
      #:tests? #f
      #:strip-binaries? #f              ;as shipped
      #:substitutable? #f
      #:phases
      #~(modify-phases %standard-phases
          (replace 'unpack
            (lambda* (#:key source #:allow-other-keys)
              (invoke "sh" "-c"
                      (string-append "brotli -dc " source " | tar xf -"))
              (chdir "files")))
          (delete 'configure)
          (delete 'build)
          (replace 'install
            (lambda _
              (let ((app (string-append #$output "/opt/discord-phoenix"))
                    (share (string-append #$output "/share")))
                (copy-recursively "share" share)
                (for-each (lambda (dir)
                            (copy-recursively dir (string-append app "/" dir)))
                          '("bin" "lib")))))
          (add-after 'install 'patch-elf
            (lambda* (#:key inputs #:allow-other-keys)
              (let* ((ld.so (search-input-file inputs
                                               "lib/ld-linux-x86-64.so.2"))
                     (libraries
                      (string-join
                       (list #$@(map (lambda (lib) (file-append lib "/lib"))
                                     %discord-phoenix-libraries)
                             #$(file-append nss "/lib/nss")
                             (dirname (search-input-file
                                       inputs "lib/libstdc++.so.6"))
                             (dirname ld.so)
                             ;; NVIDIA's encoder and CUDA, when the system
                             ;; has them: they must match its kernel module.
                             "/run/current-system/profile/lib")
                       ":")))
                (for-each
                 (lambda (file)
                   (when (elf-file? file)
                     (when (zero? (system* "patchelf" "--print-interpreter"
                                           file))
                       (invoke "patchelf" "--set-interpreter" ld.so file))
                     ;; RPATH, not RUNPATH: it also covers the libraries of
                     ;; what the programs load from elsewhere, such as
                     ;; Cisco's OpenH264, which Discord downloads.
                     (invoke "patchelf" "--force-rpath" "--set-rpath"
                             (string-append
                              "$ORIGIN:$ORIGIN/../lib/discord-phoenix:"
                              libraries)
                             file)))
                 (find-files (string-append #$output "/opt"))))))
          (add-after 'patch-elf 'install-launcher
            (lambda* (#:key inputs #:allow-other-keys)
              (let ((launcher (string-append #$output "/bin/discord-phoenix")))
                (mkdir-p (dirname launcher))
                (call-with-output-file launcher
                  (lambda (port)
                    (format port "#!~a
export PATH=\"${PATH:+$PATH:}~a\"
exec ~a \"$@\"~%"
                            (search-input-file inputs "bin/bash")
                            (dirname (search-input-file inputs "bin/xdg-open"))
                            (string-append #$output "/opt/discord-phoenix"
                                           "/bin/DiscordDevelopment"))))
                (chmod launcher #o555)
                (substitute* (string-append #$output "/share/applications/"
                                            "com.discord.libdiscord.desktop")
                  (("^Exec=discord-phoenix")
                   (string-append "Exec=" launcher)))))))))
    (native-inputs (list brotli patchelf))
    (inputs (append %discord-phoenix-libraries
                    (list bash-minimal `(,gcc "lib") nss xdg-utils)))
    (supported-systems '("x86_64-linux"))
    (home-page "https://discord.com")
    (synopsis "Discord's native client written in Rust (alpha)")
    (description
     "Discord Phoenix is the chat, voice and video client Discord is writing
in Rust to replace its Electron application.  This is an unreleased alpha from
Discord's development channel: expect bugs and missing features, and Discord
may only let some accounts in.  It keeps its data apart from the regular
Discord client, so both can be installed.")
    (license (license:nonfree "https://discord.com/terms"))))
