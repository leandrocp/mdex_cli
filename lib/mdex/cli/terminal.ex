defmodule MDEx.CLI.Terminal do
  @moduledoc """
  Renders an `MDEx.Document` for a terminal: wrapped paragraphs, Unicode
  tables, syntax-highlighted code, OSC 8 hyperlinks, alerts and emoji.

  Options:

    * `:width` - columns to wrap to (default 80)
    * `:color` - emit escape codes (default true)
    * `:hyperlinks` - emit OSC 8 hyperlinks; otherwise URLs follow link text
    * `:light` - colors for a light background
    * `:syntax_highlight` - MDEx `:syntax_highlight` options for code blocks, or nil
  """

  alias MDEx.CLI.Terminal.{Highlight, Text}

  def render(%MDEx.Document{} = doc, opts \\ []) do
    ctx = %{
      width: Keyword.get(opts, :width, 80),
      color: Keyword.get(opts, :color, true),
      hyperlinks: Keyword.get(opts, :hyperlinks, false),
      light: Keyword.get(opts, :light, false),
      depth: 0,
      code: %{}
    }

    ctx = %{ctx | code: highlight_code(doc, Keyword.get(opts, :syntax_highlight), ctx)}

    doc.nodes
    |> blocks(ctx.width, ctx)
    |> Enum.map_join("\n", &Text.render(&1, ctx))
    |> Kernel.<>("\n")
  end

  defp highlight_code(doc, syntax_highlight, ctx) do
    blocks =
      doc
      |> Enum.flat_map(fn
        %MDEx.CodeBlock{info: info, literal: literal} -> [{language(info), literal}]
        %MDEx.FrontMatter{} = fm -> [front_matter(fm)]
        _ -> []
      end)
      |> Enum.uniq()

    if ctx.color do
      case Highlight.highlight_all(blocks, syntax_highlight) do
        nil -> %{}
        results -> blocks |> Enum.zip(results) |> Map.new()
      end
    else
      %{}
    end
  end

  defp language(info), do: info |> String.split(~r/[\s{]/, parts: 2) |> hd()

  defp front_matter(%MDEx.FrontMatter{literal: literal}) do
    body =
      literal
      |> String.trim()
      |> String.split("\n")
      |> Enum.drop(1)
      |> Enum.drop(-1)
      |> Enum.join("\n")

    {"yaml", body <> "\n"}
  end

  defp blocks(nodes, width, ctx, separator \\ [[]]) do
    nodes
    |> Enum.map(&block(&1, width, ctx))
    |> Enum.reject(&(&1 == []))
    |> Enum.intersperse(separator)
    |> Enum.concat()
  end

  defp block(%MDEx.Paragraph{nodes: nodes}, width, ctx), do: Text.wrap(inline(nodes, %{}, ctx), width)

  defp block(%MDEx.Heading{level: level, nodes: nodes}, width, ctx) do
    style = heading_style(level, ctx)
    segments = inline(nodes, style, ctx)

    case level do
      1 ->
        lines = Text.wrap(segments, width)
        rule = lines |> Enum.map(&Text.segments_width/1) |> Enum.max(fn -> 0 end)
        lines ++ [[{String.duplicate("━", rule), style}]]

      2 ->
        lines = Text.wrap(segments, width)
        rule = lines |> Enum.map(&Text.segments_width/1) |> Enum.max(fn -> 0 end)
        lines ++ [[{String.duplicate("─", rule), dim(style)}]]

      _ ->
        marker = {String.duplicate("#", level) <> " ", %{fg: :gray}}
        prefix(Text.wrap(segments, width - level - 1), [marker], [{String.duplicate(" ", level + 1), %{}}])
    end
  end

  defp block(%MDEx.ThematicBreak{}, width, _ctx), do: [[{String.duplicate("─", width), %{fg: :gray}}]]

  defp block(%MDEx.CodeBlock{info: info, literal: literal}, width, ctx) do
    lang = language(info)
    code_panel(lang, literal, Map.get(ctx.code, {lang, literal}), width, ctx)
  end

  defp block(%MDEx.FrontMatter{} = fm, width, ctx) do
    {lang, body} = key = front_matter(fm)
    code_panel(lang, body, Map.get(ctx.code, key), width, ctx)
  end

  defp block(%MDEx.BlockQuote{nodes: nodes}, width, ctx), do: quote_block(nodes, :gray, nil, width, ctx)
  defp block(%MDEx.MultilineBlockQuote{nodes: nodes}, width, ctx), do: quote_block(nodes, :gray, nil, width, ctx)

  defp block(%MDEx.Alert{alert_type: type, title: title, nodes: nodes}, width, ctx) do
    {icon, color, default} = alert(type)
    quote_block(nodes, color, [{"#{icon} #{title || default}", %{fg: color, bold: true}}], width, ctx)
  end

  defp block(%MDEx.Callout{callout_type: type, nodes: nodes}, width, ctx) do
    {title_nodes, body} = Enum.split_with(nodes, &match?(%MDEx.CalloutTitle{}, &1))
    {icon, color, default} = alert(type)

    title =
      case title_nodes do
        [%MDEx.CalloutTitle{nodes: [_ | _] = t}] -> inline(t, %{fg: color, bold: true}, ctx)
        _ -> [{default, %{fg: color, bold: true}}]
      end

    quote_block(body, color, [{icon <> " ", %{fg: color}} | title], width, ctx)
  end

  defp block(%MDEx.List{} = list, width, ctx) do
    marker_width =
      case list.list_type do
        :ordered -> String.length("#{list.start + length(list.nodes) - 1}") + 2
        _ -> 2
      end

    separator = if list.tight, do: [], else: [[]]

    list.nodes
    |> Enum.with_index()
    |> Enum.map(fn {item, i} -> list_item(item, list, i, marker_width, width, ctx) end)
    |> Enum.intersperse(separator)
    |> Enum.concat()
  end

  defp block(%MDEx.Table{nodes: rows, alignments: alignments}, width, ctx) do
    rows =
      Enum.map(rows, fn %MDEx.TableRow{header: header, nodes: cells} ->
        style = if header, do: %{bold: true}, else: %{}
        {header, Enum.map(cells, fn %MDEx.TableCell{nodes: n} -> inline(n, style, ctx) end)}
      end)

    table(rows, alignments, width)
  end

  defp block(%MDEx.GridTable{nodes: rows, columns: columns}, width, ctx) do
    rows =
      Enum.map(rows, fn %MDEx.GridTableRow{section: section, nodes: cells} ->
        header = section == :header
        style = if header, do: %{bold: true}, else: %{}

        {header,
         Enum.map(cells, fn %MDEx.GridTableCell{nodes: n} ->
           n |> Enum.map(&flatten_block(&1, style, ctx)) |> Enum.intersperse([:break]) |> Enum.concat()
         end)}
      end)

    table(rows, Enum.map(columns, & &1.alignment), width)
  end

  defp block(%MDEx.FootnoteDefinition{name: name, nodes: nodes}, width, ctx) do
    label = "[#{name}] "
    lines = blocks(nodes, width - Text.width(label), ctx)
    prefix(lines, [{label, %{fg: :cyan}}], [{String.duplicate(" ", Text.width(label)), %{}}])
  end

  defp block(%MDEx.DescriptionList{nodes: items}, width, ctx), do: blocks(items, width, ctx)

  defp block(%MDEx.DescriptionItem{nodes: parts}, width, ctx), do: blocks(parts, width, ctx, [])

  defp block(%MDEx.DescriptionTerm{nodes: nodes}, width, ctx) do
    nodes |> Enum.flat_map(&flatten_block(&1, %{bold: true}, ctx)) |> Text.wrap(width)
  end

  defp block(%MDEx.DescriptionDetails{nodes: nodes}, width, ctx) do
    prefix(blocks(nodes, width - 4, ctx), [{"    ", %{}}], [{"    ", %{}}])
  end

  defp block(%MDEx.MathBlock{literal: literal}, _width, _ctx) do
    literal |> String.trim_trailing() |> String.split("\n") |> Enum.map(&[{"  " <> &1, %{fg: :cyan, italic: true}}])
  end

  defp block(%MDEx.HtmlBlock{literal: literal}, _width, _ctx) do
    if String.starts_with?(String.trim(literal), "<!--") do
      []
    else
      literal |> String.trim_trailing() |> String.split("\n") |> Enum.map(&[{&1, %{fg: :gray}}])
    end
  end

  defp block(%MDEx.HeexBlock{literal: literal}, _width, _ctx) do
    literal |> String.trim_trailing() |> String.split("\n") |> Enum.map(&[{&1, %{fg: :gray}}])
  end

  defp block(%MDEx.MultilineComment{}, _width, _ctx), do: []

  defp block(%MDEx.BlockDirective{nodes: nodes}, width, ctx), do: quote_block(nodes, :gray, nil, width, ctx)

  defp block(%{nodes: nodes}, width, ctx) when is_list(nodes) do
    if Enum.any?(nodes, &block?/1),
      do: blocks(nodes, width, ctx),
      else: Text.wrap(inline(nodes, %{}, ctx), width)
  end

  defp block(node, width, ctx), do: Text.wrap(inline([node], %{}, ctx), width)

  defp block?(node) do
    match?(
      %struct{} when struct in [MDEx.Paragraph, MDEx.Heading, MDEx.CodeBlock, MDEx.List, MDEx.BlockQuote, MDEx.Table],
      node
    )
  end

  defp flatten_block(%{nodes: nodes} = node, style, ctx) when is_list(nodes) do
    if block?(node) and not match?(%MDEx.Paragraph{}, node),
      do: nodes |> Enum.map(&flatten_block(&1, style, ctx)) |> Enum.intersperse([:break]) |> Enum.concat(),
      else: inline(nodes, style, ctx)
  end

  defp flatten_block(node, style, ctx), do: inline([node], style, ctx)

  defp list_item(item, list, i, marker_width, width, ctx) do
    marker =
      case {item, list.list_type} do
        {%MDEx.TaskItem{checked: true}, _} ->
          {"✔ ", %{fg: :green}}

        {%MDEx.TaskItem{}, _} ->
          {"☐ ", %{fg: :gray}}

        {_, :ordered} ->
          delim = if list.delimiter == :paren, do: ")", else: "."
          {String.pad_leading("#{list.start + i}#{delim}", marker_width - 1) <> " ", %{fg: :cyan}}

        _ ->
          {Enum.at(["• ", "◦ ", "▪ "], rem(ctx.depth, 3)), %{fg: :cyan}}
      end

    marker_width = max(marker_width, Text.width(elem(marker, 0)))
    child_ctx = %{ctx | depth: ctx.depth + 1}
    separator = if list.tight, do: [], else: [[]]
    lines = blocks(item.nodes, width - marker_width, child_ctx, separator)

    lines =
      case {item, lines} do
        {%MDEx.TaskItem{checked: true}, [first | rest]} ->
          [Enum.map(first, fn {t, s} -> {t, Map.merge(s, %{strike: true, fg: :gray})} end) | rest]

        _ ->
          lines
      end

    prefix(if(lines == [], do: [[]], else: lines), [marker], [{String.duplicate(" ", marker_width), %{}}])
  end

  defp quote_block(nodes, color, title, width, ctx) do
    body = blocks(nodes, width - 2, ctx)
    lines = if title, do: [title | if(body == [], do: [], else: [[] | body])], else: body
    bar = [{"│ ", %{fg: color}}]
    prefix(lines, bar, bar)
  end

  defp alert(type) do
    case to_string(type) |> String.downcase() do
      "note" -> {"ⓘ", :blue, "Note"}
      "tip" -> {"💡", :green, "Tip"}
      "important" -> {"❗", :magenta, "Important"}
      "warning" -> {"⚠️", :yellow, "Warning"}
      "caution" -> {"⛔", :red, "Caution"}
      other -> {"▌", :blue, String.capitalize(other)}
    end
  end

  defp code_panel(lang, literal, highlighted, width, ctx) do
    {lines, bg} =
      case highlighted do
        {lines, bg} ->
          {lines, bg}

        nil ->
          lines = literal |> String.trim_trailing("\n") |> String.split("\n") |> Enum.map(&[{&1, %{}}])
          {lines, nil}
      end

    bg = bg || if(ctx.light, do: 255, else: 235)

    if ctx.color do
      inner = max(width - 2, 1)
      label = if lang == "", do: [], else: [{lang, %{fg: :gray, italic: true, bg: bg}}]
      top = Text.pad([{" ", %{bg: bg}}], inner - Text.segments_width(label) + 1, %{bg: bg}) ++ label ++ [{" ", %{bg: bg}}]
      blank = [{String.duplicate(" ", width), %{bg: bg}}]

      body =
        Enum.map(lines, fn line ->
          line = Enum.map(line, fn {t, s} -> {t, Map.put_new(s, :bg, bg)} end)
          Text.pad([{" ", %{bg: bg}} | line], width, %{bg: bg})
        end)

      [top | body] ++ [blank]
    else
      Enum.map(lines, fn line -> [{"    ", %{}} | line] end)
    end
  end

  defp table(rows, alignments, width) do
    columns = rows |> Enum.map(fn {_, cells} -> length(cells) end) |> Enum.max(fn -> 0 end)
    rows = Enum.map(rows, fn {h, cells} -> {h, cells ++ List.duplicate([], columns - length(cells))} end)
    alignments = alignments ++ List.duplicate(:none, max(columns - length(alignments), 0))

    natural =
      for c <- 0..(columns - 1)//1 do
        rows
        |> Enum.map(fn {_, cells} -> cells |> Enum.at(c) |> Text.wrap(0) |> Enum.map(&Text.segments_width/1) |> Enum.max(fn -> 0 end) end)
        |> Enum.max(fn -> 0 end)
        |> max(1)
      end

    widths = fit(natural, width - (3 * columns + 1))
    border = %{fg: :gray}
    rule = fn l, m, r -> [{l <> Enum.map_join(widths, m, &String.duplicate("─", &1 + 2)) <> r, border}] end

    body =
      rows
      |> Enum.with_index()
      |> Enum.flat_map(fn {{header, cells}, i} ->
        wrapped = cells |> Enum.zip(widths) |> Enum.map(fn {cell, w} -> Text.wrap(cell, w) end)
        height = wrapped |> Enum.map(&length/1) |> Enum.max(fn -> 1 end)

        lines =
          for l <- 0..(height - 1) do
            cells =
              [wrapped, widths, alignments]
              |> Enum.zip()
              |> Enum.map(fn {lines, w, align} -> align(Enum.at(lines, l, []), w, align) end)
              |> Enum.intersperse([{" │ ", border}])
              |> Enum.concat()

            [{"│ ", border}] ++ cells ++ [{" │", border}]
          end

        next_is_body = header and match?({false, _}, Enum.at(rows, i + 1))
        if next_is_body, do: lines ++ [rule.("├", "┼", "┤")], else: lines
      end)

    [rule.("╭", "┬", "╮")] ++ body ++ [rule.("╰", "┴", "╯")]
  end

  defp fit(widths, available) do
    if Enum.sum(widths) <= available or Enum.max(widths) <= 4 do
      widths
    else
      max = Enum.max(widths)
      i = Enum.find_index(widths, &(&1 == max))
      fit(List.update_at(widths, i, &(&1 - 1)), available)
    end
  end

  defp align(line, width, alignment) do
    gap = max(width - Text.segments_width(line), 0)

    case alignment do
      :right -> [{String.duplicate(" ", gap), %{}} | line]
      :center -> [{String.duplicate(" ", div(gap, 2)), %{}} | line] ++ [{String.duplicate(" ", gap - div(gap, 2)), %{}}]
      _ -> line ++ [{String.duplicate(" ", gap), %{}}]
    end
  end

  defp prefix([], _first, _rest), do: []
  defp prefix([line | lines], first, rest), do: [first ++ line | Enum.map(lines, &(rest ++ &1))]

  defp heading_style(1, _ctx), do: %{bold: true, fg: :magenta}
  defp heading_style(2, _ctx), do: %{bold: true, fg: :cyan}
  defp heading_style(3, _ctx), do: %{bold: true, fg: :blue}
  defp heading_style(_, _ctx), do: %{bold: true}

  defp dim(style), do: Map.put(style, :dim, true)

  defp inline(nodes, style, ctx), do: Enum.flat_map(nodes, &inline_node(&1, style, ctx))

  defp inline_node(%MDEx.Text{literal: text}, style, _ctx), do: [{text, style}]
  defp inline_node(%MDEx.SoftBreak{}, style, _ctx), do: [{" ", style}]
  defp inline_node(%MDEx.LineBreak{}, _style, _ctx), do: [:break]
  defp inline_node(%MDEx.Emph{nodes: n}, style, ctx), do: inline(n, Map.put(style, :italic, true), ctx)
  defp inline_node(%MDEx.Strong{nodes: n}, style, ctx), do: inline(n, Map.put(style, :bold, true), ctx)
  defp inline_node(%MDEx.Strikethrough{nodes: n}, style, ctx), do: inline(n, Map.put(style, :strike, true), ctx)
  defp inline_node(%MDEx.Underline{nodes: n}, style, ctx), do: inline(n, Map.put(style, :underline, true), ctx)
  defp inline_node(%MDEx.Insert{nodes: n}, style, ctx), do: inline(n, Map.merge(style, %{underline: true, fg: :green}), ctx)
  defp inline_node(%MDEx.Subtext{nodes: n}, style, ctx), do: inline(n, Map.put(style, :dim, true), ctx)
  defp inline_node(%MDEx.Escaped{nodes: n}, style, ctx), do: inline(n, style, ctx)

  defp inline_node(%MDEx.Highlight{nodes: n}, style, ctx) do
    inline(n, Map.merge(style, %{bg: :yellow, fg: :black}), ctx)
  end

  defp inline_node(%MDEx.SpoileredText{nodes: n}, style, ctx) do
    inline(n, Map.merge(style, %{bg: 240, fg: 240}), ctx)
  end

  defp inline_node(%MDEx.Superscript{nodes: n}, style, ctx), do: script(inline(n, style, ctx), :sup)
  defp inline_node(%MDEx.Subscript{nodes: n}, style, ctx), do: script(inline(n, style, ctx), :sub)

  defp inline_node(%MDEx.Code{literal: code}, style, ctx) do
    code_style = if ctx.light, do: %{fg: :red, bg: 254}, else: %{fg: :yellow, bg: 236}
    [{"\u00A0" <> code <> "\u00A0", Map.merge(Map.drop(style, [:fg, :bg]), code_style)}]
  end

  defp inline_node(%MDEx.Link{url: url, nodes: n}, style, ctx), do: link(url, n, style, ctx)
  defp inline_node(%MDEx.WikiLink{url: url, nodes: n}, style, ctx), do: link(url, n, style, ctx)

  defp inline_node(%MDEx.Image{url: url, nodes: n}, style, ctx) do
    alt =
      n
      |> inline(style, ctx)
      |> Enum.map_join(fn
        {t, _} -> t
        :break -> " "
      end)

    label = if alt == "", do: Path.basename(url), else: alt
    image_style = Map.merge(style, %{fg: :magenta})

    if ctx.hyperlinks,
      do: [{"🖼 " <> label, Map.put(image_style, :link, url)}],
      else: [{"🖼 " <> label, image_style}, {" (#{url})", %{fg: :gray}}]
  end

  defp inline_node(%MDEx.ShortCode{emoji: emoji}, style, _ctx), do: [{emoji, style}]

  defp inline_node(%MDEx.FootnoteReference{name: name}, style, _ctx) do
    [{"[#{name}]", Map.merge(style, %{fg: :cyan})}]
  end

  defp inline_node(%MDEx.Math{literal: literal}, style, _ctx) do
    [{literal, Map.merge(style, %{fg: :cyan, italic: true})}]
  end

  defp inline_node(%MDEx.HtmlInline{literal: literal}, style, _ctx) do
    if Regex.match?(~r/^<br\s*\/?>$/i, literal), do: [:break], else: [{literal, Map.put(style, :fg, :gray)}]
  end

  defp inline_node(%MDEx.HeexInline{literal: literal}, style, _ctx), do: [{literal, Map.put(style, :fg, :gray)}]
  defp inline_node(%MDEx.Raw{literal: literal}, style, _ctx), do: [{literal, style}]
  defp inline_node(%MDEx.EscapedTag{literal: literal}, style, _ctx), do: [{literal, style}]
  defp inline_node(%MDEx.CommentInline{}, _style, _ctx), do: []
  defp inline_node(%MDEx.BlockId{}, _style, _ctx), do: []
  defp inline_node(%{nodes: n}, style, ctx) when is_list(n), do: inline(n, style, ctx)
  defp inline_node(%{literal: literal}, style, _ctx) when is_binary(literal), do: [{literal, style}]
  defp inline_node(_node, _style, _ctx), do: []

  defp link(url, nodes, style, ctx) do
    text = inline(nodes, Map.merge(style, %{fg: :blue, underline: true}), ctx)

    plain =
      Enum.map_join(text, fn
        {t, _} -> t
        :break -> ""
      end)

    autolink? = plain == url or "mailto:" <> plain == url

    cond do
      ctx.hyperlinks ->
        Enum.map(text, fn
          {t, s} -> {t, Map.put(s, :link, url)}
          :break -> :break
        end)

      autolink? or url == "" ->
        text

      true ->
        text ++ [{" (#{url})", %{fg: :gray}}]
    end
  end

  @sup Map.new(Enum.zip(String.graphemes("0123456789+-=()ni"), String.graphemes("⁰¹²³⁴⁵⁶⁷⁸⁹⁺⁻⁼⁽⁾ⁿⁱ")))
  @sub Map.new(Enum.zip(String.graphemes("0123456789+-=()aeox"), String.graphemes("₀₁₂₃₄₅₆₇₈₉₊₋₌₍₎ₐₑₒₓ")))

  defp script(segments, kind) do
    table = if kind == :sup, do: @sup, else: @sub

    text =
      Enum.map_join(segments, fn
        {t, _} -> t
        :break -> ""
      end)

    chars = String.graphemes(text)

    if chars != [] and Enum.all?(chars, &Map.has_key?(table, &1)) do
      style =
        case segments do
          [{_, s} | _] -> s
          _ -> %{}
        end

      [{Enum.map_join(chars, &table[&1]), style}]
    else
      marker = if kind == :sup, do: "^", else: "~"
      [{marker <> "(", %{fg: :gray}}] ++ segments ++ [{")", %{fg: :gray}}]
    end
  end
end
