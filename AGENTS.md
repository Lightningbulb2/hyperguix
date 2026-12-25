# AGENTS.md

Notes for whoever maintains this channel, human or coding agent. The
README is for people *using* the channel: what it is, how to add it, the
package table and how the packages behave at run time. Everything about
working *on* the channel goes here instead.

## What this is

A Guix channel. Package modules are `hyperguix/packages/NAME.scm`,
named `(hyperguix packages NAME)`. It depends on nonguix
(`.guix-channel`).

Related repositories:

- `Lightningbulb2/MyGuixConfig` (private): the owner's `config.scm`, which
  pins this channel. `~/config.scm` is a symlink into its checkout.
- `Lightningbulb2/FineConfig`: a fill-in template of that config. It holds
  exactly three files (README.md, config.scm, LICENSE); keep its structure
  and its hyperguix pin in step when the config's design changes.
- `Lightningbulb2/CodeCanvas`: source of `codecanvas` (`rust/`),
  `codecanvas-vscode` (`vscode/`) and `codecanvas-zed-bridge` (`zed/`), all
  at one pinned commit. The automated updates follow its `main` branch:
  every push there becomes an update (commit, hash, the three version
  strings, the npm tarballs the VS Code build unpacks, and the crates
  module).
- `Lightningbulb2/GuixManager`: source of `guix-bump` and `guix-manager`
  (see *`guix bump`, `guix nightly` and Guix Manager* below).
- `Lightningbulb2/AskBash`: source of `ask` (plain Python, no dependency
  module). The automated updates follow its `main` branch. The package
  wires in `llama-cpp/latest`, `man-db` and `bubblewrap` by `substitute*`
  on `ask/config.py` and `ask/sources.py`, and a phase checks that each
  substitution took. The models and the index are per user, not packaged.

## Workflow

1. Edit, then build what you touched: `guix build -L . PACKAGE`.
2. Commit and **push** (`main`). The config fetches this channel from
   GitHub, so an unpushed commit does not exist as far as Guix is concerned.
3. `guix bump hyperguix` moves the pin in the config and pulls; add `-H` to
   install into the home environment, `-S` for system packages and services.

Never tell the owner to `guix install` or `guix upgrade` something: the
config is the only description of the machine.

## Conventions

- **Commits:** a plain description of the change. No tool or AI attribution
  of any kind (no `Co-Authored-By` trailers, no "generated with" lines), in
  commit messages, PR text or files. Commit with the identity configured in
  the repository (a GitHub no-reply address); never a personal email.
- **Fix causes, not symptoms.** When one package fails for a reason that
  could affect its siblings (a toolchain change, a helper), check them too.
- **Say what was tested.** "Built" means `guix build` succeeded here;
  "evaluated" means only a dry run; say which, and what was not run.
- **Don't reconfigure for the owner.** Building and pulling are fine;
  `guix home reconfigure` and `sudo guix system reconfigure` are theirs to
  run unless they ask.
- **`.scm` files anywhere in the channel are compiled by `guix pull`.** A
  Scheme file that is not a channel module (a script or a template under
  `aux-files/`) must not end in `.scm`: use `.scm.in` and rename it at
  install time.
- **Generated modules are never edited by hand** (list below).
- `reboot-to-bios.scm` is the owner's own module; don't regenerate it.
- Keep the README's package table current when adding, removing or bumping
  a package. Maintenance notes go in this file, not the README.

## Layout

- `hyperguix/packages/*.scm`: package modules (see the README table).
- `hyperguix/packages/aux-files/`: patches, launcher scripts and other
  files the packages install.
- `gnu/bootloader/hyperguix.scm`: re-exports the channel's bootloaders
  (`grub-efi-usb-keyboard`). `guix system delete-generations`,
  `switch-generation` and `roll-back` look a system's bootloader up by name
  only in the `(gnu bootloader ...)` modules of the pulled channels; without
  it they stop before rewriting the boot menu. Re-export a new bootloader
  there too.
- `contrib/`: generators for the dependency modules, and the updater.
- `.github/workflows/`: automated updates and checks.

Support modules:

