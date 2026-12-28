defmodule Plumbline.APITest do
  use Plumbline.APICase, async: true

  public_api Plumbline do
    @deny :hidden
    @deny assess: 1
    @function assess: 2
    @spec assess(Plumbline.Standard.t(), map(), keyword()) :: Plumbline.Assessment.t()
    @function climb: 1
    @spec climb(Plumbline.Assessment.t(), keyword()) :: [map()]
    @spec met?(Plumbline.Assessment.t()) :: boolean()
    @spec passed?(Plumbline.Assessment.t()) :: boolean()
  end

  public_api Plumbline.BehaviorCase do
    @macro requirement: 2
    @macro scenario: 3
  end

  public_api Plumbline.Assessment do
    @struct errors: :required, results: :required, standard: :required
    @type t() :: %Plumbline.Assessment{errors: map(), results: [map()], standard: String.t()}
    @function climb: 1
    @spec climb(t(), keyword()) :: [map()]
    @spec met?(t()) :: boolean()
    @spec passed?(t()) :: boolean()
  end

  public_api Plumbline.Check do
    @struct fact: :required,
            id: :required,
            metadata: :optional,
            repairable: :optional,
            required: :optional,
            requires: :optional,
            rule: :required,
            severity: :optional,
            unit: :optional
    @type t() :: %Plumbline.Check{
            fact: String.t(),
            id: String.t(),
            metadata: map(),
            repairable: boolean(),
            required: boolean(),
            requires: [String.t()],
            rule: Plumbline.Measurement.rule(),
            severity: :critical | :warning | :info,
            unit: String.t() | nil
          }
    @spec new!(:goal | :required | String.t(), String.t(), keyword()) :: t()
  end

  public_api Plumbline.Standard do
    @struct checks: :required, id: :required
    @type member() :: Plumbline.Check.t() | t()
    @type t() :: %Plumbline.Standard{checks: [Plumbline.Check.t()], id: String.t()}
    @spec extend!(t(), [member()]) :: t()
    @spec new!(String.t(), [member()]) :: t()
  end

  public_api Plumbline.Measurement do
    @type result() :: %{
            status: :met | :drift | :unknown,
            reason: atom() | nil,
            gap: number() | nil,
            actual: term(),
            previous: term(),
            confidence: term(),
            trend: :improving | :stable | :worsening | :unknown
          }
    @type rule() :: %{
            optional(:min) => number(),
            optional(:max) => number(),
            optional(:equals) => boolean() | number() | String.t(),
            optional(:direction) => :minimize | :maximize
          }
    @spec evaluate(term(), rule()) :: result()
    @spec validate!(term()) :: :ok
  end

  public_api Plumbline.Plugin do
    @type reading() :: {map(), keyword()}
    @spec combine([reading()]) :: reading()
    @spec result([String.t()], {:ok, map()} | {:error, term()}) :: reading()
    @callback check() :: Plumbline.Check.t() | [Plumbline.Check.t()]
    @callback command() :: Plumbline.Command.t()
    @callback command(keyword()) :: Plumbline.Command.t()
    @callback observe([String.t()], keyword()) :: reading()
    @callback recommend(map()) :: String.t() | {String.t(), [String.t()]} | nil
    @callback options!(keyword()) :: keyword()
    @callback prompt(map()) :: String.t() | nil
    @optional_callbacks command: 0
    @optional_callbacks command: 1
    @optional_callbacks observe: 2
    @optional_callbacks recommend: 1
    @optional_callbacks options!: 1
    @optional_callbacks prompt: 1
  end

  public_api Plumbline.Command do
    @struct args: :required, env: :optional, executable: :required
    @type t() :: %Plumbline.Command{args: [String.t()], env: atom() | nil, executable: String.t()}
    @function mix: 1
    @spec mix([String.t(), ...], atom() | nil) :: t()
  end

  public_api Plumbline.Execution do
    @struct command: :required, error: :optional, exit_code: :optional, output: :optional
    @type t() :: %Plumbline.Execution{
            command: Plumbline.Command.t(),
            error: :launch_failed | :timeout | nil,
            exit_code: non_neg_integer() | nil,
            output: String.t()
          }
    @spec completed(Plumbline.Command.t(), binary(), non_neg_integer()) :: t()
    @spec evidence(t()) :: map()
    @spec failed(Plumbline.Command.t(), atom()) :: t()
  end

  public_api Plumbline.Runner do
    @type executor() :: (String.t(), [String.t()], keyword() ->
                           {binary(), non_neg_integer()} | {:error, atom()})
    @function run: 2
    @spec run([{String.t(), Plumbline.Command.t()}], atom() | nil, executor()) :: [
            {String.t(), Plumbline.Execution.t()}
          ]
  end

  public_api Plumbline.Project do
    @function assess: 0
    @spec assess(keyword()) :: Plumbline.Assessment.t()
    @function standard!: 2
  end

  public_api Plumbline.Config do
    @function bind: 1
    @spec bind(module(), keyword()) :: [Plumbline.Check.t()]
    @function load!: 0
    @function load!: 1
    @spec load!(Path.t(), String.t() | nil) :: Plumbline.Standard.t()
    @spec standard!(String.t(), list()) :: Plumbline.Standard.t()
  end

  public_api Plumbline.Standards.Jido do
    @function checks: 0
    @spec checks(keyword()) :: list()
  end

  public_api Plumbline.APICase do
    @macro internal: 1
    @macro public_api: 2
  end

  public_api Plumbline.Plugins.TestEvidence do
    @spec watch(map(), atom(), atom()) :: :ok
  end

  internal(Plumbline.Plugins.TestEvidence.Isolation)

  public_api Plumbline.Plugins.Mix.Test do
    @spec coverage(number()) :: Plumbline.Check.t()
  end

  public_api Plumbline.Plugins.Mix.Compile do
  end

  public_api Plumbline.Plugins.Mix.Credo do
  end

  public_api Plumbline.Plugins.Mix.PlumblineCredo do
  end

  internal(Plumbline.Credo.TestCalls)

  public_api Plumbline.Credo.NoGlobalEnvInAsyncTests do
  end

  public_api Plumbline.Credo.NoProcessSleepInTests do
  end

  public_api Plumbline.Credo.PreferSupervisedProcesses do
  end

  public_api Plumbline.Credo.MaxFileLength do
  end

  public_api Plumbline.Plugins.Mix.Doctor do
  end

  public_api Plumbline.Plugins.Mix.Dialyzer do
  end

  public_api Plumbline.Plugins.Mix.ExDNA do
  end

  public_api Plumbline.Plugins.Mix.Reach do
  end

  public_api Plumbline.Plugins.PackageRules do
  end

  public_api Plumbline.Plugins.Inventory do
  end

  internal(Plumbline.Plugins.Findings)
  internal(Plumbline.Plugins.PackageScope)

  public_api Plumbline.Plugins.Mix.Format do
  end

  public_api Plumbline.Plugins.Mix.UnusedDeps do
  end

  public_api Plumbline.Plugins.Mix.Xref do
  end

  public_api Plumbline.Plugins.GitHub.Repository do
  end

  public_api Plumbline.Plugins.PublicAPI do
  end

  public_api Plumbline.Plugins.Mutation do
  end

  public_api Mix.Tasks.Plumbline do
  end

  public_api Mix.Tasks.Plumbline.Climb do
  end

  public_api Mix.Tasks.Plumbline.Llm do
  end

  public_api Mix.Tasks.Plumbline.Mutate do
  end

  public_api Mix.Tasks.Plumbline.Ratchet do
  end

  internal(Plumbline.Plugins.Mutation.Target)
  internal(Plumbline.Plugins.Mutation.Worker)
  internal(Plumbline.API)
  internal(Plumbline.Ratchet)
  internal(Plumbline.Evidence)
  internal(Plumbline.Recommendation)
  internal(Plumbline.Plugins.Mix.Test.Coverage)

  @tag plumbline_api: Plumbline
  test "the root module exports only the assessment API, including hidden members" do
    assert Plumbline.__info__(:functions) ==
             [assess: 2, assess: 3, climb: 1, climb: 2, met?: 1, passed?: 1]

    assert Plumbline.__info__(:macros) == []
  end

  test "hidden implementation helpers are not public declarations" do
    refute Enum.any?(Plumbline.API.read(Plumbline.Assessment), &String.contains?(&1, "annotate"))
  end
end
