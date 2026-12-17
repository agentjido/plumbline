# Adapted from Covenant 0.2.0. See LICENSES/Covenant-MIT.txt.
defmodule Plumbline.Mutation.MutatorTest do
  use ExUnit.Case, async: false

  alias Plumbline.Mutation.{Mutant, Mutator, Operators}

  defp parse!(source) do
    assert {:ok, ast} = Mutator.parse(source, "sample.ex")
    ast
  end

  defp mutants(body, opts \\ []) do
    ("defmodule Sample do\n" <> body <> "\nend\n")
    |> parse!()
    |> Mutator.sites([file: "sample.ex"] ++ opts)
    |> Mutator.numbered()
  end

  defp changes(body, operator) do
    for m <- mutants(body), m.operator == operator, do: {m.from, m.to}
  end

  defp mutant(id, verdict, attrs) do
    struct!(
      Mutant,
      [
        id: id,
        file: "lib/x.ex",
        line: 4,
        column: 7,
        operator: :integer_shift,
        from: "1",
        to: "2",
        index: 1,
        module: "X",
        function: "f/0",
        verdict: verdict
      ] ++ attrs
    )
  end

  test "boolean_flip, comparison_swap, arithmetic_swap and logical_swap swap the operator" do
    assert changes("def a, do: true", :boolean_flip) == [{"true", "false"}]
    assert changes("def a, do: false", :boolean_flip) == [{"false", "true"}]

    comparisons = [
      {"==", ["!="]},
      {"!=", ["=="]},
      {"===", ["!=="]},
      {"!==", ["==="]},
      {"<", ["<=", ">="]},
      {"<=", ["<", ">"]},
      {">", [">=", "<="]},
      {">=", [">", "<"]}
    ]

    for {op, tos} <- comparisons do
      assert changes("def a(x, y), do: x #{op} y", :comparison_swap) == Enum.map(tos, &{op, &1}),
             "comparison #{op}"
    end

    for {op, to} <- [{"+", "-"}, {"-", "+"}, {"*", "/"}, {"/", "*"}] do
      assert changes("def a(x, y), do: x #{op} y", :arithmetic_swap) == [{op, to}],
             "arithmetic #{op}"
    end

    for {op, to} <- [{"and", "or"}, {"or", "and"}, {"&&", "||"}, {"||", "&&"}] do
      assert changes("def a(x, y), do: x #{op} y", :logical_swap) == [{op, to}], "logical #{op}"
    end
  end

  test "condition_negate negates an if or unless condition" do
    assert changes("def a(x) do\n if x, do: 1, else: 2\n end", :condition_negate) ==
             [{"if x", "if !(x)"}]

    assert changes("def a(x) do\n unless x, do: 1, else: 2\n end", :condition_negate) ==
             [{"unless x", "unless !(x)"}]
  end

  test "statement_removal drops a non-final call, never an assignment or the last expression" do
    body = """
    def a(x) do
      IO.puts(x)
      y = x
      send(self(), y)
      y
    end
    """

    assert changes(body, :statement_removal) ==
             [{"IO.puts(x)", "(removed)"}, {"send(self(), y)", "(removed)"}]

    assert changes("def a(x), do: IO.puts(x)", :statement_removal) == []
  end

  test "return_nil replaces the last expression of a def or defp, unless it is nil already" do
    body = "def a(x), do: x + 1\ndefp b(x) do\n IO.puts(x)\n x\n end\ndef c, do: nil"
    assert changes(body, :return_nil) == [{"x + 1", "nil"}, {"x", "nil"}]
  end

  test "integer_shift and string_empty change written literals" do
    assert changes("def a, do: 5", :integer_shift) == [{"5", "6"}, {"5", "4"}]
    assert changes("def a, do: \"abc\"", :string_empty) == [{~s("abc"), ~s("")}]
    assert changes("def a(x), do: \"a\#{x}\"", :string_empty) == [{~S("a#{x}"), ~s("")}]
    assert changes("def a, do: \"\"", :string_empty) == []
    assert changes("def a, do: x", :integer_shift) == []
  end

  test "guard_removal and clause_removal drop a guard or one of several clauses" do
    assert changes("def a(x) when x > 0, do: x", :guard_removal) == [{"when x > 0", "(no guard)"}]

    kase = "def a(x) do\n case x do\n 1 -> :one\n _ -> :other\n end\n end"

    assert changes(kase, :clause_removal) == [
             {"case 1 ->", "(removed)"},
             {"case _ ->", "(removed)"}
           ]

    single = "def a(x) do\n case x do\n _ -> :other\n end\n end"
    assert changes(single, :clause_removal) == []

    cond_ = "def a(x) do\n cond do\n x -> 1\n true -> 2\n end\n end"

    assert changes(cond_, :clause_removal) == [
             {"cond x ->", "(removed)"},
             {"cond true ->", "(removed)"}
           ]

    fun = "def a(l), do: Enum.map(l, fn\n 1 -> :a\n _ -> :b\n end)"
    assert changes(fun, :clause_removal) == [{"fn 1 ->", "(removed)"}, {"fn _ ->", "(removed)"}]
  end

  test "element_removal drops one element or pair, never around a cons" do
    assert changes("def a, do: [:x, :y]", :element_removal) ==
             [{":x", "(removed)"}, {":y", "(removed)"}]

    assert changes("def a, do: %{a: :x, b: :y}", :element_removal) ==
             [{"a: :x", "(removed)"}, {"b: :y", "(removed)"}]

    assert changes("def a([h | t]), do: {h, t}", :element_removal) == []

    assert changes("def a(m), do: %{m | a: 1}", :element_removal) == []
    assert changes("def a, do: []", :element_removal) == []
  end

  test "ecto_where_removal drops a where stage or a where: key" do
    assert changes("def a(q), do: q |> where(x == 1)", :ecto_where_removal) ==
             [{"|> where(x == 1)", "(removed)"}]

    assert changes("def a, do: from(p in P, where: p.id == 1)", :ecto_where_removal) ==
             [{"where: p.id == 1", "(removed)"}]
  end

  test "a mutant reports the file, line and column of its node, its module and its function" do
    [first, second, third] = mutants("def a, do: 5")
    assert {first.operator, Mutant.mutation(first)} == {:return_nil, "`5` → `nil`"}
    assert {second.operator, Mutant.mutation(second)} == {:integer_shift, "`5` → `6`"}
    assert {third.operator, Mutant.mutation(third)} == {:integer_shift, "`5` → `4`"}

    for mutant <- [first, second, third] do
      assert mutant.file == "sample.ex"
      assert {mutant.line, mutant.column} == {2, 12}
      assert Mutant.at(mutant) == "sample.ex:2:12"
      assert mutant.module == "Sample"
      assert mutant.function == "a/0"
    end
  end

  test "documentation, specs, types, compiler attributes, macros, guards, use and quote are not mutated" do
    skipped = """
    @moduledoc "doc"
    @doc "d"
    @spec f(integer()) :: integer()
    @type t :: 1 | 2
    @compile {:inline, f: 1}
    defmacro m(x), do: x + 1
    defguard g(x) when x > 1
    use Foo, a: true
    import Bar, only: [a: 1]
    alias Baz.Qux, as: Q
    require Logger
    defstruct count: 0, tags: [:a, :b], name: "x"
    defexception message: "boom", code: 1
    """

    assert mutants(skipped) == []

    assert mutants("def q, do: quote(do: 1 + 2)") |> Enum.map(& &1.operator) == [:return_nil]
    assert mutants("def s, do: ~s(abc)") |> Enum.map(& &1.operator) == [:return_nil]
  end

  test "only the target modules are mutated, nested modules by their own name" do
    source = """
    defmodule A do
      def f(x), do: x + 1

      defmodule Inner do
        def g, do: 2
      end
    end

    defmodule B do
      def h, do: 3
    end
    """

    ast = parse!(source)

    where = fn modules ->
      ast |> Mutator.sites(modules: modules) |> Enum.map(&{&1.module, &1.function}) |> Enum.uniq()
    end

    assert where.(nil) == [{"A", "f/1"}, {"A.Inner", "g/0"}, {"B", "h/0"}]
    assert where.(["A"]) == [{"A", "f/1"}]
    assert where.(["A.Inner"]) == [{"A.Inner", "g/0"}]
    assert where.(["B", "A.Inner"]) == [{"A.Inner", "g/0"}, {"B", "h/0"}]
    assert where.(["C"]) == []
  end

  test "a nested module is named by its expanded alias: __MODULE__ and an absolute Elixir. alias" do
    source = """
    defmodule Outer do
      def f, do: 1

      defmodule __MODULE__.Inner do
        def g, do: 2

        defmodule __MODULE__.Deep do
          def h, do: 3
        end
      end

      defmodule Elixir.Standalone do
        def s, do: 4
      end

      defmodule Sibling do
        def t, do: 5
      end
    end
    """

    ast = parse!(source)

    names = fn modules ->
      ast |> Mutator.sites(modules: modules) |> Enum.map(& &1.module) |> Enum.uniq()
    end

    assert names.(nil) ==
             ["Outer", "Outer.Inner", "Outer.Inner.Deep", "Standalone", "Outer.Sibling"]

    assert names.(["Outer.Inner"]) == ["Outer.Inner"]
    assert names.(["Standalone"]) == ["Standalone"]
    assert names.(["Outer.Standalone"]) == []
  end

  test "an absolute alias keeps its dots, a computed alias part is described, and code after a def has no function" do
    source = """
    defmodule Outer do
      def f, do: 1
      Module.put_attribute(__MODULE__, :after_def, 7 + 8)
      defp g, do: 2
      Module.put_attribute(__MODULE__, :after_defp, 5 + 6)

      defmodule Elixir.Abs.Two do
        def h, do: 3
      end

      defmodule unquote(m).Inner do
        def k, do: 4
      end
    end
    """

    sites = parse!(source) |> Mutator.sites([])

    assert sites |> Enum.map(& &1.module) |> Enum.uniq() ==
             ["Outer", "Abs.Two", "Outer.unquote(m).Inner"]

    after_defs =
      for s <- sites,
          s.module == "Outer",
          s.operator == :arithmetic_swap,
          do: {s.from, s.function}

    assert after_defs == [{"+", nil}, {"+", nil}]

    inside = for s <- sites, s.module == "Outer", s.from in ["1", "2"], do: s.function
    assert inside |> Enum.uniq() |> Enum.sort() == ["f/0", "g/0"]
  end

  test "ids run m001, m002, ... in walk order and widen past m999; the walk is deterministic" do
    body = "def a(x), do: x + 1\ndef b(x), do: [x, 2]"
    first = mutants(body)

    assert Enum.map(first, & &1.id) ==
             for(i <- 1..length(first), do: "m" <> String.pad_leading("#{i}", 3, "0"))

    assert first == mutants(body)
    assert Enum.map(first, & &1.index) == Enum.sort(Enum.map(first, & &1.index))

    bare = for i <- 1..1000, do: mutant(nil, nil, index: i)
    ids = bare |> Mutator.numbered() |> Enum.map(& &1.id)
    assert hd(ids) == "m0001"
    assert List.last(ids) == "m1000"
    assert length(Enum.uniq(ids)) == 1000

    small = for i <- 1..999, do: mutant(nil, nil, index: i)
    assert small |> Mutator.numbered() |> List.last() |> Map.fetch!(:id) == "m999"
  end

  test "apply replaces exactly the node at the mutant's index" do
    ast = parse!("defmodule Sample do\n  def f(x), do: x + 1 * 2\nend\n")
    sites = ast |> Mutator.sites() |> Mutator.numbered()
    plus = Enum.find(sites, &(&1.operator == :arithmetic_swap and &1.from == "+"))
    times = Enum.find(sites, &(&1.operator == :arithmetic_swap and &1.from == "*"))

    text = fn mutant ->
      ast |> Mutator.apply(mutant) |> Operators.unwrap() |> Macro.to_string()
    end

    original = ast |> Operators.unwrap() |> Macro.to_string()

    assert original =~ "x + 1 * 2"
    assert text.(plus) =~ "x - 1 * 2"
    assert text.(times) =~ "x + 1 / 2"
    assert text.(plus) == String.replace(original, "x + 1 * 2", "x - 1 * 2")
  end

  test "compile loads the module in memory, replacing it, and reports what does not compile" do
    name =
      Module.concat(
        Plumbline.Mutation.Sample,
        "Compiled#{System.unique_integer([:positive])}"
      )

    source = "defmodule #{inspect(name)} do\n  def f(x), do: x + 1\nend\n"
    ast = parse!(source)

    assert {:ok, [{^name, binary}]} = Mutator.compile(ast, "nofile.ex")
    assert <<"FOR1", _::32, "BEAM", _::binary>> = binary
    assert name.f(1) == 2
    refute File.exists?("nofile.ex")

    mutant = ast |> Mutator.sites() |> Enum.find(&(&1.operator == :arithmetic_swap))
    assert {:ok, [{^name, _}]} = Mutator.compile(Mutator.apply(ast, mutant), "nofile.ex")
    assert name.f(1) == 0

    broken = parse!("defmodule #{inspect(name)} do\n  def f([a, b]), do: a + b\nend\n")
    removal = broken |> Mutator.sites() |> Enum.find(&(&1.operator == :element_removal))
    assert {:error, message} = Mutator.compile(Mutator.apply(broken, removal), "nofile.ex")
    assert message =~ ~r/^line \d+:\d+: .*undefined variable "a"/

    :code.purge(name)
    :code.delete(name)
  end

  test "a source that does not parse is an error naming the file and line" do
    assert {:error, message} = Mutator.parse("defmodule A do\n  def f(\nend\n", "lib/a.ex")
    assert message =~ ~r/^lib\/a\.ex:\d+: /
  end

  @corpus Path.expand("corpus.txt", __DIR__)
  @golden Path.expand("corpus.mutants.txt", __DIR__)

  test "a corpus of every construct the operators and skip rules care about yields exactly the recorded mutants" do
    assert {:ok, ast} = Mutator.parse(File.read!(@corpus), "corpus.ex")
    lines = fn ast -> ast |> Operators.unwrap() |> Macro.to_string() |> String.split("\n") end
    original = lines.(ast)

    changed = fn mutant ->
      original
      |> List.myers_difference(lines.(Mutator.apply(ast, mutant)))
      |> Enum.flat_map(fn
        {:eq, _} -> []
        {:del, ls} -> Enum.map(ls, &("-" <> String.trim(&1)))
        {:ins, ls} -> Enum.map(ls, &("+" <> String.trim(&1)))
      end)
      |> Enum.join(" ¦ ")
    end

    text =
      ast
      |> Mutator.sites(file: "corpus.ex")
      |> Mutator.numbered()
      |> Enum.map_join("", fn m ->
        "#{m.id} #{Mutant.at(m)} #{m.module} #{m.function} #{m.operator} #{Mutant.mutation(m)} => #{changed.(m)}\n"
      end)

    assert text == File.read!(@golden)
  end

  test "a nested skipped form does not end the skipping early, and a source without a file name says nofile" do
    nested = "def a do\n  quote do\n    quote(do: 1 + 2)\n    3 + 4\n  end\n  5 + 6\nend"
    assert changes(nested, :arithmetic_swap) == [{"+", "-"}]
    assert changes(nested, :integer_shift) == [{"5", "6"}, {"5", "4"}, {"6", "7"}, {"6", "5"}]

    assert {:ok, ast} = Mutator.parse("defmodule A do\n  def f, do: 1\nend\n", "a.ex")
    assert [%Mutant{file: "nofile"} | _] = Mutator.sites(ast)
  end

  test "parsing emits no compiler warning" do
    assert {{:ok, _}, []} =
             Code.with_diagnostics(fn -> Mutator.parse("def f, do: 'charlist'", "a.ex") end)
  end

  test "compile reports an error position as a line, with a column when there is one" do
    name =
      Module.concat(
        Plumbline.Mutation.Sample,
        "Positions#{System.unique_integer([:positive])}"
      )

    ast = parse!("defmodule #{inspect(name)} do\n  def f, do: undefined_thing\nend\n")
    assert {:error, message} = Mutator.compile(ast, "nofile.ex")
    assert message =~ ~r/^line 2(:\d+)?: /
    assert message =~ "undefined"
    :code.purge(name)
    :code.delete(name)
  end

  test "an attribute read is not a documentation attribute, other attributes are mutated, code outside a module is not" do
    assert changes("def f, do: @doc <> \"x\"", :string_empty) == [{~s("x"), ~s("")}]
    assert changes("@foo 1 + 2\ndef a, do: 1", :arithmetic_swap) == [{"+", "-"}]

    source = "x = 1 + 2\ndefmodule Top.Level do\n  def f, do: 1 + 2\nend\nz = 3 + 4\n"
    ast = parse!(source)
    assert ast |> Mutator.sites() |> Enum.map(& &1.module) |> Enum.uniq() == ["Top.Level"]

    assert ast |> Mutator.sites(modules: ["Top.Level"]) |> Enum.map(& &1.module) |> Enum.uniq() ==
             ["Top.Level"]

    assert ast |> Mutator.sites(modules: ["Other"]) == []

    assert ast |> Mutator.sites() |> Enum.filter(&(&1.operator == :arithmetic_swap)) |> length() ==
             1
  end

  test "a module whose name is not an alias or an atom is reported as ?" do
    assert mutants("def f, do: 1") |> Enum.map(& &1.module) |> Enum.uniq() == ["Sample"]

    ast = parse!("defmodule \"not a module\" do\n  def f, do: 1\nend\n")
    assert ast |> Mutator.sites() |> Enum.map(& &1.module) |> Enum.uniq() == ["?"]
  end

  test "a failure with no diagnostic is reported by its message, one with a line only by its line" do
    boom = parse!("defmodule Plumbline.Mutation.Sample.Boom do\n  raise \"boom\"\nend\n")
    assert {:error, "boom"} = Mutator.compile(boom, "nofile.ex")

    missing =
      parse!(
        "defmodule Plumbline.Mutation.Sample.Missing do\n  @foo 1\n  def f, do: @foo\n  use Nothing.Here\nend\n"
      )

    assert {:error, message} = Mutator.compile(missing, "nofile.ex")
    assert message =~ ~r/^line 4: module Nothing.Here is not loaded/
  end

  test "a node is described in one line of at most 60 characters" do
    exactly = {String.to_atom(String.duplicate("a", 60)), [], nil}
    assert Operators.describe(exactly) == String.duplicate("a", 60)

    longer = {String.to_atom(String.duplicate("a", 61)), [], nil}
    assert Operators.describe(longer) == String.duplicate("a", 59) <> "…"

    assert Operators.describe(quote(do: foo(1, 2))) == "foo(1, 2)"

    assert Operators.describe(
             quote(
               do:
                 (
                   a
                   b
                 )
             )
           ) =~ "a" and
             not (Operators.describe(
                    quote(
                      do:
                        (
                          a
                          b
                        )
                    )
                  ) =~ "\n")
  end
end
