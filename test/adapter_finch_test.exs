defmodule ExVCR.Adapter.FinchTest do
  use ExUnit.Case, async: true
  use ExVCR.Mock, adapter: ExVCR.Adapter.Finch

  @port 34008

  setup_all do
    HttpServer.start(path: "/server", port: @port, response: "test_response")

    on_exit(fn ->
      HttpServer.stop(@port)
    end)

    :ok
  end

  test "passthrough works when CurrentRecorder has an initial state" do
    if ExVCR.Application.global_mock_enabled?() do
      ExVCR.Actor.CurrentRecorder.default_state()
      |> ExVCR.Actor.CurrentRecorder.set()
    end

    url = "http://localhost:#{@port}/server"
    {:ok, response} = Finch.build(:get, url) |> Finch.request(ExVCRFinch)
    assert response.status == 200
  end

  test "passthrough works after cassette has been used" do
    url = "http://localhost:#{@port}/server"

    use_cassette "finch_get_localhost" do
      {:ok, response} = Finch.build(:get, url) |> Finch.request(ExVCRFinch)
      assert response.status == 200
    end

    {:ok, response} = Finch.build(:get, url) |> Finch.request(ExVCRFinch)
    assert response.status == 200
  end

  test "example single request" do
    use_cassette "example_finch" do
      {:ok, response} = Finch.build(:get, "http://example.com") |> Finch.request(ExVCRFinch)
      assert response.status == 200
      assert Map.new(response.headers)["content-type"] == "text/html; charset=UTF-8"
      assert response.body =~ ~r/Example Domain/
    end
  end

  test "example multiple requests" do
    use_cassette "example_finch_multiple" do
      {:ok, response} = Finch.build(:get, "http://example.com") |> Finch.request(ExVCRFinch)
      assert response.status == 200
      assert response.body =~ ~r/Example Domain/

      {:ok, response} = Finch.build(:get, "http://example.com/2") |> Finch.request(ExVCRFinch)
      assert response.status == 404
      assert response.body =~ ~r/Example Domain/
    end
  end

  test "single request with error" do
    use_cassette "error_finch" do
      {:error, response} = Finch.build(:get, "http://invalid_url") |> Finch.request(ExVCRFinch)
      assert response == %Mint.TransportError{reason: :nxdomain}
    end
  end

  test "request with HTTPError" do
    use_cassette "finch_httperror", custom: true do
      {:error, response} = Finch.build(:get, "http://example.com/") |> Finch.request(ExVCRFinch)

      assert response == %Mint.HTTPError{
               module: Mint.HTTP2,
               reason: :too_many_concurrent_requests
             }
    end
  end

  test "request with generic timeout error" do
    use_cassette "finch_generic_timeout_error", custom: true do
      {:error, response} = Finch.build(:get, "http://example.com/") |> Finch.request(ExVCRFinch)
      assert response == %{reason: :timeout}
    end
  end

  test "request with generic string error" do
    use_cassette "finch_generic_string_error", custom: true do
      {:error, response} = Finch.build(:get, "http://example.com/") |> Finch.request(ExVCRFinch)
      assert response == %{reason: "some made up error which could happen, in theory"}
    end
  end

  test "request with tuple error" do
    use_cassette "finch_tuple_transport_error", custom: true do
      {:error, response} = Finch.build(:get, "http://example.com/") |> Finch.request(ExVCRFinch)
      assert response == %Mint.TransportError{reason: {:bad_alpn_protocol, "h3"}}
    end
  end

  test "post method" do
    use_cassette "finch_post" do
      assert_response(
        Finch.build(:post, "http://httpbin.org/post", [], "test")
        |> Finch.request(ExVCRFinch)
      )
    end
  end

  @tag :wip
  test "post method with json body" do
    use_cassette "finch_post_map" do
      assert_response(
        Finch.build(
          :post,
          "http://httpbin.org/post",
          [],
          JSX.encode!(%{
            name: "John",
            age: 30,
            city: "New York",
            country: "USA",
            isMarried: true,
            hobbies: ["reading", "traveling", "swimming"],
            address: %{
              street: "123 Main St",
              city: "Los Angeles",
              state: "CA",
              zip: "90001"
            },
            phoneNumbers: [
              %{
                type: "home",
                number: "555-555-1234"
              },
              %{
                type: "work",
                number: "555-555-5678"
              }
            ],
            favoriteColor: "blue"
          })
        )
        |> Finch.request(ExVCRFinch)
      )
    end
  end

  test "put method" do
    use_cassette "finch_put" do
      assert_response(
        Finch.build(:put, "http://httpbin.org/put", [], "test")
        |> Finch.request(ExVCRFinch, receive_timeout: 10_000)
      )
    end
  end

  test "patch method" do
    use_cassette "finch_patch" do
      assert_response(
        Finch.build(:patch, "http://httpbin.org/patch", [], "test")
        |> Finch.request(ExVCRFinch)
      )
    end
  end

  test "delete method" do
    use_cassette "finch_delete" do
      assert_response(
        Finch.build(:delete, "http://httpbin.org/delete")
        |> Finch.request(ExVCRFinch, receive_timeout: 10_000)
      )
    end
  end

  test "get fails with timeout" do
    use_cassette "finch_get_timeout" do
      {:error, error} =
        Finch.build(:get, "http://example.com") |> Finch.request(ExVCRFinch, receive_timeout: 1)

      assert error == %Mint.TransportError{reason: :timeout}
    end
  end

  test "using recorded cassette, but requesting with different url should return error" do
    use_cassette "example_finch_different" do
      {:ok, response} = Finch.build(:get, "http://example.com") |> Finch.request(ExVCRFinch)
      assert response.status == 200
      assert response.body =~ ~r/Example Domain/
    end

    use_cassette "example_finch_different" do
      assert_raise ExVCR.RequestNotMatchError, ~r/different_from_original/, fn ->
        {:ok, _response} =
          Finch.build(:get, "http://example.com/different_from_original")
          |> Finch.request(ExVCRFinch)
      end
    end
  end

  test "stub request works for Finch" do
    use_cassette :stub, url: "http://example.com/", body: "Stub Response", status_code: 200 do
      {:ok, response} = Finch.build(:get, "http://example.com") |> Finch.request(ExVCRFinch)
      assert response.body =~ ~r/Stub Response/
      assert Map.new(response.headers)["content-type"] == "text/html"
      assert response.status == 200
    end
  end

  test "stub multiple requests works on Finch" do
    stubs = [
      [url: "http://example.com/1", body: "Stub Response 1", status_code: 200],
      [url: "http://example.com/2", body: "Stub Response 2", status_code: 404]
    ]

    use_cassette :stub, stubs do
      {:ok, response} = Finch.build(:get, "http://example.com/1") |> Finch.request(ExVCRFinch)
      assert response.status == 200
      assert response.body =~ ~r/Stub Response 1/

      {:ok, response} = Finch.build(:get, "http://example.com/2") |> Finch.request(ExVCRFinch)
      assert response.status == 404
      assert response.body =~ ~r/Stub Response 2/
    end
  end

  test "single request using request!" do
    use_cassette "example_finch" do
      response = Finch.build(:get, "http://example.com") |> Finch.request!(ExVCRFinch)
      assert response.status == 200
      assert Map.new(response.headers)["content-type"] == "text/html; charset=UTF-8"
      assert response.body =~ ~r/Example Domain/
    end
  end

  test "single request with error using request!" do
    use_cassette "error_finch" do
      assert_raise(Mint.TransportError, fn ->
        Finch.build(:get, "http://invalid_url") |> Finch.request!(ExVCRFinch)
      end)
    end
  end

  test "stream_while replays the recorded response" do
    use_cassette "example_finch" do
      {:ok, entries} =
        Finch.build(:get, "http://example.com")
        |> Finch.stream_while(ExVCRFinch, [], fn entry, acc -> {:cont, [entry | acc]} end)

      entries = Enum.reverse(entries)

      assert [{:status, 200}, {:headers, headers}, {:data, body}] = entries
      assert Map.new(headers)["content-type"] == "text/html; charset=UTF-8"
      assert body =~ ~r/Example Domain/
    end
  end

  test "stream_while accepts options" do
    use_cassette "example_finch" do
      {:ok, status} =
        Finch.build(:get, "http://example.com")
        |> Finch.stream_while(
          ExVCRFinch,
          nil,
          fn
            {:status, status}, _acc -> {:cont, status}
            _entry, acc -> {:cont, acc}
          end,
          receive_timeout: 10_000
        )

      assert status == 200
    end
  end

  test "stream_while stops replaying when the callback halts" do
    use_cassette "example_finch" do
      {:ok, entries} =
        Finch.build(:get, "http://example.com")
        |> Finch.stream_while(ExVCRFinch, [], fn
          {:status, _} = entry, acc -> {:cont, [entry | acc]}
          {:headers, _} = entry, acc -> {:halt, [entry | acc]}
        end)

      assert [{:headers, _}, {:status, 200}] = entries
    end
  end

  test "stream_while with multiple requests" do
    use_cassette "example_finch_multiple" do
      assert {:ok, 200} = stream_status("http://example.com")
      assert {:ok, 404} = stream_status("http://example.com/2")
    end
  end

  test "stream_while with error returns the reason and the accumulator" do
    use_cassette "error_finch" do
      assert {:error, %Mint.TransportError{reason: :nxdomain}, :untouched} =
               Finch.build(:get, "http://invalid_url")
               |> Finch.stream_while(ExVCRFinch, :untouched, fn _entry, acc -> {:cont, acc} end)
    end
  end

  test "stub request works for stream_while" do
    use_cassette :stub, url: "http://example.com/", body: "Stub Response", status_code: 200 do
      {:ok, entries} =
        Finch.build(:get, "http://example.com")
        |> Finch.stream_while(ExVCRFinch, [], fn entry, acc -> {:cont, [entry | acc]} end)

      assert Enum.reverse(entries) == [
               {:status, 200},
               {:headers, [{"content-type", "text/html"}]},
               {:data, "Stub Response"}
             ]
    end
  end

  defp stream_status(url) do
    Finch.build(:get, url)
    |> Finch.stream_while(ExVCRFinch, nil, fn
      {:status, status}, _acc -> {:cont, status}
      _entry, acc -> {:cont, acc}
    end)
  end

  defp assert_response({:ok, response}, function \\ nil) do
    assert response.status in 200..299
    assert Map.new(response.headers)["connection"] == "keep-alive"
    assert is_binary(response.body)
    if function != nil, do: function.(response)
  end
end
