defmodule MDEx.CLITest do
  use ExUnit.Case, async: false

  import ExUnit.CaptureIO

  @moduletag :tmp_dir

  @table """
  | a | b |
  |---|---|
  | 1 | 2 |
  """

  setup %{tmp_dir: dir} do
    xdg = System.get_env("XDG_CONFIG_HOME")
    cwd = File.cwd!()
    System.put_env("XDG_CONFIG_HOME", Path.join(dir, "config"))
    File.cd!(dir)

    on_exit(fn ->
      File.cd!(cwd)
      if xdg, do: System.put_env("XDG_CONFIG_HOME", xdg), else: System.delete_env("XDG_CONFIG_HOME")
    end)
  end

  defp mdex(args, markdown \\ "") do
    File.write!("input.md", markdown)

    case with_io(fn -> MDEx.CLI.run(args ++ ["input.md"]) end) do
      {:ok, output} -> {:ok, output}
      {error, _output} -> error
    end
  end

  defp lines(output), do: output |> String.trim_trailing() |> String.split("\n")

  describe "flags" do
    test "an MDEx option is a flag, with a --no- form" do
      assert {:ok, html} = mdex(~w(--to html), @table)
      assert html =~ "<table>"

      assert {:ok, html} = mdex(~w(--to html --no-table), @table)
      refute html =~ "<table>"
    end

    test "a preset applies before the flags next to it, in either order" do
      assert {:ok, html} = mdex(~w(--to html --commonmark), @table)
      refute html =~ "<table>"

      for args <- [~w(--to html --commonmark --table), ~w(--to html --table --commonmark)] do
        assert {:ok, html} = mdex(args, @table)
        assert html =~ "<table>", "#{Enum.join(args, " ")}"
      end
    end

    test "an option named like a CLI flag is reached through its group" do
      paragraph = String.duplicate("word ", 30)

      assert {:ok, wrapped} = mdex(~w(--to markdown --render-width 20), paragraph)
      assert length(lines(wrapped)) > 1
      assert Enum.all?(lines(wrapped), &(String.length(&1) <= 20))

      assert {:ok, unwrapped} = mdex(~w(--to markdown --width 20), paragraph)
      assert length(lines(unwrapped)) == 1
    end

    test "--set reaches any option by group and key" do
      assert {:ok, html} = mdex(~w(--to html), "<b>x</b>")
      refute html =~ "<b>x</b>"

      assert {:ok, html} = mdex(~w(--to html --set render.unsafe=true), "<b>x</b>")
      assert html =~ "<b>x</b>"
    end

    test "a number option takes its value from --set" do
      assert {:ok, wrapped} = mdex(~w(--to markdown --set render.width=20), String.duplicate("word ", 30))
      assert length(lines(wrapped)) > 1
      assert Enum.all?(lines(wrapped), &(String.length(&1) <= 20))
    end

    test "a number option refuses a value below its range" do
      assert mdex(~w(--render-width -1)) == {:error, "invalid value -1 for render.width (expected an integer, 0 or more)"}
    end

    test "--list-options shows the value each option takes" do
      assert {:ok, output} = mdex(~w(--list-options))
      assert output =~ "--render-width=N "
      assert output =~ "--header-ids=STRING "
      assert output =~ "--list-style=dash|plus|star "
    end

    test "a misspelled option suggests the closest one" do
      assert mdex(~w(--tabel)) == {:error, "unknown option --tabel, did you mean --table?"}
      assert mdex(~w(--set render.unsafee=true)) == {:error, "unknown option render.unsafee, did you mean render.unsafe?"}
      assert mdex(~w(--to pdf)) == {:error, ~s(unknown format "pdf"; use one of terminal, html, xml, json, markdown, delta, slack)}
    end
  end

  describe "config" do
    test "the user's file, then the project's, then flags" do
      File.mkdir_p!("config/mdex")

      File.write!("config/mdex/mdex.toml", """
      to = "html"

      [extension]
      table = false

      [render]
      unsafe = true
      """)

      File.write!(".mdex.yml", """
      extension:
        table: true
      """)

      assert {:ok, html} = mdex(~w(--no-unsafe), @table <> "\n<b>x</b>\n")
      assert html =~ "<table>"
      refute html =~ "<b>x</b>"
    end

    test "--config replaces both files" do
      File.mkdir_p!("config/mdex")
      File.write!("config/mdex/mdex.toml", ~s(to = "xml"\n))
      File.write!(".mdex.toml", ~s(to = "xml"\n))
      File.write!("other.yml", "to: html\n")

      assert {:ok, "<h1>T</h1>\n"} = mdex(~w(--config other.yml), "# T")
    end

    test "a mistake in a file names the file and the option" do
      File.write!(".mdex.toml", "[render]\nunsafee = true\n")
      assert mdex([]) == {:error, ".mdex.toml: unknown option render.unsafee, did you mean render.unsafe?"}
    end

    test "--print-config prints settings that load back the same" do
      args = ~w(--commonmark --footnotes --list-style star --header-ids h- --highlight none --width 60 --print-config)
      assert {:ok, printed} = mdex(args)

      File.write!("printed.toml", printed)
      assert mdex(~w(--config printed.toml --print-config)) == {:ok, printed}
    end
  end

  describe "terminal" do
    test "text wraps at --width without losing words" do
      paragraph = Enum.map_join(1..40, " ", &"w#{&1}")

      assert {:ok, out} = mdex(~w(--no-color --width 30), paragraph)
      assert length(lines(out)) > 1
      assert Enum.all?(lines(out), &(String.length(&1) <= 30))
      assert out |> String.split() == String.split(paragraph)
    end

    test "a table wider than --width shrinks to fit" do
      table = """
      | name | description |
      |---|---|
      | mdex | #{String.duplicate("render markdown ", 6)} |
      """

      assert {:ok, out} = mdex(~w(--no-color --width 30), table)
      assert Enum.all?(lines(out), &(String.length(&1) == 30))
    end

    test "an emoji takes two cells" do
      assert {:ok, out} = mdex(~w(--no-color), "| x |\n|---|\n| 🚀 |\n| ab |\n")
      assert "│ 🚀 │" in lines(out)
      assert "│ ab │" in lines(out)
    end

    test "a checked task keeps its text as written, only its marker changes" do
      assert {:ok, out} = mdex(~w(--color), "- [x] done\n- [ ] todo\n\n~~gone~~\n")
      assert [done, todo | _] = lines(out)

      assert String.ends_with?(done, "✔ \e[0mdone")
      assert String.ends_with?(todo, "☐ \e[0mtodo")
      assert out =~ "\e[9mgone"
    end

    test "escape codes, links and code colors only with --color and --hyperlinks" do
      markdown = "[mdex](https://mdex.dev)\n\n```elixir\nIO.puts(1)\n```\n"

      assert {:ok, plain} = mdex(~w(--no-color --no-hyperlinks), markdown)
      refute plain =~ "\e"
      assert plain =~ "mdex (https://mdex.dev)"

      assert {:ok, styled} = mdex(~w(--color --hyperlinks), markdown)
      assert styled =~ "\e]8;;https://mdex.dev\e\\"
      assert styled =~ ~r/\e\[[0-9;]*38;2;\d+;\d+;\d+/

      assert {:ok, unhighlighted} = mdex(~w(--color --highlight none), markdown)
      refute unhighlighted =~ "38;2;"
    end
  end
end
