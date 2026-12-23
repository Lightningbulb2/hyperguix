;;; hyperguix --- building Rust projects whose Cargo.lock pins
;;; crates to git repositories.
;;;
;;; Guix's cargo-build-system vendors crates.io crates from origins, but has
;;; no offline answer for `git = "..."' dependencies short of packaging every
;;; such repository separately.  Here each pinned repository is fetched as an
;;; ordinary git checkout, and a build-time script (aux-files/vendor-git-
;;; crates.py) copies the locked crates out of it into the vendor directory,
;;; normalizing their manifests the way `cargo vendor' does, and redirects the
;;; git sources there.  Cargo only accepts vendored git sources alongside a
;;; Cargo.lock, so the lockfile that cargo-build-system's configure phase
;;; deletes is put back.
;;;
;;; Usage, in a cargo-build-system package:
;;;
;;;   (native-inputs (list python ...))
;;;   (arguments
;;;    (list #:phases
;;;          #~(modify-phases %standard-phases
;;;              #$@(vendor-git-crates-phases foo-git-crates))))

(define-module (hyperguix packages cargo-git)
  #:use-module (guix gexp)
  #:use-module (guix packages)
  #:use-module (guix download)
  #:use-module (guix git-download)
  #:use-module (guix build-system cargo)
  #:use-module ((gnu packages base) #:select (make-ld-wrapper))
  #:use-module (gnu packages mold)
  #:use-module (srfi srfi-1)
  #:export (crate
            crate-table
            crate-selection
            git-checkout
            git-crate
            git-crate-selection
            vendor-git-crates-phases
            fast-cargo-release-phases
            cargo-progress-phases))

(define (crate name version hash)
  "Origin of crates.io crate NAME at VERSION (HASH is its Cargo.lock
checksum in nix-base32)."
  (origin
    (method url-fetch)
    (uri (crate-uri name version))
    (file-name (string-append "rust-" name "-" version ".tar.gz"))
    (sha256 (base32 hash))))

;; The generated *-crates modules hold their crates as quoted data rather
;; than one `define' per crate: Guile compiles a quoted list almost
;; instantly, while thousands of top-level definitions and calls took
;; minutes (cosmic-crates: ~2.4 min, craft-crates: ~1.2 min) on every
;; `guix pull'.  The origins built are the same, so no package changes.

(define (crate-table specs)
  "Return a vector of crate origins, one per (NAME VERSION HASH) in SPECS."
  (list->vector (map (lambda (spec) (apply crate spec)) specs)))

(define (crate-selection table indices)
  "Return the crates of TABLE (from `crate-table') at INDICES, in order."
  (map (lambda (i) (vector-ref table i)) indices))

(define (git-crate-selection checkouts entries)
  "Return `git-crate' entries for ENTRIES, each (NAME VERSION SOURCE INDEX
SUBDIR) where INDEX picks the checkout origin from the vector CHECKOUTS."
  (map (lambda (entry)
         (apply (lambda (name version source index subdir)
                  (git-crate name version source
                             (vector-ref checkouts index) subdir))
                entry))
       entries))

