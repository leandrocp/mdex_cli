defmodule MDEx.CLI.Terminal.Text do
  @moduledoc false

  @type style :: map()
  @type segment :: {String.t(), style()} | :break

  @emoji_presentation_selector "\u{FE0F}"

  @sgr %{
    bold: "1",
    dim: "2",
    italic: "3",
    underline: "4",
    reverse: "7",
    strike: "9"
  }

  @colors %{
    black: 30,
    red: 31,
    green: 32,
    yellow: 33,
    blue: 34,
    magenta: 35,
    cyan: 36,
    white: 37,
    gray: 90,
    bright_red: 91,
    bright_green: 92,
    bright_yellow: 93,
    bright_blue: 94,
    bright_magenta: 95,
    bright_cyan: 96,
    bright_white: 97
  }

  @doc "Renders a line of segments to a string, with or without escape codes."
  def render(segments, ctx) do
    segments
    |> Enum.map(fn
      {text, style} -> paint(text, style, ctx)
      :break -> ""
    end)
    |> IO.iodata_to_binary()
  end

  def paint(text, style, ctx) when map_size(style) == 0 or not ctx.color, do: link(text, style, ctx)

  def paint(text, style, ctx) do
    codes =
      Enum.flat_map(style, fn
        {:fg, color} -> [color_code(color, 0)]
        {:bg, color} -> [color_code(color, 10)]
        {key, true} -> List.wrap(@sgr[key])
        _ -> []
      end)

    case codes do
      [] -> link(text, style, ctx)
      codes -> ["\e[", Enum.join(codes, ";"), "m", link(text, style, ctx), "\e[0m"]
    end
  end

  defp link(text, %{link: url}, %{hyperlinks: true}) when is_binary(url) and url != "" do
    ["\e]8;;", url, "\e\\", text, "\e]8;;\e\\"]
  end

  defp link(text, _style, _ctx), do: text

  defp color_code({r, g, b}, offset), do: "#{38 + offset};2;#{r};#{g};#{b}"
  defp color_code(n, offset) when is_integer(n), do: "#{38 + offset};5;#{n}"
  defp color_code(name, offset) when is_atom(name), do: Integer.to_string(Map.fetch!(@colors, name) + offset)

  @doc "Display width of a plain string: wide East Asian characters and emoji take two cells."
  def width(text) when is_binary(text) do
    if ascii_printable?(text) do
      byte_size(text)
    else
      text
      |> String.graphemes()
      |> Enum.reduce(0, fn g, acc -> acc + grapheme_width(g) end)
    end
  end

  defp ascii_printable?(<<c, rest::binary>>) when c >= 0x20 and c < 0x7F, do: ascii_printable?(rest)
  defp ascii_printable?(<<>>), do: true
  defp ascii_printable?(_), do: false

  def segments_width(segments) do
    Enum.reduce(segments, 0, fn
      {text, _}, acc -> acc + width(text)
      :break, acc -> acc
    end)
  end

  defp grapheme_width(<<cp::utf8, rest::binary>>) do
    cond do
      cp < 0x20 or (cp >= 0x7F and cp < 0xA0) -> 0
      String.contains?(rest, @emoji_presentation_selector) -> 2
      wide?(cp) -> 2
      true -> 1
    end
  end

  defp grapheme_width(_), do: 1

  defp wide?(cp) do
    (cp >= 0x1100 and cp <= 0x115F) or
      (cp >= 0x2E80 and cp <= 0x303E) or
      (cp >= 0x3041 and cp <= 0x33FF) or
      (cp >= 0x3400 and cp <= 0x4DBF) or
      (cp >= 0x4E00 and cp <= 0x9FFF) or
      (cp >= 0xA000 and cp <= 0xA4CF) or
      (cp >= 0xAC00 and cp <= 0xD7A3) or
      (cp >= 0xF900 and cp <= 0xFAFF) or
      (cp >= 0xFE30 and cp <= 0xFE4F) or
      (cp >= 0xFF00 and cp <= 0xFF60) or
      (cp >= 0xFFE0 and cp <= 0xFFE6) or
      (cp >= 0x1F300 and cp <= 0x1F64F) or
      (cp >= 0x1F900 and cp <= 0x1F9FF) or
      (cp >= 0x1F680 and cp <= 0x1F6FF) or
      (cp >= 0x1FA70 and cp <= 0x1FAFF) or
      (cp >= 0x2300 and cp <= 0x2BFF and cp in emoji_presentation()) or
      (cp >= 0x20000 and cp <= 0x3FFFD)
  end

  defp emoji_presentation do
    [0x231A, 0x231B, 0x23E9, 0x23EA, 0x23EB, 0x23EC, 0x23F0, 0x23F3, 0x25FD, 0x25FE] ++
      [0x2614, 0x2615, 0x2648, 0x2649, 0x264A, 0x264B, 0x264C, 0x264D, 0x264E, 0x264F] ++
      [0x2650, 0x2651, 0x2652, 0x2653, 0x267F, 0x2693, 0x26A1, 0x26AA, 0x26AB, 0x26BD] ++
      [0x26BE, 0x26C4, 0x26C5, 0x26CE, 0x26D4, 0x26EA, 0x26F2, 0x26F3, 0x26F5, 0x26FA, 0x26FD] ++
      [0x2705, 0x270A, 0x270B, 0x2728, 0x274C, 0x274E, 0x2753, 0x2754, 0x2755, 0x2757] ++
      [0x2795, 0x2796, 0x2797, 0x27B0, 0x27BF, 0x2B1B, 0x2B1C, 0x2B50, 0x2B55]
  end

  @doc """
  Wraps segments to lines of at most `width` cells. Words longer than the line
  are split. `width` of 0 or less disables wrapping.
  """
  def wrap(segments, width) do
    segments
    |> split_lines()
    |> Enum.flat_map(fn line ->
      if width <= 0, do: [merge(line)], else: wrap_line(line, width)
    end)
  end

  defp split_lines(segments) do
    {lines, current} =
      Enum.reduce(segments, {[], []}, fn
        :break, {lines, current} -> {[Enum.reverse(current) | lines], []}
        seg, {lines, current} -> {lines, [seg | current]}
      end)

    Enum.reverse([Enum.reverse(current) | lines])
  end

  defp wrap_line(segments, width) do
    tokens =
      Enum.flat_map(segments, fn {text, style} ->
        text
        |> String.replace(["\t", "\n"], " ")
        |> String.split(" ")
        |> Enum.intersperse(" ")
        |> Enum.reject(&(&1 == ""))
        |> Enum.map(&{&1, style})
      end)

    {lines, current, _} =
      Enum.reduce(tokens, {[], [], 0}, fn {text, style} = token, {lines, current, used} ->
        w = width(text)
        space? = text == " "

        cond do
          space? and used == 0 -> {lines, current, used}
          used + w <= width -> {lines, [token | current], used + w}
          space? -> {[current | lines], [], 0}
          w > width -> split_long(text, style, width, lines, current, used)
          true -> {[current | lines], [token], w}
        end
      end)

    [current | lines]
    |> Enum.reverse()
    |> Enum.map(fn line -> line |> Enum.reverse() |> trim_trailing() |> merge() end)
    |> case do
      [] -> [[]]
      lines -> lines
    end
  end

  defp split_long(text, style, width, lines, current, used) do
    text
    |> String.graphemes()
    |> Enum.reduce({lines, current, used}, fn g, {lines, current, used} ->
      w = grapheme_width(g)

      if used + w > width,
        do: {[current | lines], [{g, style}], w},
        else: {lines, [{g, style} | current], used + w}
    end)
  end

  defp trim_trailing(segments) do
    segments
    |> Enum.reverse()
    |> Enum.drop_while(fn {text, _} -> text == " " end)
    |> Enum.reverse()
  end

  defp merge(segments) do
    segments
    |> Enum.chunk_by(fn {_, style} -> style end)
    |> Enum.map(fn [{_, style} | _] = chunk -> {Enum.map_join(chunk, &elem(&1, 0)), style} end)
  end

  @doc "Pads a line of segments with spaces to `width` cells."
  def pad(segments, width, style \\ %{}) do
    case width - segments_width(segments) do
      n when n > 0 -> segments ++ [{String.duplicate(" ", n), style}]
      _ -> segments
    end
  end
end
