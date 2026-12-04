#!/usr/bin/env python3
"""Generate a Guix module listing the npm tarballs of one package-lock.json.

Usage:
  npm-lock-to-guix.py MODULE-NAME OUT.scm PREFIX PACKAGE-LOCK

e.g.
  guix shell python python-pyyaml curl -- python3 contrib/npm-lock-to-guix.py \\
    "hyperguix packages unsloth-npm" hyperguix/packages/unsloth-npm.scm \\
    unsloth ~/src/unsloth/studio/frontend/package-lock.json

defines PREFIX-npm-tarballs, as pnpm-lock-to-guix.py does (see there for the
cache, the checks and the platform filter, which this script shares).
"""
import importlib.util, json, os, sys
from concurrent.futures import ThreadPoolExecutor

spec = importlib.util.spec_from_file_location(
    "pnpm_lock", os.path.join(os.path.dirname(os.path.abspath(__file__)),
                              "pnpm-lock-to-guix.py"))
pnpm_lock = importlib.util.module_from_spec(spec)
spec.loader.exec_module(pnpm_lock)

REGISTRY = "https://registry.npmjs.org/"


def lock_items(path):
    with open(path) as f:
        lock = json.load(f)
    items = set()
    for key, v in lock["packages"].items():
        if not key or v.get("link") or v.get("inBundle"):
            continue
        if not pnpm_lock.platform_ok(v.get("os"), v.get("cpu")):
            continue
        url = v["resolved"]
        if not url.startswith(REGISTRY):
            raise SystemExit(f"unsupported source {url} for {key}")
        items.add((url[len(REGISTRY):], url, v["integrity"]))
    return sorted(items)


def main():
    module, out, prefix, lockfile = sys.argv[1:5]
    os.makedirs(pnpm_lock.CACHE, exist_ok=True)
    with ThreadPoolExecutor(16) as ex:
        tarballs = list(ex.map(pnpm_lock.fetch, lock_items(lockfile)))
    entries = "\n        ".join(
        f'(npm-tarball "{p}"\n                     "{h}")' for p, h in tarballs)
    with open(out, "w") as f:
        f.write(f""";;; GENERATED FILE -- do not edit by hand.
;;; Regenerate with contrib/npm-lock-to-guix.py when the upstream lockfile
;;; changes.

;;; npm registry tarballs from the upstream package-lock.json, restricted to
;;; what installs on x86_64-linux.  Each entry is (REGISTRY-PATH . ORIGIN);
;;; see (hyperguix packages js-offline).

(define-module ({module})
  #:use-module (hyperguix packages js-offline)
  #:export ({prefix}-npm-tarballs))

(define {prefix}-npm-tarballs
  (list {entries}))
""")
    print("ok", len(tarballs))


if __name__ == "__main__":
    main()
