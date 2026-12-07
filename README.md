<div align="center">

<img src="assets/icon.svg" width="96" height="96" alt="tsgo-watch icon">

# tsgo-watch

[![CI](https://github.com/RedEagle-dh/zed-tsgo-watch/actions/workflows/ci.yml/badge.svg)](https://github.com/RedEagle-dh/zed-tsgo-watch/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/RedEagle-dh/zed-tsgo-watch)](https://github.com/RedEagle-dh/zed-tsgo-watch/releases/latest)
![Zed extension](https://img.shields.io/badge/Zed-extension-084CCF)
![TypeScript 7](https://img.shields.io/badge/TypeScript-7-3178C6?logo=typescript&logoColor=white)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)

⭐ If you like this project, star it on GitHub!

[Features](#features) • [Installation](#installation) • [Configuration](#configuration) • [How it works](#how-it-works) • [Performance](#performance) • [Limitations](#limitations) • [Development](#development)

</div>

Whole-project TypeScript 7 diagnostics for [Zed](https://zed.dev): errors in files you have not opened.

Zed's TypeScript language servers only check open buffers, and TypeScript 7 has no workspace
diagnostics. So after a refactoring you can't tell which files broke until you open them.
tsgo-watch adds a small language server, `tsgo-watch-lsp`, that type-checks every tsconfig
in the background whenever files change on disk and reports the errors as ordinary diagnostics. The
project panel and the project diagnostics panel (`diagnostics: deploy`) show every broken file.

Keep your regular TypeScript server (the `tsgo` extension or Zed's built-in vtsls) for editing;
tsgo-watch only adds the files it does not cover.

## Features

- **Whole-project errors.** Every `tsconfig.json` in the worktree and every config it references is
  checked, including the files nobody opened.
- **Built for monorepos.** Overlapping configs are de-duplicated so each file is reported once;
  workspace packages, Vite's `tsconfig.app.json`/`tsconfig.node.json` and bun's isolated installs
  all work.
- **Lightweight when idle.** One-shot incremental `tsc` runs instead of `tsc --watch`: no compiler
  process stays alive between checks, and the server itself uses about 7 MB.
- **No duplicate errors.** Files open in an editor are left to your regular TypeScript server by
  default.
- **Zero setup for the compiler.** Uses the project's own TypeScript 7 and falls back to one it
  installs itself. `node` is not needed.
- **Nothing written into your repository.** Incremental build info goes to the user cache directory.

## Installation

> [!NOTE]
> tsgo-watch is not in the Zed extension registry yet. Install it as a dev extension.

### Prerequisites

Zed compiles the extension on your machine, which needs:

- Rust from [rustup](https://rustup.rs) with a default toolchain: `rustup default stable`.
- A C compiler (`cc`) on the `PATH` that Zed sees, for the build scripts of dependencies (the
  extension itself is WebAssembly): `build-essential` on Debian and Ubuntu, `gcc` on Fedora,
  `base-devel` on Arch, the Xcode Command Line Tools on macOS.

### Install the extension

1. Clone this repository:
   ```sh
   git clone https://github.com/RedEagle-dh/zed-tsgo-watch.git
   ```
2. Run `zed: install dev extension` from the command palette and choose the repository root (the
   directory with `extension.toml`, not `server`).
3. Open a TypeScript file. The language server menu in Zed's status bar now lists `tsgo-watch`,
   and a `tsgo-watch-lsp` process runs.

> [!IMPORTANT]
> If your settings set `language_servers` for TypeScript or TSX (the `tsgo` extension's README
> suggests that), Zed starts only the servers that list allows. Add `"tsgo-watch"` or `"..."` to it
> for **both** languages, otherwise tsgo-watch is silently not started. A project's
> `.zed/settings.json` overrides your user settings, so check both:
>
> ```json
> {
>   "languages": {
>     "TypeScript": {
>       "language_servers": ["typescript-ls", "tsgo-watch", "!vtsls", "!typescript-language-server", "..."]
>     },
>     "TSX": {
>       "language_servers": ["typescript-ls", "tsgo-watch", "!vtsls", "!typescript-language-server", "..."]
>     }
>   }
> }
> ```

### The helper binary

The extension looks for `tsgo-watch-lsp` in this order:

1. **`lsp.tsgo-watch.binary.path`** in your Zed settings (with optional `arguments` and `env`).
2. **`tsgo-watch-lsp` on your `PATH`.**
3. **The latest [GitHub release](https://github.com/RedEagle-dh/zed-tsgo-watch/releases/latest)**,
   cached in the extension's work directory. If GitHub cannot be reached, a previously downloaded
   binary is used. Release assets exist for:

   | macOS | Linux (musl) | Windows |
   | --- | --- | --- |
   | `aarch64-apple-darwin` | `x86_64-unknown-linux-musl` | `x86_64-pc-windows-msvc` |
   | `x86_64-apple-darwin` | `aarch64-unknown-linux-musl` | `aarch64-pc-windows-msvc` |

To use a helper you built yourself (while working on it, or on a platform without a release asset),
build it, then put `server/target/release` on the `PATH` that Zed sees or point the setting at it:

```sh
cargo build --release --manifest-path server/Cargo.toml
```

```json
{ "lsp": { "tsgo-watch": { "binary": { "path": "/path/to/tsgo-watch-lsp" } } } }
```

> [!WARNING]
> With `binary.path` set, Zed starts the binary itself without asking the extension, so the
> fallback compiler is not installed. For projects without their own TypeScript 7, add
> `"arguments": ["--fallback-compiler", "/path/to/tsc"]` (the native `tsc` in
> `@typescript/typescript-<os>-<arch>/lib`), or put the helper on your `PATH` instead.

### The compiler

For every tsconfig the server uses the nearest TypeScript 7 above it: `typescript` >= 7 (the native
binary in `@typescript/typescript-<os>-<arch>`), otherwise `@typescript/native-preview`. Hoisted
installs and bun's isolated installs (`node_modules/.bun/…`) both work.

Unless `binary.path` is set, the extension asks the helper whether the worktree root has a compiler
(`tsgo-watch-lsp --has-compiler <root>`, through the `process:exec` extension capability). If it has
none, or the helper cannot be run, the extension installs the latest `typescript` into its own work
directory and passes it to the server as a fallback. Without any compiler the server says so once
and stays idle.

## Configuration

```json
{
  "lsp": {
    "tsgo-watch": {
      "binary": { "path": "…", "arguments": [], "env": {} },
      "initialization_options": {
        "openFiles": "suppress",
        "concurrency": 1
      }
    }
  }
}
```

| Option | Default | Description |
| --- | --- | --- |
| `openFiles` | `"suppress"` | `"suppress"` leaves files open in an editor to your regular TypeScript server, so errors are not shown twice. `"report"` reports them too. |
| `concurrency` | `1` | How many compiler processes may run at once in a workspace. Each holds a whole project in memory, so a higher value checks several monorepo projects at once and needs the memory of all of them (see [Performance](#performance)). |

> [!TIP]
> Running tsgo-watch as your only TypeScript server? Set `"openFiles": "report"`.

## How it works

<details>
<summary><strong>Project discovery</strong></summary>

Every `tsconfig.json` in the worktree is a project (`.gitignore` is respected; `node_modules` and
hidden directories are skipped), plus every config reachable through `references`. A change to a
`tsconfig*.json`, `package.json` or lockfile re-discovers the projects and re-checks all of them, and
so does a change to any other `.json` file that no program contains (a shared base config such as
`packages/typescript-config/base.json`, or a referenced config created later).

</details>

<details>
<summary><strong>Checks</strong></summary>

Each check runs, in the tsconfig's directory:

```sh
tsc -p <tsconfig> --noEmit --pretty false --incremental --tsBuildInfoFile <cache> --listFiles
```

The build info goes to the user cache directory (`$XDG_CACHE_HOME` or `~/.cache`,
`~/Library/Caches`, `%LOCALAPPDATA%`) under `tsgo-watch/`. No compiler process stays alive between
checks, and unless `concurrency` is raised the projects of a monorepo are checked one after the
other.

An error without a location is shown on the tsconfig, except TS2589 ("Type instantiation is
excessively deep"): the compiler reports that one without a location while it computes the
declaration signature of a changed file that exports a very large inferred type (an Elysia app),
although the check of that file passes.

</details>

<details>
<summary><strong>Triggers</strong></summary>

Zed reports changes on disk through `workspace/didChangeWatchedFiles` (saves, `git checkout`,
formatters, other tools), debounced for 150 ms.

- A changed file re-checks the projects whose last file list contains it.
- A new, deleted or unknown file also re-checks the projects whose directory contains it.
- A JavaScript or JSON file that no program contains and that `.gitignore` excludes (build output in
  `dist/`, `.next/`, `.turbo/`) is ignored.
- A file that a program contains counts even when it is gitignored, and so does every `.ts`, `.tsx`,
  `.mts` and `.cts` file, so a new generated source (a gitignored `src/api.gen.ts`) is checked when
  it appears.

Unsaved edits are not checked.

</details>

<details>
<summary><strong>Changes during a check</strong></summary>

A change to a project whose check is running stops that compiler, and a new check starts when it is
gone, so saving several times in a row never runs two compilers for one project. The stopped check
publishes nothing. After five stopped checks of a project in a row, the next one runs to the end, so
files that keep changing still get a result.

</details>

<details>
<summary><strong>Ownership of overlapping configs</strong></summary>

When configs overlap (a root config that is also the base of package configs), each file is reported
by one project: the deepest config directory above the file whose program contains it. Files that no
such project contains get the de-duplicated union. A dirty project that owns no file (a root config
that only shadows the packages) is not re-checked on every save, and its outdated results are hidden
until it runs again.

</details>

<details>
<summary><strong>Open files</strong></summary>

The server advertises pull diagnostics. Zed pulls them for files in an editor; the server answers
with an empty list and stops publishing for those files until they are closed. Zed also opens the
files listed in its diagnostics panel, without pulling them; for those the server keeps reporting
and, after 250 ms, asks Zed to refresh pulled diagnostics, so that the regular TypeScript server
takes them over.

</details>

## Performance

Synthetic project with 5000 files / 460k lines, TypeScript 7.0.2, one tsconfig, Linux:

| Measurement | Result |
| --- | --- |
| First complete result after start, no build info yet | 3.5 s |
| First complete result after start, with build info | 1.0 s |
| File saved → diagnostics updated (incl. 150 ms debounce) | 1.5–1.9 s |
| Server memory while idle | 7 MB |
| Compiler processes while idle | 0 |
| Compiler peak memory during a check | 1.3–1.9 GB |

`tsc --watch` re-checks faster (0.16 s) but keeps about 2 GB resident per project for as long as Zed
runs, which is why tsgo-watch runs one-shot checks instead.

A workspace of four projects with 4000 files each, all changed at once, on 12 cores:

| `concurrency` | Compiler peak memory | Last result after |
| --- | --- | --- |
| `1` (default) | 1.1 GB | 6.5 s |
| `3` | 3.1 GB | 4.4 s |

## Limitations

- **Project references are not built.** A project that references a composite project whose
  `.d.ts` files are not built reports TS6305. References are only followed to find configs.
- **Only `tsconfig.json` is discovered.** A config with another name that nothing references is not
  checked.
- **Files on disk only.** Diagnostics reflect saved files, not unsaved buffers.
- **Hand-over flicker with vtsls.** With `"suppress"`, open files and files in the diagnostics panel
  rely on your regular TypeScript server. With vtsls (which pushes diagnostics) the error count can
  jump for about a second while files change hands; with the `tsgo` extension it does not.
- **Stale errors from linked packages on Linux.** In a workspace whose packages are linked into
  `node_modules` (bun workspaces, for example), Zed reports a change to a package file on disk under
  its link path while the `tsgo` extension's server runs, and does not reload its buffer. If that
  file is open or listed in the diagnostics panel, the regular TypeScript server keeps reporting the
  errors of its old content after the file was fixed outside Zed. tsgo-watch's own results are not
  affected; editing or reopening the file clears them, and so does reopening the diagnostics panel
  tab. Seen with Zed 1.29.3; not checked on macOS or Windows.
- **JavaScript.** Files with `checkJs` are reported, but the server is registered for TypeScript and
  TSX only, so an open JavaScript file is not suppressed.
- **Cache cleanup.** Old build info files stay in the cache directory after a project is gone.
- **Gitignored directories.** Zed reports changes inside a gitignored directory only after that
  directory was expanded in the project panel. Until then, a generated file that a tsconfig includes
  from there (such as `.next/types/**/*.ts`) is picked up when something else re-checks its project.
- **`preserveSymlinks`.** With `preserveSymlinks: true`, files reached through workspace symlinks
  are listed under their `node_modules` link path and are not tracked, so a change in such a package
  does not re-check its consumers.

## Development

The repository has two crates: the Zed extension (`src/`, compiled to WebAssembly) and the language
server (`server/`).

```sh
# Language server
cd server
cargo fmt --check
cargo clippy --all-targets -- -D warnings
TSGO_WATCH_TEST_TSC=/path/to/@typescript/typescript-<os>-<arch>/lib/tsc cargo test

# Extension (repository root)
cargo build --release --target wasm32-wasip2
```

The integration tests start the real server against fixture workspaces (`server/tests/fixtures`)
with the real compiler from `TSGO_WATCH_TEST_TSC`. Without it they are skipped, unless `CI` is set.

### Releasing

Run **Actions → Release → Run workflow** with the new version (`x.y.z`, higher than the current
one). The workflow writes it into `extension.toml`, both `Cargo.toml` files and both `Cargo.lock`
files, commits that to `main`, tags the commit `v<version>`, builds the helper for every platform and
publishes the release.

> [!NOTE]
> A tag pushed by hand is only released when the files already carry its version.
> `.github/scripts/release-version.sh get` prints the current version.

Dependency updates, audits and the CI gate are described in
[`.github/MAINTENANCE.md`](.github/MAINTENANCE.md).
