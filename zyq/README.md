# deb-get (Zyq port)

Experimental Zyq port of [deb-get](https://github.com/wimpysworld/deb-get) (Wimpy's World).

> This is a port of **deb-get** (APT/third-party `.deb` package manager), not of Debup.

## What is Zyq?

[Zyq](https://github.com/Ruraam/Zyq) is a small, fast interpreted language for scripting/CLI tools (Rust-based runtime, `.zyq` scripts).

## What this port covers

The Zyq engine (`deb-get.zyq`) implements the main deb-get CLI/workflow:

- `version`, `help`
- `update` (`--repos-only`)
- `upgrade` (`--dg-only`)
- `install`, `reinstall`, `remove`, `purge` (`--remove-repo`)
- `show`, `search`, `list` (`--raw/--installed/--not-installed`)
- `prettylist`, `csvlist`
- `cache`, `clean`
- `fix-installed` (`--old-apps`)

Implementation notes:
- Package definitions in `01-main/packages/*` are Bash scripts. This port reads metadata from defs and uses a hybrid execution model:
  - native Zyq path for common cases (GitHub release resolution/download/install, apt/ppa/direct/website basic flows, remove/purge, tracking, arch/codename filtering)
  - `install-shim.sh` fallback for custom/complex def logic
- Deb-get tracking is stored in `/etc/deb-get/installed` (compatible with deb-get's simple tracking model).
- `DEBGET_TOKEN` is supported for GitHub API requests.

## Install / run

1. Install Zyq: https://github.com/Ruraam/Zyq
2. Clone this repo and install the command:

```sh
git clone https://github.com/Ruraam/deb-get.git
cd deb-get
sudo zyq install zyq/deb-get.zyq deb-get-zyq --allow-all
```

Run:

```sh
deb-get-zyq --help
DEBGET_REPO_DIR=/path/to/deb-get deb-get-zyq search firefox
DEBGET_REPO_DIR=/path/to/deb-get deb-get-zyq show bat
```

> `DEBGET_REPO_DIR` can point to a deb-get repo checkout containing `01-main/packages/*` (useful for local testing).

## Benchmarks (Bash vs Zyq)

Measured on the same machine with `hyperfine` (warmup 2, 10 runs), output redirected to `/dev/null`.

### Fair / directly comparable (same command, both runnable in the test env)

| Command | Bash deb-get 0.4.7 (original script) | Zyq port (`deb-get.zyq`) | Result |
|---|---:|---:|---:|
| `version` | 54.1 ms ± 1.0 (3.7 MiB) | 6.5 ms ± 0.4 (3.9 MiB) | Zyq ~8.4x faster |
| `help` | 58.2 ms ± 1.5 (3.7 MiB) | 6.5 ms ± 0.4 (3.9 MiB) | Zyq ~8.9x faster |

*Environment note for the Bash original:* the original `deb-get` script was benchmarked via a local copy with test-only environment mocks (`lsb_release` / distro-info paths) because the original requires a supported distro setup; the Zyq command was benchmarked directly.

### Zyq-only measurements (not a Bash-vs-Zyq comparison)

These commands were measured for the Zyq port only because the original deb-get could not be benchmarked fairly in the same environment without full system/repo setup (`/etc/deb-get` state, supported distro metadata, etc.).

| Command (Zyq port) | Time | Notes |
|---|---:|---|
| `show bat` | 590.5 ms ± 23.2 (11.7 MiB) | single package def parse + GitHub latest-tag lookup |
| `search firefox` | 15.64 s ± 0.10 (11.8 MiB) | scans/parses 463 package defs (current implementation shells out per def for metadata extraction) |

## Limitations / not yet 1:1

- Not a line-for-line replacement of upstream deb-get.
- Some package defs rely on custom Bash logic (website scraping, special URL/version rules). The port handles common methods natively and falls back to the shim (and can fall back to system `deb-get` when available).
- `list/search/show` metadata extraction is currently subprocess-heavy (one bash parse per def in some paths), which dominates `search`/bulk operations.
- Full parity for every upstream helper/edge case (all APT key/repo layouts, all custom def helpers, exact output formatting) is still work in progress.

## Status

Experimental. Intended for validation and iteration before proposing upstream.
