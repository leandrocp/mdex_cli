defmodule MDEx.CLI.Config do
  @moduledoc false

  alias MDEx.CLI.Options

  @names ["mdex.toml", "mdex.yml", "mdex.yaml"]
  @local [".mdex.toml", ".mdex.yml", ".mdex.yaml"]

  @doc "The config files that apply, in the order they are merged."
  def files(nil) do
    global = Enum.find(Enum.map(@names, &Path.join(dir(), &1)), &File.regular?/1)
    local = Enum.find(@local, &File.regular?/1)
    Enum.reject([global, local], &is_nil/1)
  end

  def files(path), do: [path]

  def dir do
    base =
      case System.get_env("XDG_CONFIG_HOME") do
        nil -> Path.join(System.user_home() || "~", ".config")
        "" -> Path.join(System.user_home() || "~", ".config")
        xdg -> xdg
      end

    Path.join(base, "mdex")
  end

  @doc "Loads `files` on top of `settings`."
  def load(settings, files) do
    Enum.reduce_while(files, {:ok, settings}, fn file, {:ok, acc} ->
      with {:ok, data} <- read(file),
           {:ok, acc} <- apply_data(acc, data) do
        {:cont, {:ok, acc}}
      else
        {:error, message} -> {:halt, {:error, "#{file}: #{message}"}}
      end
    end)
  end

  defp read(file) do
    with {:ok, text} <- File.read(file) do
      case Path.extname(file) do
        ".toml" -> decode_toml(text)
        ext when ext in [".yml", ".yaml"] -> decode_yaml(text)
        ext -> {:error, "unsupported config format #{ext}; use .toml or .yml"}
      end
    else
      {:error, reason} -> {:error, :file.format_error(reason) |> to_string()}
    end
  end

  defp decode_toml(text) do
    case Toml.decode(text) do
      {:ok, data} -> {:ok, data}
      {:error, {:invalid_toml, reason}} -> {:error, "invalid TOML: #{reason}"}
      {:error, reason} -> {:error, "invalid TOML: #{inspect(reason)}"}
    end
  end

  defp decode_yaml(text) do
    case YamlElixir.read_from_string(text) do
      {:ok, nil} -> {:ok, %{}}
      {:ok, data} when is_map(data) -> {:ok, data}
      {:ok, _} -> {:error, "expected a mapping at the top level"}
      {:error, %{message: message}} -> {:error, "invalid YAML: #{message}"}
      {:error, reason} -> {:error, "invalid YAML: #{inspect(reason)}"}
    end
  end

  defp apply_data(acc, data) do
    {preset, data} = Map.pop(data, "preset")
    acc = if preset, do: Options.set(acc, ["preset"], preset), else: {:ok, acc}

    Enum.reduce_while(data, acc, fn
      _, {:error, _} = error ->
        {:halt, error}

      {group, table}, {:ok, acc} when is_map(table) ->
        {:cont, reduce_table(acc, group, table)}

      {key, value}, {:ok, acc} ->
        {:cont, Options.set(acc, [key], normalize(value))}
    end)
  end

  defp reduce_table(acc, group, table) do
    Enum.reduce_while(table, {:ok, acc}, fn {key, value}, {:ok, acc} ->
      case Options.set(acc, [group, key], normalize(value)) do
        {:ok, acc} -> {:cont, {:ok, acc}}
        error -> {:halt, error}
      end
    end)
  end

  defp normalize(list) when is_list(list), do: Enum.map(list, &normalize/1)
  defp normalize(value), do: value
end
