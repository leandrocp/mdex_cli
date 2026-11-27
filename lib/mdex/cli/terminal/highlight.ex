defmodule MDEx.CLI.Terminal.Highlight do
  @moduledoc false

  alias MDEx.CLI.Terminal.Text

  @doc """
  Highlights every code block of `blocks`, a list of `{info, literal}`, in one
  render. Returns one `{lines, background}` per block, or `nil` for all of them
  when highlighting is off or fails.
  """
  def highlight_all([], _options), do: []
  def highlight_all(_blocks, nil), do: nil

  def highlight_all(blocks, syntax_highlight) do
    nodes =
      Enum.map(blocks, fn {info, literal} ->
        %MDEx.CodeBlock{info: info, literal: literal, fenced: true, fence_length: 3}
      end)

    case MDEx.to_html(%MDEx.Document{nodes: nodes}, syntax_highlight: syntax_highlight) do
      {:ok, html} ->
        parsed =
          html
          |> String.split("</pre>", trim: true)
          |> Enum.reject(&(String.trim(&1) == ""))
          |> Enum.map(&parse/1)

        if length(parsed) == length(blocks), do: parsed

      {:error, _} ->
        nil
    end
  end

  @doc false
  def parse(html) do
    tag = Regex.compile!("<(\\/?)([a-zA-Z]+)([^>]*)>|([^<]+)")

    {segments, _stack, bg} =
      tag
      |> Regex.scan(html, capture: :all_but_first)
      |> Enum.reduce({[], [%{}], nil}, fn
        ["", "pre", attrs], {segs, _stack, _bg} ->
          style = style(attrs)
          {segs, [Map.delete(style, :bg)], style[:bg]}

        ["", "span", attrs], {segs, [top | _] = stack, bg} ->
          {segs, [Map.merge(top, Map.delete(style(attrs), :bg)) | stack], bg}

        ["/", "span", _], {segs, [_ | rest], bg} when rest != [] ->
          {segs, rest, bg}

        [_, _, _], acc ->
          acc

        ["", "", "", text], {segs, [top | _] = stack, bg} ->
          {[{unescape(text), top} | segs], stack, bg}
      end)

    lines =
      segments
      |> Enum.reverse()
      |> Enum.flat_map(fn {text, style} ->
        text |> String.split("\n") |> Enum.map(&{&1, style}) |> Enum.intersperse(:break)
      end)
      |> Text.wrap(0)
      |> Enum.map(fn line -> Enum.reject(line, fn {text, _} -> text == "" end) end)
      |> drop_trailing_empty()

    {lines, bg}
  end

  defp drop_trailing_empty(lines) do
    lines |> Enum.drop_while(&(&1 == [])) |> Enum.reverse() |> Enum.drop_while(&(&1 == [])) |> Enum.reverse()
  end

  defp style(attrs) do
    case :binary.split(attrs, "style=\"") do
      [_, rest] ->
        [css | _] = :binary.split(rest, "\"")

        css
        |> String.split(";", trim: true)
        |> Enum.reduce(%{}, fn decl, acc ->
          case String.split(decl, ":", parts: 2) do
            [prop, value] -> declare(String.trim(prop), String.trim(value), acc)
            _ -> acc
          end
        end)

      _ ->
        %{}
    end
  end

  defp declare("color", value, acc), do: put_color(acc, :fg, value)
  defp declare("background-color", value, acc), do: put_color(acc, :bg, value)
  defp declare("font-weight", "bold", acc), do: Map.put(acc, :bold, true)
  defp declare("font-style", "italic", acc), do: Map.put(acc, :italic, true)
  defp declare("text-decoration", "underline", acc), do: Map.put(acc, :underline, true)
  defp declare(_, _, acc), do: acc

  defp put_color(acc, key, "#" <> hex) do
    case hex do
      <<r::binary-2, g::binary-2, b::binary-2, _::binary>> ->
        Map.put(acc, key, {String.to_integer(r, 16), String.to_integer(g, 16), String.to_integer(b, 16)})

      <<r::binary-1, g::binary-1, b::binary-1>> ->
        Map.put(acc, key, {String.to_integer(r <> r, 16), String.to_integer(g <> g, 16), String.to_integer(b <> b, 16)})

      _ ->
        acc
    end
  rescue
    ArgumentError -> acc
  end

  defp put_color(acc, _key, _value), do: acc

  defp unescape(text) do
    text
    |> String.replace("&lt;", "<")
    |> String.replace("&gt;", ">")
    |> String.replace("&quot;", "\"")
    |> String.replace("&#39;", "'")
    |> String.replace("&#x27;", "'")
    |> String.replace("&#123;", "{")
    |> String.replace("&#125;", "}")
    |> String.replace("&amp;", "&")
  end
end
