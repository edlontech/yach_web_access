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
    @order
    |> Enum.filter(& &1.available?(opts))
    |> Enum.reduce_while([], fn provider, reasons ->
      case provider.search(query, opts) do
        {:ok, %{answer: answer, results: results} = response} ->
          if results != [] or (is_binary(answer) and String.trim(answer) != "") do
            {:halt, {:ok, %{provider: provider.name(), response: response}}}
          else
            {:cont, [{provider.name(), "no results"} | reasons]}
          end

        {:error, reason} ->
          {:cont, [{provider.name(), reason} | reasons]}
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

  defp forced(query, name, opts) do
    case Enum.find(@order, &(&1.name() == name)) do
      nil ->
        {:error, "unknown provider #{inspect(name)}; use auto, exa, openai, perplexity or brave"}

      provider ->
        if provider.available?(opts) do
          case provider.search(query, opts) do
            {:ok, response} -> {:ok, %{provider: name, response: response}}
            {:error, _} = error -> error
          end
        else
          Provider.missing_key(String.to_existing_atom(name))
        end
    end
  end
end
