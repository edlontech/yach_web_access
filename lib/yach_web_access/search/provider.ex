defmodule YachWebAccess.Search.Provider do
  @moduledoc "Contract every web search provider implements."

  @type result :: %{title: String.t(), url: String.t(), snippet: String.t()}
  @type response :: %{answer: String.t() | nil, results: [result()]}
  @type opts :: [
          num_results: pos_integer(),
          recency: :day | :week | :month | :year | nil,
          domains: [String.t()]
        ]

  @doc "Returns the provider id used in tool arguments and config."
  @callback name() :: String.t()

  @doc "Returns whether the provider can serve a search right now."
  @callback available?() :: boolean()

  @doc "Searches the web for `query`."
  @callback search(String.t(), opts()) :: {:ok, response()} | {:error, String.t()}
end