(define* (git-checkout name url commit hash #:optional recursive?)
  (origin
    (method git-fetch)
    (uri (git-reference
          (url url)
          (commit commit)
          (recursive? recursive?)))
    (file-name (git-file-name name (string-take commit 7)))
    (sha256 (base32 hash))))

(define (git-crate name version source checkout subdir)
  "A crate locked to the git SOURCE (the Cargo.lock source string), found in
CHECKOUT (an origin) under SUBDIR."
  (list name version source checkout subdir))

(define %vendor-git-crates-script
  (local-file "aux-files/vendor-git-crates.py"))

(define* (vendor-git-crates-phases crates #:key in-checkouts?)
  "Return modify-phases clauses vendoring CRATES (built with `git-crate').
Needs python (3.11 or later) among the native inputs.

With IN-CHECKOUTS?, each vendored crate is then moved back into a copy of
its whole checkout, and its vendor entry becomes a symlink to it: for crates
that use files outside their own folder (a font or a shader of a sibling
crate, by a relative path), which cargo finds when it builds from the
checkout, as it does for a git dependency."
  (if (null? crates)
      '()
      (append
       (vendor-git-crates-clauses crates)
       (if in-checkouts?
           (list (vendor-git-crates-in-checkouts-clause crates))
           '()))))

(define (vendor-git-crates-in-checkouts-clause crates)
  #~(add-after 'vendor-git-crates 'vendor-git-crates-in-checkouts
      (lambda _
        (define (writable dir)
          (for-each (lambda (file)
                      (unless (symbolic-link? file)
                        (make-file-writable file)))
                    (find-files dir (const #t) #:directories? #t)))
        (for-each
         (lambda (entry)
           (apply
            (lambda (name version checkout subdir)
              (let* ((crate (string-append "guix-vendor/" name "-" version
                                           "-git"))
                     (copy (string-append ".checkouts/" (basename checkout)))
                     (place (string-append copy "/" subdir)))
                ;; Crates that clashed with another source's are vendored
                ;; elsewhere (see vendor-git-crates.py) and left alone.
                (when (and (file-exists? crate) (not (symbolic-link? crate)))
                  ;; Cargo skips dot folders in a directory source.
                  (unless (file-exists? (string-append "guix-vendor/" copy))
                    (mkdir-p "guix-vendor/.checkouts")
                    (copy-recursively checkout
                                      (string-append "guix-vendor/" copy))
                    (writable (string-append "guix-vendor/" copy)))
                  ;; The vendored copy (normalized Cargo.toml, checksum
                  ;; file) replaces the crate's folder in the checkout.
                  (delete-file-recursively
                   (string-append "guix-vendor/" place))
                  (rename-file crate (string-append "guix-vendor/" place))
                  (symlink place crate))))
            entry))
         ;; A crate at the root of its checkout has no folder outside its
         ;; own to reach, and stays where it was vendored.
         (list #$@(filter-map
                   (lambda (c)
                     (apply (lambda (name version source checkout subdir)
                              (and (not (member subdir '("." "")))
                                   #~(list #$name #$version #$checkout
                                           #$subdir)))
                            c))
                   crates))))))

(define (vendor-git-crates-clauses crates)
  "The clauses that vendor CRATES (see vendor-git-crates-phases)."
  (list
   #~(add-before 'configure 'save-cargo-lock
       (lambda _
         (copy-file "Cargo.lock" ".guix-Cargo.lock")))
   #~(add-after 'patch-cargo-checksums 'vendor-git-crates
       (lambda _
         (rename-file ".guix-Cargo.lock" "Cargo.lock")
         (call-with-output-file ".guix-git-crates.tsv"
           (lambda (port)
             (for-each
              (lambda (entry)
                (format port "~{~a~^\t~}~%" entry))
              (list #$@(map (lambda (c)
                              (apply (lambda (name version source
                                              checkout subdir)
                                       #~(list #$name #$version #$source
                                               #$checkout #$subdir))
                                     c))
                            crates)))))
         (invoke "python3" #$%vendor-git-crates-script
                 ".guix-git-crates.tsv" "guix-vendor"
                 (if (file-exists? ".cargo/config")
                     ".cargo/config"
                     ".cargo/config.toml")
                 "Cargo.lock")))))

;; mold behind Guix's ld-wrapper, which adds the -rpath flags that let
;; binaries (cargo's build scripts too) find their libraries; mold called
;; directly links fine but leaves them unable to load libgcc_s.so.1.
(define %mold-ld-wrapper
  (make-ld-wrapper "mold-ld-wrapper" #:binutils mold #:linker "ld.mold"))

(define (fast-cargo-release-phases)
  "Return modify-phases clauses that make release builds faster to compile.

Upstream release profiles often ask for `codegen-units = 1' and LTO (the
Craft apps: thin LTO with one codegen unit; cosmic-comp: fat LTO).  That
squeezes out a few percent of speed but compiles the biggest crates on one
core, which is why the Craft apps took 16-26 minutes each.  Cargo's own
release defaults (16 units, no cross-crate LTO) are used instead.  Also
drops Guix's scan for bundled binaries, which only prints warnings and took
up to a minute per package, and links with mold."
  (list
   #~(delete 'check-for-pregenerated-files)
   #~(add-before 'build 'fast-release-profile
       (lambda _
         ;; Environment variables override Cargo.toml's [profile.release].
         (setenv "CARGO_PROFILE_RELEASE_LTO" "false")
         (setenv "CARGO_PROFILE_RELEASE_CODEGEN_UNITS" "16")
         ;; Line tables only add link time here: the strip phase removes
         ;; debugging information anyway.
         (setenv "CARGO_PROFILE_RELEASE_DEBUG" "false")
         ;; Link with mold instead of GNU ld, which links each of these big
         ;; binaries on one core.  gcc looks for ld.mold in the -B
         ;; directory.  RUSTFLAGS is already set (cargo-build-system's
         ;; configure), so append.
         (setenv "RUSTFLAGS"
                 (string-append (or (getenv "RUSTFLAGS") "")
                                " -C link-arg=-fuse-ld=mold"
                                " -C link-arg=-B"
                                #$(file-append %mold-ld-wrapper "/bin")))))))

(define %cargo-progress-filter
  (local-file "aux-files/cargo-progress.awk"))

(define (cargo-progress-phases)
  "Return modify-phases clauses that give the build a progress bar.

Guix draws one for a build whose log has lines like \"[245/1870]\" (as Ninja
prints), but cargo only draws its own bar on a terminal.  From the build
phase on, `cargo' on PATH is a wrapper that makes cargo draw it anyway and
passes its standard error through aux-files/cargo-progress.awk, which turns
the bar into such lines.  Standard output and the exit status are cargo's
own, and justfiles and Makefiles that run `cargo' get the wrapper too."
  (list
   #~(add-before 'build 'cargo-progress
       (lambda _
         (let* ((dir (string-append (or (getenv "TMPDIR") "/tmp")
                                    "/cargo-progress"))
                (wrapper (string-append dir "/cargo"))
                (cargo (which "cargo")))
           (unless (or (not cargo) (string=? cargo wrapper))
             (mkdir-p dir)
             ;; In a suite every member runs this phase with the same
             ;; TMPDIR, and the previous member's wrapper is read-only.
             (when (file-exists? wrapper)
               (delete-file wrapper))
             (call-with-output-file wrapper
               (lambda (port)
                 (display
                  (string-append
                   "#!" (which "bash") "\n"
                   "export CARGO_TERM_PROGRESS_WHEN=always\n"
                   "export CARGO_TERM_PROGRESS_WIDTH=100\n"
                   "exec 3>&1\n"
                   "'" cargo "' \"$@\" 2>&1 1>&3 3>&- |"
                   " '" (which "gawk") "' -f '" #$%cargo-progress-filter
                   "' >&2\n"
                   "exit \"${PIPESTATUS[0]}\"\n")
                  port)))
             (chmod wrapper #o555)
             (setenv "PATH" (string-append dir ":" (getenv "PATH")))))))))