- **Generated** (never edit by hand): `cosmic-crates.scm`, `craft-crates.scm`,
  `ladybird-crates.scm`, `rust-crates.scm`, `node-deps.scm`,
  `r2modman-deps.scm`, `solidcraft-crates.scm`, `codecanvas-crates.scm`,
  `unsloth-crates.scm`, `unsloth-npm.scm`.
- `cargo-suite.scm` builds several cargo packages in one derivation that
  shares their compiled dependencies. COSMIC's components are always one
  suite (`cosmic-suite`: they move together). The Craft apps are separate
  packages (property `craft-app?`), and `with-craft-suite` (craft.scm)
  makes a suite of the ones a home or operating system installs, members
  sorted by `%craft-suite-order` so the config's order changes nothing. Add
  a new Craft app to that list (the newest near the front, so a failure
  shows early).
  The owner's config builds the apps separately: most updates change one to
  three of them, and the suite rebuilds all. A shared cache of compiled
  third-party crates was tried instead (2026-12-25) and saved only 72 s of
  photocraft's 523 s build and 63 s of materialcraft's 322 s: with it, the
  time left is a chain of `craft-libs` and app crates, and `craft-libs`
  changes with nearly every update.
- `cargo-git.scm` with `aux-files/vendor-git-crates.py` vendors crates that
  lockfiles take from git, as `cargo vendor` would, so cargo builds offline.
  It drops `[dev-dependencies]` and the feature entries that name them, and
  `contrib/cargo-lock-to-guix.py` also vendors `[[patch.unused]]` git crates.
  `#:in-checkouts? #t` keeps each vendored crate inside a copy of its whole
  checkout (the vendor entry is a symlink), for crates that read files of a
  sibling folder by a relative path (Isocast's Rune: fonts, shaders); it is
  opt-in so that the other packages' derivations stay as they are
  (`craft-app` takes it as `#:git-crates-in-checkouts?`: wordcraft's
  harfbuzz-subset-sys). Crates at a checkout's root are left out of it.
  It also holds the phases every Rust package splices in:
  `fast-cargo-release-phases` (cargo's release defaults, mold) and
  `cargo-progress-phases`, which puts a `cargo` wrapper on PATH so the
  build shows a progress bar: cargo draws its bar without a terminal, and
  `aux-files/cargo-progress.awk` turns it into the `[245/1870]` lines Guix
  reads (in a suite, `[ 44%]` for the whole suite, from
  `CARGO_PROGRESS_PART`/`CARGO_PROGRESS_PARTS`, set by `cargo-suite`).
  Guix shows the bar only on a terminal and while one build runs. Give a
  new Rust package both.
- `js-offline.scm` serves pinned npm tarballs from a throw-away 127.0.0.1
  registry during a build, so `npm ci` / `pnpm install --frozen-lockfile` run
  unmodified.
- `aux-files/` holds patches and launcher scripts the packages install.
- `aux-files/craft-launcher-catalog/` is a snapshot of the signed app list
  that craft-launcher's build script would download (`launcher-catalog.toml`
  and `.sig` from getartcraft.com, and each app's `icon_url` under
  `launcher-app-icons/`). The build checks the signature, so never edit the
  files: to refresh it, download all of them again.

## `guix bump`, `guix nightly` and Guix Manager

Packages `guix-bump` (the two Guix extensions) and `guix-manager` (the
window), both in `guix-bump.scm`, both from
`Lightningbulb2/GuixManager` at one pinned commit. The automated updates
follow its `main` branch. Their code, tests, and the notes on how they work
(`AGENTS.md`, `ARCHITECTURE.md`) are in that repository, checked out at
`~/src/GuixManager`; change them there, push, and the pin here follows (or
move it by hand: commit, hash, and `%guix-manager-version` when the
version changed).

- The package replaces `@GIT@`, `@BASH@` and `@SCREEN_OFF@` in `bump.scm`
  and checks that it did, and compiles `screen-off/` (the C helper behind
  `guix nightly`'s blank screens: wayland, wayland-protocols, wlr-protocols); `guix-manager` is wrapped with its typelibs and with
  `GUIX_EXTENSIONS_PATH` pointing at `guix-bump`.
- The owner's config uses `home-with-system-service` (defined in the
  config): a system reconfigure applies the home too, and `guix bump
  --system` therefore covers the home.
- To try a change without installing it:
  `GUIX_EXTENSIONS_PATH=~/src/GuixManager/extensions guix bump ...`, with
  `GUIX_BUMP_CONFIG` pointing at a scratch copy of the config.

## Automated updates (GitHub Actions)

- `contrib/updates.toml` lists what is updated automatically, and documents
  its own keys. `contrib/auto-update.py` does the work: `--check` only
  reports, `--lint` checks the manifest offline. Run it locally under
  `guix shell python python-pyyaml curl git-lfs --` (the npm/pnpm
  generators need PyYAML, the COSMIC LFS sources git-lfs).
- What an update is, by kind of package:
  - **Release tags** (Craft suite, SolidCraft, MailCraft, Isocast, Pandora,
    scrcpy, scrcpy-gui, FAForever, r2modman, Ladybird, Unsloth): newest tag; version, commit,
    hash; dependency modules regenerated (crates, npm, pnpm); scrcpy's
    prebuilt server re-hashed.
  - **A branch** (CodeCanvas `main`, AskBash `main`, GuixManager `main`):
    every new head.
  - **A whole release** (COSMIC, `atomic`): all components move to the same
    `epoch-X.Y.Z` tag in one commit, once every component has the tag.
- **Guards**, each of which turns the update into a failure instead of a
  commit: a patch listed under `patches` no longer applies (`patch
  --dry-run` against the new source); a path listed under `unchanged`
  differs between the old and new source (FAForever's `scripts/ensure-*.mjs`,
  which name the helper binaries pinned by hand; the Ladybird vcpkg
  overlay ports that Skia, ANGLE, FFmpeg, pdf.js and the other private
  dependencies follow); a download or
  a generator fails; a module no longer reads as Scheme.
- `.github/workflows/update-packages.yml` runs it daily and on demand, one
  commit per update, merged straight into `main` after `--lint` passes.
  (Set the repository variable `AUTO_UPDATE_TARGET` to `pull-request` to get
  a branch `auto-update` and a pull request to review instead.) Each failure
  opens an issue labelled `auto-update`, titled "Automatic update failed:
  NAME"; it is closed by the first run in which NAME is fine. Fixing one
  means doing that update by hand.
  `.github/workflows/check.yml` runs `--lint` on every push.
- **The workflow builds nothing**, and the owner chose to merge anyway and
  fix afterwards. So `main` can hold an update that doesn't compile: when a
  build fails right after an "update to" commit, fix the package or `git
  revert` that one commit (each update is its own commit for this reason),
  then push.
- Not covered, and why: `uefi-shell` (`grub-usb-keyboard.scm`) is a binary
  release pinned by hand (no tags to follow; a new shell changes nothing for
  GRUB). `xwayland-with-idle-time` has no pin of its own (it
  patches the Xwayland of the pinned Guix, so it moves with the `guix`
  channel pin); the smithay patch applies to a vendored crate, not to a
  component's source; `substitute*` edits can't be checked without a build;
  COSMIC's explicit `#:version` strings (cosmic-comp, cosmic-workspaces,
  pop-launcher) and the craft-fonts pins are left alone.  `klipper.scm` is
  pinned by hand on purpose: a new klippy can refuse the firmware flashed on
  the printer's board, so Klipper moves only when the owner will reflash
  (Moonraker and Fluidd are pinned there too, kept with it; so is
  `klipper-e3v3se`, the Ender-3 V3 SE fork the owner's printer runs).  Its version
  strings carry `git describe`'s count (`%klipper-revision`), updated with
  the commit.
- When you reformat a pin by hand, add a patch, or add a project to a
  shared crates module, update `updates.toml` and run `--lint`: a pin the
  pattern no longer finds is never updated, and a patch that isn't listed is
  never checked.

## Updating

Each package pins an upstream commit or tag and its hash. To move to a new
one, change `commit`/`version`, set the hash to zeros, build once
(`guix build -L . -S PACKAGE`) and paste the reported hash.

Then regenerate its dependency module from the new lockfiles:

```sh
# Rust packages with git dependencies (COSMIC, Craft, Ladybird):
python3 contrib/cargo-lock-to-guix.py "hyperguix packages cosmic-crates" \
        hyperguix/packages/cosmic-crates.scm NAME=path/to/Cargo.lock ...
# scrcpy-gui and the FAForever client (Cargo.lock + npm/pnpm locks):
python3 contrib/update-lockfile-deps.py hyperguix/packages \
        ~/src/scrcpy-gui ~/src/FAForeverRustClient
# r2modman (pnpm-lock.yaml; also takes the pnpm version as a 5th argument):
python3 contrib/pnpm-lock-to-guix.py "hyperguix packages r2modman-deps" \
        hyperguix/packages/r2modman-deps.scm r2modman path/to/pnpm-lock.yaml
# Unsloth's interface (package-lock.json):
python3 contrib/npm-lock-to-guix.py "hyperguix packages unsloth-npm" \
        hyperguix/packages/unsloth-npm.scm unsloth path/to/package-lock.json
```

The generators need git, network access and `guix hash`; set
`GIT_CACHE_DIR` to reuse checkouts between runs.

Upstream HEAD is sometimes an automated dependency bump that doesn't
compile (cadcraft and soundcraft both had one). When a build fails in
upstream code right after such a bump, look for a later "fix build" commit
upstream before suspecting the generator.

Before rebuilding, check that each `substitute*` pattern still matches the
new source: in this Guix a pattern that matches nothing is **not** an error,
so a stale patch silently does nothing.

Guix's GCC 15 and 16 have libstdc++ misconfigured for parts of the C
library: GCC 16 lacks C99 math (`_GLIBCXX11_USE_C99_MATH`), GCC 15 lacks
`<fenv.h>` (`_GLIBCXX_HAVE_FENV_H`), so the C++ wrapper headers declare
nothing. Ladybird builds with GCC 15 and passes
`-D_GLIBCXX_HAVE_FENV_H=1`; another C++ package that fails on `fenv_t` or
`signbit` needs the same.

Pitfalls for new Rust packages:

- Pass `#:rust` explicitly (`rust-1.95`, `rust-1.97`: Guix's own) so a
  package keeps building with the compiler it was tested with when the
  Guix pin, and with it the default `rust`, moves.
- cargo-build-system forces system libraries through `*_SYS_USE_PKG_CONFIG`
  and similar variables: grep each `Cargo.lock` for `libgit2-sys`,
  `libsqlite3-sys`, `zstd-sys`, `onig_sys`, `libsodium-sys`, `libssh2-sys`
  and add the matching inputs.
- `-sys` crates that build bundled C code may need `cmake` (`aws-lc-sys`);
  prefer the system library. Check `[target.'cfg(...)']` sections first:
  many -sys crates in lockfiles only build on Windows or macOS.
- No `/usr/bin/env`, no `.git` and no network in the build sandbox.
- Repositories that keep images in Git LFS need `git-fetch/lfs`; a plain
  checkout only has text pointers (`cosmic-wallpapers`,
  `cosmic-initial-setup`, `cosmic-greeter` use `#:lfs? #t`).

## Channel pins and updating a single app

The config pins every channel to a commit, this one included; `guix bump`
moves the pins. A `guix` commit pins *every* package Guix provides, so
bumping it updates (and may rebuild) everything at once.

- **Packages in this channel** pin their own upstream commits. Updating one
  (see *Updating*) changes only that package, whatever the `guix` pin.
- **A newer version of a package Guix itself provides**: add an override to
  this channel that inherits the Guix package and changes only its version
  and source. It builds against the pinned Guix, nothing else moves, and it
  stays reproducible:

  ```scheme
  (define-public foo/newer
    (package
      (inherit foo)
      (version "1.2.3")
      (source (origin
                (inherit (package-source foo))
                (uri ...)                ;same form as Guix's, new version
                (sha256 (base32 "..."))))))
  ```

  Then use `foo/newer` instead of `foo` in the config.
- **When a newer Guix's whole recipe is needed** (new dependencies, a
  rewritten build): take just that package from a newer Guix commit with an
  inferior (`(guix inferior)`, `inferior-for-channels`). It costs a one-time
  build of that Guix, and the package brings its own newer dependencies.
- Transformations such as `--with-version`/`with-latest` are quick but not
  hash-pinned, so not reproducible; avoid them in the config.
- Bump the `guix` pin deliberately (for example monthly, for security fixes)
  and `nonguix` together with it: `guix bump guix nonguix`. The config's git
  history records every set of pins that was pulled.
