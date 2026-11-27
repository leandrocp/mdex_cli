[file | _] = System.argv()
md = File.read!(file)

ext = [strikethrough: true, table: true, autolink: true, tasklist: true, footnotes: true, alerts: true, shortcodes: true]
syntect = [engine: :syntect, opts: [theme: "Monokai Extended"]]

cases = [
  {"parse_document", fn -> MDEx.parse_document!(md, extension: ext) end},
  {"to_html", fn -> MDEx.to_html!(md, extension: ext) end},
  {"to_html + syntect", fn -> MDEx.to_html!(md, extension: ext, syntax_highlight: syntect) end},
  {"terminal (syntect)",
   fn ->
     MDEx.CLI.Terminal.render(MDEx.parse_document!(md, extension: ext), width: 80, syntax_highlight: syntect)
   end}
]

for {name, fun} <- cases do
  fun.()
  fun.()

  {n, total} =
    Enum.reduce_while(Stream.iterate(1, &(&1 * 2)), nil, fn n, _ ->
      {us, _} = :timer.tc(fn -> for _ <- 1..n, do: fun.() end)
      if us > 1_000_000 or n >= 4096, do: {:halt, {n, us}}, else: {:cont, nil}
    end)

  IO.puts("#{String.pad_trailing(name, 22)} #{:erlang.float_to_binary(total / n / 1000, decimals: 3)} ms/op (#{n} runs)")
end
