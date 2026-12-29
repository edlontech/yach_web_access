defmodule YachWebAccess.Search.OpenAI do
  @moduledoc """
  OpenAI provider. Runs the Responses API with the `web_search` tool and returns the
  grounded answer with its cited sources. Uses an OpenAI API key, else the ChatGPT plan
  token Yach holds when the user signed in with `/login`. The plan route needs a
  streamed request with `store: false`.
  """

  @behaviour YachWebAccess.Search.Provider

  alias YachWebAccess.{Credentials, HTTP}
  alias YachWebAccess.Search.Provider

  @model "gpt-6-luna"
  @recency_labels %{
    day: "past 24 hours",
    week: "past week",
    month: "past month",
    year: "past year"
  }

  @impl true
  def name, do: "openai"

  @impl true
  def available?(opts), do: credential(opts) != :error

  @impl true
  def search(query, opts) do
    case credential(opts) do
      {:ok, plan?, key} -> api_search(query, opts, key, plan?)
      :error -> Provider.missing_key(:openai)
    end
  end

  @doc "Returns whether the host lends a ChatGPT plan token through `server`."
  @spec chatgpt?(pid() | nil) :: boolean()
  def chatgpt?(server), do: match?({:ok, _}, chatgpt_token(server))

  defp credential(opts) do
    with :error <- Credentials.fetch(:openai, opts[:settings]),
         {:ok, token} <- chatgpt_token(opts[:server]) do
      {:ok, true, token}
    else
      {:ok, key} -> {:ok, false, key}
      _no_credential -> :error
    end
  end

  defp chatgpt_token(server) when is_pid(server),
    do: Yach.SDK.Auth.credential(%{server: server}, :chatgpt)

  defp chatgpt_token(_server), do: {:error, :no_session}

  defp api_search(query, opts, key, plan?) do
    client = HTTP.client("https://api.openai.com", [{"authorization", "Bearer #{key}"}], [])
    num_results = Keyword.get(opts, :num_results, 5)

    {blocked, allowed} =
      Enum.split_with(Keyword.get(opts, :domains, []), &String.starts_with?(&1, "-"))

    blocked = Enum.map(blocked, &String.trim_leading(&1, "-"))

    body = %{
      model: @model,
      input: query,
      instructions: instructions(Keyword.get(opts, :recency), num_results, allowed, blocked),
      tools: [web_search_tool(allowed, blocked)]
    }

    body = if plan?, do: Map.merge(body, %{stream: true, store: false}), else: body

    case Tesla.post(client, "/v1/responses", body) do
      {:ok, %{status: 200, body: %{"output" => output}}} when is_list(output) and not plan? ->
        parse(output, num_results)

      {:ok, %{status: 200, body: events}} when is_binary(events) and plan? ->
        with {:ok, output} <- stream_output(events, key), do: parse(output, num_results)

      other ->
        Provider.http_error(name(), other, key)
    end
  end

  defp stream_output(events, key) do
    events =
      for line <- String.split(events, ["\r\n", "\n"]),
          "data:" <> data <- [line],
          {:ok, %{} = event} <- [JSON.decode(String.trim(data))],
          do: event

    case Enum.find(events, &(&1["type"] in ["error", "response.failed", "response.incomplete"])) do
      %{"type" => "response.incomplete"} ->
        {:error, "openai response incomplete"}

      nil ->
        if Enum.any?(events, &match?(%{"type" => "response.completed"}, &1)) do
          {:ok, for(%{"type" => "response.output_item.done", "item" => item} <- events, do: item)}
        else
          {:error, "openai stream ended before response.completed"}
        end

      failed ->
        error =
          case failed do
            %{"response" => %{"error" => %{} = error}} -> error
            %{"error" => %{} = error} -> error
            _ -> failed
          end

        Provider.request_error(name(), Provider.text(error["message"], "unknown error"), key)
    end
  end

  defp instructions(recency, num_results, allowed, blocked) do
    [
      "Search the web and return a concise answer grounded only in the web results.",
      "Include clickable source citations in the response text when possible.",
      recency && "Prefer sources from the #{Map.fetch!(@recency_labels, recency)}.",
      "Prefer around #{num_results} distinct sources.",
      allowed != [] && "Only use sources from: #{Enum.join(allowed, ", ")}.",
      blocked != [] && "Do not use sources from: #{Enum.join(blocked, ", ")}."
    ]
    |> Enum.filter(&is_binary/1)
    |> Enum.join(" ")
  end

  defp web_search_tool([], []), do: %{type: "web_search"}

  defp web_search_tool(allowed, blocked) do
    filters =
      %{allowed_domains: allowed, blocked_domains: blocked}
      |> Map.reject(fn {_, list} -> list == [] end)

    %{type: "web_search", filters: filters}
  end

  defp parse(output, num_results) do
    if Enum.any?(output, &match?(%{"type" => "web_search_call"}, &1)) do
      parts =
        for %{"type" => "message", "content" => content} <- output,
            %{"type" => "output_text", "text" => text} = part <- Provider.list(content),
            is_binary(text),
            do: part

      answer = parts |> Enum.map_join("\n", & &1["text"]) |> String.trim()

      results =
        for part <- parts,
            %{"type" => "url_citation", "url" => url} = citation <-
              Provider.list(part["annotations"]),
            is_binary(url) and url != "" do
          {url, citation, part["text"]}
        end
        |> Enum.uniq_by(&elem(&1, 0))
        |> Enum.take(num_results)
        |> Enum.map(fn {url, citation, text} ->
          %{
            title: Provider.text(citation["title"], url),
            url: url,
            snippet: snippet(text, citation)
          }
        end)

      {:ok, %{answer: answer, results: results}}
    else
      {:error, "openai answered without running web search"}
    end
  end

  defp snippet(text, %{"start_index" => first, "end_index" => last})
       when is_integer(first) and is_integer(last) and first >= 0 and last >= first do
    from = max(first - 100, 0)

    text
    |> String.slice(from, last + 100 - from)
    |> String.replace(~r/\[([^\]]*)\]\([^)]*\)/, "\\1")
    |> String.trim()
    |> String.slice(0, 200)
  end

  defp snippet(_text, _citation), do: ""
end
