defmodule MDEx.CLI do
  @moduledoc """
  `mdex`: render Markdown in the terminal, or convert it to HTML, XML, JSON,
  CommonMark, Quill Delta or Slack mrkdwn, with every MDEx option as a flag.
  """

  alias MDEx.CLI.{Config, Options, Terminal}

  @version Mix.Project.config()[:version]

  @formats ~w(terminal html xml json markdown delta slack)

  def main(args) do
    if pwd = System.get_env("PWD"), do: File.cd(pwd)

    case run(args) do
      :ok ->
        :ok

      {:error, message} ->
        IO.puts(:stderr, "mdex: " <> message)
        System.halt(2)
    end
  end

  def run(args) do
    with {:ok, parsed, files} <- Options.parse(args) do
      cond do
        parsed[:help] -> IO.write(help())
        parsed[:version] -> IO.puts("mdex #{@version} (MDEx #{Application.spec(:mdex, :vsn)})")
        parsed[:list_options] -> IO.write(list_options())
        true -> render(parsed, files)
      end
    end
  end

  defp render(parsed, files) do
    with {:ok, settings} <- Config.load(defaults(), Config.files(parsed[:config])),
         {:ok, settings} <- Options.apply_flags(settings, parsed),
         :ok <- check_format(settings.to) do
      if parsed[:print_config] do
        IO.write(print_config(settings))
      else
        with {:ok, sources} <- read_sources(files),
             {:ok, output} <- convert(sources, settings) do
          write(output, settings[:output])
        end
      end
    end
  end

  defp defaults do
    %{
      mdex: [extension: Options.gfm() ++ [shortcodes: true, front_matter_delimiter: "---"], parse: [], render: [], sanitize: nil],
      to: "terminal",
      highlight: :syntect,
      theme: nil
    }
  end

  defp check_format(format) when format in @formats, do: :ok
  defp check_format(format), do: {:error, "unknown format #{inspect(format)}; use one of #{Enum.join(@formats, ", ")}"}

  defp read_sources([]), do: read_sources(["-"])

  defp read_sources(files) do
    Enum.reduce_while(files, {:ok, []}, fn
      "-", {:ok, acc} ->
        {:cont, {:ok, [IO.read(:stdio, :eof) |> to_string() | acc]}}

      file, {:ok, acc} ->
        case File.read(file) do
          {:ok, text} -> {:cont, {:ok, [text | acc]}}
          {:error, reason} -> {:halt, {:error, "#{file}: #{:file.format_error(reason)}"}}
        end
    end)
    |> case do
      {:ok, sources} -> {:ok, Enum.reverse(sources)}
      error -> error
    end
  end

  defp convert(sources, settings) do
    markdown = Enum.join(sources, "\n\n")
    options = mdex_options(settings)

    result =
      case settings.to do
        "terminal" -> terminal(markdown, options, settings)
        "html" -> MDEx.to_html(markdown, options)
        "xml" -> MDEx.to_xml(markdown, options)
        "json" -> MDEx.to_json(markdown, options)
        "delta" -> with {:ok, d} <- MDEx.to_delta(markdown, options), do: {:ok, JSON.encode!(d)}
        "slack" -> MDEx.to_slack(markdown, options)
        "markdown" -> with {:ok, doc} <- MDEx.parse_document(markdown, options), do: MDEx.to_markdown(doc, options)
      end

    case result do
      {:ok, out} -> {:ok, out}
      {:error, %{__exception__: true} = e} -> {:error, Exception.message(e)}
      {:error, other} -> {:error, inspect(other)}
    end
  end

  defp terminal(markdown, options, settings) do
    with {:ok, doc} <- MDEx.parse_document(markdown, Keyword.delete(options, :syntax_highlight)) do
      tty? = tty?()
      color = Map.get_lazy(settings, :color, fn -> tty? and is_nil(System.get_env("NO_COLOR")) end)

      {:ok,
       Terminal.render(doc,
         width: settings[:width] || columns(),
         color: color or System.get_env("FORCE_COLOR") not in [nil, "", "0"],
         hyperlinks: Map.get_lazy(settings, :hyperlinks, fn -> tty? and hyperlinks?() end),
         light: Map.get_lazy(settings, :light, &light?/0),
         syntax_highlight: options[:syntax_highlight]
       )}
    end
  end

  @doc false
  def mdex_options(settings) do
    settings.mdex
    |> Keyword.put(:syntax_highlight, syntax_highlight(settings))
  end

  defp syntax_highlight(%{highlight: nil}), do: nil

  defp syntax_highlight(%{highlight: :syntect, theme: theme}) do
    [engine: :syntect, opts: [theme: theme || "Monokai Extended"]]
  end

  defp syntax_highlight(%{highlight: :lumis, theme: theme}) do
    [engine: :lumis, opts: [formatter: {:html_inline, theme: theme || "github_dark"}]]
  end

  defp write(output, nil), do: write(output, "-")
  defp write(output, "-"), do: IO.write(if(String.ends_with?(output, "\n"), do: output, else: output <> "\n"))

  defp write(output, path) do
    case File.write(path, output) do
      :ok -> :ok
      {:error, reason} -> {:error, "#{path}: #{:file.format_error(reason)}"}
    end
  end

  defp tty? do
    case System.get_env("MDEX_TTY") do
      nil -> match?({:ok, _}, :io.columns())
      value -> value not in ["0", "false", ""]
    end
  end

  defp columns do
    with nil <- System.get_env("COLUMNS"),
         {:ok, n} <- :io.columns() do
      min(n, 100)
    else
      cols when is_binary(cols) ->
        case Integer.parse(cols) do
          {n, _} when n > 0 -> min(n, 100)
          _ -> 80
        end

      _ ->
        80
    end
  end

  defp hyperlinks? do
    term = System.get_env("TERM", "")
    program = System.get_env("TERM_PROGRAM", "")

    program in ~w(iTerm.app WezTerm vscode ghostty Hyper Tabby rio) or
      String.contains?(term, "kitty") or String.contains?(term, "ghostty") or
      System.get_env("WT_SESSION") != nil or
      vte_version() >= 5000
  end

  defp vte_version do
    case Integer.parse(System.get_env("VTE_VERSION", "0")) do
      {n, _} -> n
      :error -> 0
    end
  end

  defp light? do
    case System.get_env("COLORFGBG") do
      nil -> false
      value -> (value |> String.split(";") |> List.last()) in ["7", "15"]
    end
  end

  defp help do
    """
    mdex #{@version}: render Markdown in the terminal or convert it with MDEx

    usage: mdex [options] [FILE...]       FILE defaults to stdin; - reads stdin

    output:
      -t, --to FORMAT        #{Enum.join(@formats, ", ")} (default: terminal)
      -o, --output FILE      write to FILE instead of stdout
      -w, --width N          wrap terminal output at N columns (default: terminal width, at most 100)
          --[no-]color       escape codes (default: when stdout is a terminal and NO_COLOR is unset)
          --[no-]hyperlinks  clickable OSC 8 links (default: in terminals known to support them)
          --light, --dark    colors for the terminal background (default: from COLORFGBG)

    syntax highlighting:
          --highlight ENGINE syntect, lumis or none (default: syntect)
          --theme NAME       the engine's theme (syntect: "Monokai Extended", lumis: github_dark)

    markdown:
          --preset NAME      gfm (default) or commonmark: which extensions start on
          --gfm, --commonmark  shorthand for --preset
          --[no-]sanitize    clean the HTML with ammonia's defaults
      -s, --set KEY=VALUE    any option by name: --set render.width=80, --set sanitize.rm_tags=a

      Every MDEx option is a flag: --table, --no-autolink, --footnotes, --unsafe,
      --header-ids=PREFIX, --list-style=star... Prefix with its group when names
      clash: --extension-table, --render-escape. `mdex --list-options` lists them all.

    config:
      -c, --config FILE      use FILE instead of the config files below
          --print-config     print the settings in effect, as TOML, and exit
      Config is read from #{Path.join(Config.dir(), "mdex.toml")} (or mdex.yml),
      then ./.mdex.toml (or .mdex.yml); flags win over both.

      -h, --help             this help
      -v, --version          the version
          --list-options     every MDEx option with its type and default
    """
  end

  defp list_options do
    flags = Options.flags()

    Options.mdex_options()
    |> Enum.group_by(fn {group, _, _} -> group end)
    |> Enum.sort_by(fn {group, _} -> Enum.find_index([:extension, :parse, :render], &(&1 == group)) end)
    |> Enum.map(fn {group, options} ->
      lines =
        Enum.map(options, fn {^group, key, spec} ->
          names =
            for {name, ^group, ^key, _} <- flags do
              "--" <> String.replace(to_string(name), "_", "-")
            end

          flag = names |> Enum.sort_by(&String.length/1) |> hd()
          value = if spec[:type] == :boolean, do: "", else: "=" <> placeholder(spec[:type])
          default = if spec[:default] in [nil, false], do: "", else: " (default: #{inspect(spec[:default])})"
          doc = spec[:doc] |> to_string() |> first_sentence()
          "  #{String.pad_trailing(flag <> value, 38)} #{doc}#{default}"
        end)

      "#{group} (config: [#{group}], --set #{group}.KEY=VALUE)\n" <> Enum.join(lines, "\n") <> "\n"
    end)
    |> Enum.join("\n")
  end

  defp placeholder({:in, %Range{}}), do: "N"
  defp placeholder({:in, values}), do: Enum.join(values, "|")
  defp placeholder(_), do: "STRING"

  defp first_sentence(doc) do
    doc
    |> String.replace(~r/\[([^\]]+)\]\([^)]+\)/, "\\1")
    |> String.replace("`", "")
    |> String.split(~r/(?<=\.)\s|\n/, parts: 2)
    |> hd()
    |> String.slice(0, 90)
  end

  defp print_config(settings) do
    top =
      for {key, value} <- Map.drop(settings, [:mdex]) |> Map.update!(:highlight, &(&1 || :none)), not is_nil(value) do
        "#{key} = #{toml(value)}"
      end

    tables =
      for {group, options} <- settings.mdex, is_list(options), options != [] do
        "\n[#{group}]\n" <> Enum.map_join(Enum.sort(options), "\n", fn {k, v} -> "#{k} = #{toml(v)}" end)
      end

    Enum.join(Enum.sort(top), "\n") <> "\n" <> Enum.join(tables, "\n") <> "\n"
  end

  defp toml(v) when is_atom(v) and not is_boolean(v), do: inspect(to_string(v))
  defp toml(v) when is_binary(v), do: inspect(v)
  defp toml(v) when is_list(v), do: "[" <> Enum.map_join(v, ", ", &toml/1) <> "]"
  defp toml(%{} = v), do: "{ " <> Enum.map_join(v, ", ", fn {k, x} -> "#{inspect(to_string(k))} = #{toml(x)}" end) <> " }"
  defp toml(v), do: to_string(v)
end
