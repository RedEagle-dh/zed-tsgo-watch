<img src="assets/icon.svg" width="64" height="64" alt="">

# tsgo-watch

A Zed extension that keeps the whole codebase type-checked with TypeScript 7 and reports the
errors as ordinary diagnostics, also for files you never opened. After a refactoring, the project
panel and the project diagnostics panel (`diagnostics: deploy`) show which files broke.

Zed's TypeScript language servers only check open buffers, and TypeScript 7 has no workspace
diagnostics. tsgo-watch adds a small language server, `tsgo-watch-lsp`, that runs one-shot
incremental `tsc` checks per tsconfig whenever files change on disk and publishes the results for
every file. Keep your regular TypeScript server (the `tsgo` extension or Zed's built-in vtsls) for
editing; tsgo-watch only adds the files it does not cover.

## Install

tsgo-watch is not in the Zed extension registry. Install it as a dev extension:

1. Zed compiles the extension on your machine, which needs:
   - Rust from [rustup](https://rustup.rs) with a default toolchain: `rustup default stable`.
   - A C compiler (`cc`) on the `PATH` that Zed sees, for the build scripts of dependencies,
     although the extension itself is WebAssembly: `build-essential` on Debian and Ubuntu, `gcc`
     on Fedora, `base-devel` on Arch, the Xcode Command Line Tools on macOS.
2. Clone this repository and run `zed: install dev extension` from the command palette, choosing
   the repository root (the directory with `extension.toml`, not `server`).
3. If your settings set `language_servers` for TypeScript or TSX (the `tsgo` extension's README
   suggests that), Zed starts only the servers that list allows. Add `"tsgo-watch"` or `"..."` to
   it, for both languages; otherwise tsgo-watch is not started and nothing reports an error. A
   project's `.zed/settings.json` overrides your user settings, so check both:
   ```json
   {
     "languages": {
       "TypeScript": {
         "language_servers": ["typescript-ls", "tsgo-watch", "!vtsls", "!typescript-language-server", "..."]
       },
       "TSX": {
         "language_servers": ["typescript-ls", "tsgo-watch", "!vtsls", "!typescript-language-server", "..."]
       }
     }
   }
   ```
4. Open a TypeScript file. The language server starts with it: the language server menu in Zed's
   status bar lists `tsgo-watch`, and a `tsgo-watch-lsp` process runs.

### The helper binary

The extension looks for `tsgo-watch-lsp` in this order:

1. `lsp.tsgo-watch.binary.path` in your Zed settings (with optional `arguments` and `env`). Zed
   then starts that binary itself without asking the extension, so the fallback compiler is not
   installed automatically: for projects without their own TypeScript 7, add
   `"arguments": ["--fallback-compiler", "/path/to/tsc"]` (the native `tsc` in
   `@typescript/typescript-<os>-<arch>/lib`), or put the helper on your `PATH` instead.
2. `tsgo-watch-lsp` on your `PATH`.
3. The latest release of this repository on GitHub: the asset
   `tsgo-watch-lsp-<target>.gz` for your platform (`aarch64-apple-darwin`, `x86_64-apple-darwin`,
   `x86_64-unknown-linux-musl`, `aarch64-unknown-linux-musl`, `x86_64-pc-windows-msvc`,
   `aarch64-pc-windows-msvc`), cached in the extension's work directory. If GitHub cannot be
   reached, a previously downloaded binary is used.

To use a helper you built yourself instead of the released one, for example while working on it
or on a platform without a release asset, build it and use option 1 or 2:

```sh
cargo build --release --manifest-path server/Cargo.toml
```

Then put `server/target/release` on the `PATH` that Zed sees, or point the setting at the binary:

```json
{ "lsp": { "tsgo-watch": { "binary": { "path": "/path/to/tsgo-watch-lsp" } } } }
```

### The compiler

For every tsconfig the server uses the nearest TypeScript 7 above it: `typescript` >= 7 (the
native binary in `@typescript/typescript-<os>-<arch>`), otherwise `@typescript/native-preview`.
Hoisted installs and bun's isolated installs (`node_modules/.bun/…`) both work; `node` is not
needed. Unless `binary.path` is set, the extension asks the helper binary whether the worktree
root has one (`tsgo-watch-lsp --has-compiler <root>`, which uses the `process:exec` extension
capability). If it has neither, or the helper cannot be run, the extension installs the latest
`typescript` into its own work directory (like the `tsgo` extension) and passes it to the server
as a fallback. Without any compiler the server says so once and stays idle.

## Settings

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

- `openFiles`: `"suppress"` (default) leaves files that are open in an editor to your regular
  TypeScript server, so errors are not shown twice. `"report"` reports them too. Use `"report"`
  if you run no other TypeScript server.
- `concurrency`: how many compiler processes may run at once in a workspace. Default: 1, because
  each one holds a whole project in memory. A higher value checks several projects of a monorepo
  at the same time and needs the memory of all of them at the same time (see [Measured](#measured)).

## How it works

- **Projects.** Every `tsconfig.json` in the worktree is a project (`.gitignore` is respected;
  `node_modules` and hidden directories are skipped), plus every config reachable through
  `references` (for example Vite's `tsconfig.app.json` and `tsconfig.node.json`). A change to a
  `tsconfig*.json`, `package.json` or lockfile re-discovers the projects and re-checks all of them,
  and so does a change to any other `.json` file that no program contains (a shared base config
  such as `packages/typescript-config/base.json`, or a referenced config created later).
- **Checks.** `tsc -p <tsconfig> --noEmit --pretty false --incremental --tsBuildInfoFile <cache>
  --listFiles`, run in the tsconfig's directory. The build info goes to the user cache directory
  (`$XDG_CACHE_HOME` or `~/.cache`, `~/Library/Caches`, `%LOCALAPPDATA%`) under `tsgo-watch/`, so
  nothing is written into the repository. No compiler process stays alive between checks, and
  unless `concurrency` is raised only one runs at a time: the projects of a monorepo are checked
  one after the other. An
  error without a location is shown on the tsconfig, except TS2589 ("Type instantiation is
  excessively deep"): the compiler reports that one without a location while it computes the
  declaration signature of a changed file that exports a very large inferred type (an Elysia
  app), although the check of that file passes.
- **Triggers.** Zed reports changes on disk through `workspace/didChangeWatchedFiles` (saves,
  `git checkout`, formatters, other tools). Events are debounced for 150 ms. A changed file
  re-checks the projects whose last file list contains it; a new, deleted or unknown file also
  re-checks the projects whose directory contains it. A JavaScript or JSON file that no program
  contains and that `.gitignore` excludes (build output in `dist/`, `.next/`, `.turbo/`) is
  ignored. A file that a program contains counts even when it is gitignored, and so does every
  `.ts`, `.tsx`, `.mts` and `.cts` file, so that a new generated source (a gitignored
  `src/api.gen.ts`) is checked when it appears. Unsaved edits are not checked.
- **Changes during a check.** A change to a project whose check is running stops that compiler,
  and a new check starts when it is gone, so saving several times in a row never runs two
  compilers for one project. The stopped check publishes nothing. After five checks of a project
  were stopped in a row, the next one runs to the end, so that files that keep changing still get
  a result.
- **Ownership.** When configs overlap (a root config that is also the base of package configs),
  each file is reported by one project: the deepest config directory above the file whose program
  contains it. Files that no such project contains get the de-duplicated union. A dirty project
  that owns no file (a root config that only shadows the packages) is not re-checked on every
  save, and its outdated results are hidden until it runs again.
- **Open files.** The server advertises pull diagnostics. Zed pulls them for files in an editor;
  the server answers with an empty list and stops publishing for those files until they are
  closed. Zed also opens the files listed in its diagnostics panel, without pulling them; for
  those the server keeps reporting and, after 250 ms, asks Zed to refresh pulled diagnostics, so
  that the regular TypeScript server takes them over.

## Measured

Synthetic project with 5000 files / 460k lines, TypeScript 7.0.2, one tsconfig, Linux:

| | |
| --- | --- |
| First complete result after start, no build info yet | 3.5 s |
| First complete result after start, with build info | 1.0 s |
| File saved → diagnostics updated (incl. 150 ms debounce) | 1.5–1.9 s |
| Server memory while idle | 7 MB |
| Compiler processes while idle | 0 |
| Compiler peak memory during a check | 1.3–1.9 GB |

`tsc --watch` re-checks faster (0.16 s) but keeps about 2 GB resident per project for as long as
Zed runs, which is why tsgo-watch runs one-shot checks instead.

A workspace of four projects with 4000 files each, all changed at once, on 12 cores: with one
compiler at a time the compilers peak at 1.1 GB and the last result arrives after 6.5 s; with
`concurrency: 3` they peak at 3.1 GB together and the last result arrives after 4.4 s.

## Limits

- Composite project references are not built: a project that references a composite project
  whose `.d.ts` files are not built reports TS6305. References are only followed to find configs.
- Only `tsconfig.json` files and their references are discovered; a config with another name that
  nothing references is not checked.
- Diagnostics reflect the files on disk, not unsaved buffers.
- With `"suppress"`, files open in an editor and files shown in the diagnostics panel rely on your
  regular TypeScript server. With vtsls (which pushes diagnostics) the error count can jump for
  about a second while files change hands; with the `tsgo` extension it does not.
- On Linux, in a workspace whose packages are linked into `node_modules` (bun workspaces, for
  example), Zed reports a change to a package file on disk under its link path while the `tsgo`
  extension's server runs, and does not reload its buffer. If that file is open in an editor or
  listed in the diagnostics panel, the regular TypeScript server keeps reporting the errors of its
  old content after the file was fixed outside Zed (for example by `git checkout` or a formatter).
  tsgo-watch's own results are not affected. Editing or reopening the file clears them, and so
  does closing the diagnostics panel tab and opening it again. Seen with Zed 1.29.3; not checked
  on macOS or Windows.
- JavaScript files with `checkJs` are reported, but the server is registered for TypeScript and
  TSX only, so an open JavaScript file is not suppressed.
- Old build info files stay in the cache directory after a project is gone.
- Zed reports changes inside a gitignored directory only after that directory was expanded in the
  project panel. Until then, a generated file that a tsconfig includes from there (such as
  `.next/types/**/*.ts`) is picked up when something else re-checks its project.
- With `preserveSymlinks: true` in a tsconfig, files reached through workspace symlinks are listed
  under their `node_modules` link path and are not tracked, so a change in such a package does not
  re-check its consumers.

## Development

```sh
cd server
cargo fmt --check
cargo clippy --all-targets -- -D warnings
TSGO_WATCH_TEST_TSC=/path/to/@typescript/typescript-<os>-<arch>/lib/tsc cargo test
```

The integration tests start the real server against fixture workspaces with the real compiler
from `TSGO_WATCH_TEST_TSC`. Without it they are skipped, unless `CI` is set.

The extension (repository root) builds with `cargo build --release --target wasm32-wasip2`.

## Releasing

Run **Actions → Release → Run workflow** with the new version (`x.y.z`, higher than the current
one). The workflow writes it into `extension.toml`, both `Cargo.toml` files and both `Cargo.lock`
files, commits that to `main`, tags the commit `v<version>`, builds the helper for every platform
and publishes the release. A tag pushed by hand is only released when the files already carry its
version. `.github/scripts/release-version.sh get` prints the current version.

## License

MIT
