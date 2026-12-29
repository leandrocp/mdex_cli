defmodule MDEx.CLI.Options do
  @moduledoc false

  @groups [:extension, :parse, :render]

  @cli_switches [
    to: :string,
    output: :string,
    width: :integer,
    color: :boolean,
    hyperlinks: :boolean,
    light: :boolean,
    dark: :boolean,
    highlight: :string,
    theme: :string,
    sanitize: :boolean,
    preset: :string,
    gfm: :boolean,
    commonmark: :boolean,
    config: :string,
    set: :keep,
    help: :boolean,
    version: :boolean,
    list_options: :boolean,
    print_config: :boolean
  ]

  @aliases [t: :to, o: :output, w: :width, h: :help, v: :version, c: :config, s: :set]

  @gfm [strikethrough: true, table: true, autolink: true, tasklist: true, tagfilter: true, footnotes: true, alerts: true]

  @doc "Every MDEx option as `{group, key, spec}`."
  def mdex_options do
    schema = MDEx.Document.options_schema()
    for group <- @groups, {key, spec} <- schema[group][:keys], do: {group, key, spec}
  end

  @doc "The flags for MDEx options: `{switch_name, group, key, spec}`, prefixed and short."
  def flags do
    options = mdex_options()
    counts = Enum.frequencies_by(options, fn {_, key, _} -> key end)

    Enum.flat_map(options, fn {group, key, spec} ->
      prefixed = {:"#{group}_#{key}", group, key, spec}

      if counts[key] == 1 and not Keyword.has_key?(@cli_switches, key),
        do: [{key, group, key, spec}, prefixed],
        else: [prefixed]
    end)
  end

  defp switch_type(spec) do
    case spec[:type] do
      :boolean -> :boolean
      {:in, %Range{}} -> :integer
      :non_neg_integer -> :integer
      _ -> :string
    end
  end

  def switches, do: @cli_switches ++ Enum.map(flags(), fn {name, _, _, spec} -> {name, switch_type(spec)} end)

  def gfm, do: @gfm

  @doc """
  Parses argv into `{settings, files}` where settings is a map with `:mdex`
  (MDEx options as a nested keyword list) and the CLI's own keys. Errors are
  `{:error, message}`.
  """
  def parse(argv) do
    case OptionParser.parse(argv, strict: switches(), aliases: @aliases) do
      {parsed, files, []} -> {:ok, parsed, files}
      {_, _, [{flag, nil} | _]} -> {:error, unknown(flag)}
      {_, _, [{flag, value} | _]} -> {:error, "invalid value #{inspect(value)} for #{flag}"}
    end
  end

  defp unknown(flag) do
    names = Enum.map(switches(), fn {name, _} -> "--" <> String.replace(to_string(name), "_", "-") end)
    bare = String.replace_prefix(flag, "--no-", "--")

    case Enum.max_by(names, &String.jaro_distance(&1, bare), fn -> nil end) do
      nil -> "unknown option #{flag}"
      best -> if String.jaro_distance(best, bare) > 0.8, do: "unknown option #{flag}, did you mean #{best}?", else: "unknown option #{flag}"
    end
  end

  @doc "Applies parsed flags on top of settings (from presets and the config file)."
  def apply_flags(settings, parsed) do
    by_name = Map.new(flags(), fn {name, group, key, spec} -> {name, {group, key, spec}} end)
    {presets, flags} = Enum.split_with(parsed, fn {name, _} -> name in [:preset, :gfm, :commonmark] end)

    Enum.reduce_while(presets ++ flags, {:ok, settings}, fn {name, value}, {:ok, acc} ->
      result =
        case Map.fetch(by_name, name) do
          {:ok, {group, key, spec}} -> put_mdex(acc, group, key, spec, value)
          :error -> put_cli(acc, name, value)
        end

      case result do
        {:ok, acc} -> {:cont, {:ok, acc}}
        {:error, _} = error -> {:halt, error}
      end
    end)
  end

  defp put_cli(acc, :set, assignment) do
    case String.split(assignment, "=", parts: 2) do
      [path, value] -> set(acc, String.split(path, "."), parse_scalar(value))
      _ -> {:error, "--set expects group.key=value, got #{inspect(assignment)}"}
    end
  end

  defp put_cli(acc, :gfm, true), do: {:ok, preset(acc, "gfm")}
  defp put_cli(acc, :commonmark, true), do: {:ok, preset(acc, "commonmark")}
  defp put_cli(acc, :gfm, false), do: {:ok, preset(acc, "commonmark")}
  defp put_cli(acc, :commonmark, false), do: {:ok, acc}

  defp put_cli(acc, :preset, name) when name in ["gfm", "commonmark"], do: {:ok, preset(acc, name)}
  defp put_cli(_acc, :preset, name), do: {:error, "unknown preset #{inspect(name)}; use gfm or commonmark"}

  defp put_cli(acc, :dark, true), do: {:ok, Map.put(acc, :light, false)}
  defp put_cli(acc, :dark, false), do: {:ok, Map.put(acc, :light, true)}

  defp put_cli(acc, :highlight, engine) when engine in ["none", "off", "false"], do: {:ok, Map.put(acc, :highlight, nil)}
  defp put_cli(acc, :highlight, engine) when engine in ["lumis", "syntect"], do: {:ok, Map.put(acc, :highlight, String.to_atom(engine))}
  defp put_cli(_acc, :highlight, engine), do: {:error, "unknown highlighter #{inspect(engine)}; use lumis, syntect or none"}

  defp put_cli(acc, :sanitize, value), do: {:ok, put_in(acc, [:mdex, :sanitize], if(value, do: MDEx.Document.default_sanitize_options()))}

  defp put_cli(acc, name, _value) when name in [:config, :print_config, :help, :version, :list_options], do: {:ok, acc}
  defp put_cli(acc, name, value), do: {:ok, Map.put(acc, name, value)}

  @doc "Resets the extensions to a preset."
  def preset(settings, "commonmark"),
    do: update_in(settings, [:mdex, :extension], &Keyword.merge(&1, Keyword.new(@gfm, fn {key, _} -> {key, false} end)))

  def preset(settings, "gfm"), do: update_in(settings, [:mdex, :extension], &Keyword.merge(&1, @gfm))

  @doc "Sets `group.key` (or a CLI setting) from a config file or `--set`."
  def set(acc, [group, key], value) when group in ["extension", "parse", "render"] do
    group = String.to_existing_atom(group)

    case Enum.find(mdex_options(), fn {g, k, _} -> g == group and to_string(k) == key end) do
      {_, key, spec} -> put_mdex(acc, group, key, spec, value)
      nil -> {:error, suggest("unknown option #{group}.#{key}", key, for({^group, k, _} <- mdex_options(), do: "#{group}.#{k}"))}
    end
  end

  def set(acc, ["sanitize"], value) when is_boolean(value), do: put_cli(acc, :sanitize, value)

  def set(acc, ["sanitize", key], value) do
    keys = MDEx.Document.sanitize_options_schema() |> Keyword.keys() |> Enum.map(&to_string/1)

    if key in keys do
      base = get_in(acc, [:mdex, :sanitize]) || MDEx.Document.default_sanitize_options()
      {:ok, put_in(acc, [:mdex, :sanitize], Keyword.put(base, String.to_existing_atom(key), value))}
    else
      {:error, suggest("unknown option sanitize.#{key}", key, Enum.map(keys, &"sanitize.#{&1}"))}
    end
  end

  def set(acc, [key], value) do
    case Enum.find(@cli_switches, fn {name, _} -> to_string(name) == key end) do
      nil -> {:error, suggest("unknown option #{key}", key, Enum.map(@cli_switches, fn {n, _} -> to_string(n) end))}
      {name, type} -> if cli_type?(type, value), do: put_cli(acc, name, value), else: {:error, "invalid value #{inspect(value)} for #{key}"}
    end
  end

  def set(_acc, path, _value), do: {:error, "unknown option #{Enum.join(path, ".")}"}

  defp cli_type?(:boolean, v), do: is_boolean(v)
  defp cli_type?(:integer, v), do: is_integer(v)
  defp cli_type?(:string, v), do: is_binary(v)
  defp cli_type?(:keep, v), do: is_binary(v)

  defp suggest(message, key, candidates) do
    last = fn candidate -> candidate |> String.split(".") |> List.last() end

    case Enum.max_by(candidates, &String.jaro_distance(last.(&1), key), fn -> nil end) do
      nil -> message
      best -> if String.jaro_distance(last.(best), key) > 0.8, do: "#{message}, did you mean #{best}?", else: message
    end
  end

  defp put_mdex(acc, group, key, spec, value) do
    case cast(spec[:type], value) do
      {:ok, value} -> {:ok, update_in(acc, [:mdex, group], &Keyword.put(&1, key, value))}
      :error -> {:error, "invalid value #{inspect(value)} for #{group}.#{key} (expected #{describe(spec[:type])})"}
    end
  end

  defp cast(:boolean, v) when is_boolean(v), do: {:ok, v}
  defp cast({:in, %Range{} = range}, v), do: if(v in range, do: {:ok, v}, else: :error)
  defp cast({:or, [nil, {:custom, _, :validate_utf8, _}]}, v) when is_binary(v), do: {:ok, v}
  defp cast({:or, [nil, {:custom, _, :validate_utf8, _}]}, v) when v in [nil, false], do: {:ok, nil}

  defp cast({:in, allowed}, v) when is_binary(v) do
    case Enum.find(allowed, &(to_string(&1) == v)) do
      nil -> :error
      atom -> {:ok, atom}
    end
  end

  defp cast(_, _), do: :error

  def describe(:boolean), do: "true or false"
  def describe({:in, %Range{first: first}}), do: "an integer, #{first} or more"
  def describe({:or, [nil, {:custom, _, :validate_utf8, _}]}), do: "a string"
  def describe({:in, allowed}), do: Enum.join(allowed, ", ")
  def describe(other), do: inspect(other)

  defp parse_scalar("true"), do: true
  defp parse_scalar("false"), do: false

  defp parse_scalar(value) do
    case Integer.parse(value) do
      {int, ""} -> int
      _ -> value
    end
  end
end
