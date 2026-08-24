if Code.ensure_loaded?(Finch) do
  defmodule ExVCR.Adapter.Finch do
    @moduledoc """
    Provides adapter methods to mock Finch methods.
    """

    use ExVCR.Adapter

    alias ExVCR.Util

    defmacro __using__(_opts) do
      # do nothing
    end

    defdelegate convert_from_string(string), to: ExVCR.Adapter.Finch.Converter
    defdelegate convert_to_string(request, response), to: ExVCR.Adapter.Finch.Converter
    defdelegate parse_request_body(request_body), to: ExVCR.Adapter.Finch.Converter

    @doc """
    Returns the name of the mock target module.
    """
    def module_name do
      Finch
    end

    @doc """
    Returns list of the mock target methods with function name and callback.
    Implementation for global mock.
    """
    def target_methods() do
      request_fun = &ExVCR.Recorder.request/1

      [
        {:request, &ExVCR.Recorder.request([&1, &2])},
        {:request, &ExVCR.Recorder.request([&1, &2, &3])},
        {:request!, &(ExVCR.Recorder.request([&1, &2]) |> handle_response_for_request!())},
        {:request!, &(ExVCR.Recorder.request([&1, &2, &3]) |> handle_response_for_request!())},
        {:stream_while, &handle_stream_while(request_fun, [&1, &2, &3, &4])},
        {:stream_while, &handle_stream_while(request_fun, [&1, &2, &3, &4, &5])}
      ]
    end

    @doc """
    Returns list of the mock target methods with function name and callback.
    """
    def target_methods(recorder) do
      request_fun = &ExVCR.Recorder.request(recorder, &1)

      [
        {:request, &ExVCR.Recorder.request(recorder, [&1, &2])},
        {:request, &ExVCR.Recorder.request(recorder, [&1, &2, &3])},
        {:request!, &(ExVCR.Recorder.request(recorder, [&1, &2]) |> handle_response_for_request!())},
        {:request!, &(ExVCR.Recorder.request(recorder, [&1, &2, &3]) |> handle_response_for_request!())},
        {:stream_while, &handle_stream_while(request_fun, [&1, &2, &3, &4])},
        {:stream_while, &handle_stream_while(request_fun, [&1, &2, &3, &4, &5])}
      ]
    end

    @doc """
    Generate key for searching response.
    """
    def generate_keys_for_request(request) do
      req = Enum.fetch!(request, 0)
      url = Util.build_url(req.scheme, req.host, req.path, req.port, req.query)

      [url: url, method: String.downcase(req.method), request_body: req.body, headers: req.headers]
    end

    @doc """
    Callback from ExVCR.Handler when response is retrieved from the HTTP server.
    """
    def hook_response_from_server(response) do
      apply_filters(response)
    end

    @doc """
    Callback from ExVCR.Handler to get the response content tuple from the ExVCR.Response record.
    """
    def get_response_value_from_cache(response) do
      if response.type == "error" do
        {:error, response.body}
      else
        finch_response = %Finch.Response{
          status: response.status_code,
          headers: response.headers,
          body: response.body
        }

        {:ok, finch_response}
      end
    end

    defp apply_filters({:ok, %Finch.Response{} = response}) do
      filtered_response = apply_filters(response)
      {:ok, filtered_response}
    end

    defp apply_filters({:ok, {%Finch.Response{} = response, acc}}) do
      {:ok, {apply_filters(response), acc}}
    end

    defp apply_filters({:error, reason, {%Finch.Response{} = response, acc}}) do
      {:error, reason, {apply_filters(response), acc}}
    end

    defp apply_filters(%Finch.Response{} = response) do
      replaced_body = to_string(response.body) |> ExVCR.Filter.filter_sensitive_data()
      filtered_headers = ExVCR.Filter.remove_blacklisted_headers(response.headers)

      response
      |> Map.put(:body, replaced_body)
      |> Map.put(:headers, filtered_headers)
    end

    defp apply_filters({:error, reason}), do: {:error, reason}

    defp handle_response_for_request!({:ok, resp}), do: resp
    defp handle_response_for_request!({:error, error}), do: raise(error)
    defp handle_response_for_request!(resp), do: resp

    # Handles `Finch.stream_while/4` and `Finch.stream_while/5`.
    #
    # The caller's `fun`/`acc` pair is wrapped so that the streamed entries can be collected into
    # a `Finch.Response` while still being handed to `fun` as they arrive. When the request is
    # served from a cassette instead, the recorded response is replayed into `fun` as a
    # `{:status, _}`, `{:headers, _}`, `{:data, _}` sequence.
    #
    # Note that `{:trailers, _}` entries are passed through to `fun` when streaming from the
    # server, but are not persisted in the cassette, as the cassette format has no place for them.
    defp handle_stream_while(request_fun, [request, name, acc, fun]) do
      handle_stream_while(request_fun, [request, name, acc, fun, []])
    end

    defp handle_stream_while(request_fun, [request, name, acc, fun, opts]) do
      request_fun.([request, name, {%Finch.Response{}, acc}, collect_stream_entries(fun), opts])
      |> handle_response_for_stream_while(fun, acc)
    end

    defp collect_stream_entries(fun) do
      fn entry, {response, acc} ->
        response = collect_stream_entry(response, entry)

        case fun.(entry, acc) do
          {:cont, acc} -> {:cont, {response, acc}}
          {:halt, acc} -> {:halt, {response, acc}}
          other -> other
        end
      end
    end

    defp collect_stream_entry(response, {:status, status}), do: %{response | status: status}
    defp collect_stream_entry(response, {:headers, headers}), do: %{response | headers: response.headers ++ headers}
    defp collect_stream_entry(response, {:data, data}), do: %{response | body: response.body <> data}

    defp collect_stream_entry(response, {:trailers, trailers}),
      do: %{response | trailers: response.trailers ++ trailers}

    defp collect_stream_entry(response, _entry), do: response

    # Streamed from the server - the entries were already handed to `fun`, so only unwrap the acc.
    defp handle_response_for_stream_while({:ok, {%Finch.Response{}, acc}}, _fun, _acc), do: {:ok, acc}

    defp handle_response_for_stream_while({:error, reason, {%Finch.Response{}, acc}}, _fun, _acc) do
      {:error, reason, acc}
    end

    # Served from the cassette - replay the recorded response into `fun`.
    defp handle_response_for_stream_while({:ok, %Finch.Response{} = response}, fun, acc) do
      {:ok, Enum.reduce_while(stream_entries(response), acc, fun)}
    end

    defp handle_response_for_stream_while({:error, reason}, _fun, acc), do: {:error, reason, acc}

    defp stream_entries(%Finch.Response{} = response) do
      [{:status, response.status}, {:headers, response.headers}] ++
        case response.body do
          empty when empty in [nil, ""] -> []
          body -> [{:data, body}]
        end
    end

    @doc """
    Default definitions for stub.
    """
    def default_stub_params(:headers), do: %{"content-type" => "text/html"}
    def default_stub_params(:status_code), do: 200
  end
else
  defmodule ExVCR.Adapter.Finch do
    def module_name, do: raise("Missing dependency: Finch")
    def target_methods, do: raise("Missing dependency: Finch")
  end
end
