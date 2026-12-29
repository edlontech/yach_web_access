defmodule YachWebAccess.Search do
  @moduledoc "Routes searches to a selected provider or through the automatic fallback chain."

  alias YachWebAccess.Search.{Brave, Exa, OpenAI, Perplexity, Provider}

  @order [Exa, OpenAI, Perplexity, Brave]

  @doc "Returns provider names in automatic selection order."
  @spec providers() :: [String.t()]
  def providers, do: Enum.map(@order, & &1.name())

  @doc "Runs a search using the selected provider."
  @spec run(String.t(), String.t(), Provider.opts()) ::
          {:ok, %{provider: String.t(), response: Provider.response()}} | {:error, String.t()}
  def run(query, provider, opts) do
    case provider |> String.trim() |> String.downcase() do
      "auto" -> auto(query, opts)
      name -> forced(query, name, opts)
    end
  end

  defp auto(query, opts) do
    query
    |> attempts(opts)
    |> Enum.reduce_while([], fn {provider, search}, reasons ->
      name = provider.name()
      missing_key = Provider.missing_key(String.to_existing_atom(name))

      case search.() do
        {:ok, %{answer: answer, results: results} = response} ->
          if results != [] or (is_binary(answer) and String.trim(answer) != "") do
            {:halt, {:ok, %{provider: name, response: response}}}
          else
            {:cont, [{name, "no results"} | reasons]}
          end

        ^missing_key ->
          {:cont, reasons}

        {:error, reason} ->
          {:cont, [{name, reason} | reasons]}
      end
    end)
    |> case do
      {:ok, _} = success ->
        success

      reasons ->
        details =
          reasons
          |> Enum.reverse()
          |> Enum.map_join("; ", fn {name, reason} -> "#{name}: #{reason}" end)

        {:error, "all providers failed: #{details}"}
    end
  end

  defp attempts(query, opts) do
    [Exa | others] = @order
    others = Enum.map(others, &{&1, fn -> &1.search(query, opts) end})

    if opts[:recency] do
      credential = Exa.credential(opts)
      exa = {Exa, fn -> Exa.search(query, opts, credential) end}
      if credential == :error, do: others ++ [exa], else: [exa | others]
    else
      [{Exa, fn -> Exa.search(query, opts) end} | others]
    end
  end

  defp forced(query, name, opts) do
    case Enum.find(@order, &(&1.name() == name)) do
      nil ->
        {:error, "unknown provider #{inspect(name)}; use auto, exa, openai, perplexity or brave"}

      provider ->
        case provider.search(query, opts) do
          {:ok, response} -> {:ok, %{provider: name, response: response}}
          {:error, _} = error -> error
        end
    end
  end
end
