# mdex

Render Markdown in the terminal, or convert it to HTML, XML, JSON, CommonMark, Quill Delta or Slack mrkdwn, with [MDEx](https://github.com/leandrocp/mdex).

> [!WARNING]
> mdex is still experimental: flags, config and output may change between releases.

![mdex rendering a Markdown file in the terminal](assets/demo.gif)

```sh
mdex README.md
mdex --to html --unsafe README.md -o README.html
cat notes.md | mdex --width 72 --highlight none
```

In the terminal it draws tables, links (clickable where the terminal supports OSC 8), emoji, alerts, task lists and syntax highlighted code, and wraps to the terminal's width. Output is plain when stdout is not a terminal or `NO_COLOR` is set.

## Install

On macOS or Linux, arm64 or x86_64:

```sh
curl -fsSL https://mdelixir.dev/install-cli.sh | sh
```

The script downloads the release for your machine, checks it against its `.sha256`, and installs `mdex` to `~/.local/bin`. Set `MDEX_INSTALL_DIR` to install elsewhere or `MDEX_VERSION=0.1.0` to pin a release.

With [Homebrew](https://github.com/leandrocp/homebrew-mdex):

```sh
brew trust --tap leandrocp/mdex
brew tap leandrocp/mdex
brew install mdex
```

Or download `mdex-<target>.tar.gz` from the [releases](https://github.com/leandrocp/mdex_cli/releases), check it against its `.sha256`, and put `mdex` on your `PATH`.

## Options

Every MDEx option is a flag: `--table`, `--no-autolink`, `--footnotes`, `--header-ids=PREFIX`, `--list-style=star`. When a name clashes, prefix it with its group: `--render-width`, `--extension-table`. Any option can also be set by name with `--set render.unsafe=true` or `--set sanitize.rm_tags=a`.

`--gfm` (the default) and `--commonmark` choose which extensions start on, before the flags that follow or precede them.

Syntax highlighting uses the same engines as MDEx: `--highlight syntect` (default), `--highlight lumis` or `--highlight none`, with `--theme NAME`.

`mdex --help` lists the CLI's flags and `mdex --list-options` every MDEx option with its default.

## Config

Settings are read from `$XDG_CONFIG_HOME/mdex/mdex.toml` (`~/.config/mdex`), then `./.mdex.toml`, and flags win over both. YAML works too (`mdex.yml`, `.mdex.yml`), and `--config FILE` replaces both files.

```toml
preset = "gfm"
highlight = "syntect"
theme = "Dracula"

[extension]
footnotes = true

[render]
unsafe = true
```

`mdex --print-config` prints the settings in effect, in this format.

## Building

`mdex` is an Elixir app packed into a single binary with [ampoule](https://github.com/filipecabaco/ampoule). [mise](https://mise.jdx.dev) installs Erlang, Elixir, Rust and ampoule, then the dependencies, the wasi-sdk and the NIF kit:

```sh
mise run setup
mise run test
mise run release
```

`mise run release` writes `_build/prod/ampoule/mdex-<target>` for macOS and Linux, on arm64 and x86_64.

Conventional commits on `main` keep a release pull request up to date with the next version and changelog. Merging it tags a draft release, and the publish workflow packs every target, runs each binary on its platform, attaches `mdex-<target>.tar.gz` with its `.sha256` and build attestation, and publishes the release.

`mise run demo` records `assets/demo.gif` from `assets/demo.tape` with the packed binary; it needs [VHS](https://github.com/charmbracelet/vhs).

## Benchmarks

`bench/throughput.exs` times the same MDEx calls inside the VM, so the packed binary and a regular Elixir project compare without their start-up time:

```sh
MIX_ENV=prod mix run bench/throughput.exs FILE
mdex --vm eval "$(cat bench/throughput.exs)" FILE
```
