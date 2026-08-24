defmodule ExVCR.RecorderFinchTest do
  use ExUnit.Case, async: true
  use ExVCR.Mock, adapter: ExVCR.Adapter.Finch

  @dummy_cassette_dir "tmp/vcr_tmp/vcr_cassettes_finch"
  @port 34003
  @url "http://localhost:#{@port}/server"
  @url_with_query "http://localhost:#{@port}/server?password=sample"

  setup_all do
    on_exit(fn ->
      File.rm_rf(@dummy_cassette_dir)
      HttpServer.stop(@port)
      :ok
    end)

    HttpServer.start(path: "/server", port: @port, response: "test_response")
    :ok
  end

  setup do
    ExVCR.Config.cassette_library_dir(@dummy_cassette_dir)
  end

  test "forcefully getting response from server by removing json in advance" do
    use_cassette "server1" do
      {:ok, response} = Finch.build(:get, @url) |> Finch.request(ExVCRFinch)
      assert response.body =~ ~r/test_response/
    end
  end

  test "forcefully getting response from server, then loading from cache by recording twice" do
    use_cassette "server2" do
      {:ok, response} = Finch.build(:get, @url) |> Finch.request(ExVCRFinch)
      assert response.body =~ ~r/test_response/
    end

    use_cassette "server2" do
      {:ok, response} = Finch.build(:get, @url) |> Finch.request(ExVCRFinch)
      assert response.body =~ ~r/test_response/
    end
  end

  test "forcefully getting response from server using stream_while" do
    use_cassette "server_stream_while" do
      {:ok, entries} =
        Finch.build(:get, @url)
        |> Finch.stream_while(ExVCRFinch, [], fn entry, acc -> {:cont, [entry | acc]} end)

      assert collected_body(entries) =~ ~r/test_response/
      assert {:status, 200} in entries
    end

    # The recorded cassette can be replayed back into stream_while.
    use_cassette "server_stream_while" do
      {:ok, entries} =
        Finch.build(:get, @url)
        |> Finch.stream_while(ExVCRFinch, [], fn entry, acc -> {:cont, [entry | acc]} end)

      assert collected_body(entries) =~ ~r/test_response/
      assert {:status, 200} in entries
    end

    # ...and into a plain request.
    use_cassette "server_stream_while" do
      {:ok, response} = Finch.build(:get, @url) |> Finch.request(ExVCRFinch)
      assert response.status == 200
      assert response.body =~ ~r/test_response/
    end
  end

  test "forcefully getting response from server using stream_while with error" do
    use_cassette "server_stream_while_error" do
      assert {:error, %Mint.TransportError{reason: :nxdomain}, :untouched} =
               Finch.build(:get, "http://invalid_url")
               |> Finch.stream_while(ExVCRFinch, :untouched, fn _entry, acc -> {:cont, acc} end)
    end

    use_cassette "server_stream_while_error" do
      assert {:error, %Mint.TransportError{reason: :nxdomain}, :untouched} =
               Finch.build(:get, "http://invalid_url")
               |> Finch.stream_while(ExVCRFinch, :untouched, fn _entry, acc -> {:cont, acc} end)
    end
  end

  test "replace sensitive data in body when recording via stream_while" do
    ExVCR.Config.filter_sensitive_data("test_response", "PLACEHOLDER")

    use_cassette "server_stream_while_sensitive_data_in_body" do
      {:ok, entries} =
        Finch.build(:get, @url)
        |> Finch.stream_while(ExVCRFinch, [], fn entry, acc -> {:cont, [entry | acc]} end)

      # The data reaches the callback unfiltered, as it comes straight from the server.
      assert collected_body(entries) =~ ~r/test_response/
    end

    cassette = File.read!("#{@dummy_cassette_dir}/server_stream_while_sensitive_data_in_body.json")
    assert cassette =~ "PLACEHOLDER"
    refute cassette =~ "test_response"

    ExVCR.Config.filter_sensitive_data(nil)
  end

  test "forcefully getting response from server with error" do
    use_cassette "server_error1" do
      {:error, reason} = Finch.build(:get, "http://invalid_url") |> Finch.request(ExVCRFinch)
      assert reason == %Mint.TransportError{reason: :nxdomain}
    end
  end

  test "forcefully getting response from server using request!" do
    use_cassette "server1" do
      response = Finch.build(:get, @url) |> Finch.request!(ExVCRFinch)
      assert response.body =~ ~r/test_response/
    end
  end

  test "forcefully getting response from server with error using request!" do
    use_cassette "server_error2" do
      assert_raise(Mint.TransportError, fn ->
        Finch.build(:get, "http://invalid_url") |> Finch.request!(ExVCRFinch)
      end)
    end
  end

  test "replace sensitive data in body" do
    ExVCR.Config.filter_sensitive_data("test_response", "PLACEHOLDER")

    use_cassette "server_sensitive_data_in_body" do
      {:ok, response} = Finch.build(:get, @url) |> Finch.request(ExVCRFinch)
      assert response.body =~ ~r/PLACEHOLDER/
    end

    ExVCR.Config.filter_sensitive_data(nil)
  end

  test "replace sensitive data in query" do
    ExVCR.Config.filter_sensitive_data("password=[a-z]+", "password=***")

    use_cassette "server_sensitive_data_in_query" do
      {:ok, response} = Finch.build(:get, @url_with_query) |> Finch.request(ExVCRFinch)
      assert response.body =~ ~r/test_response/
    end

    # The recorded cassette should contain replaced data.
    cassette = File.read!("#{@dummy_cassette_dir}/server_sensitive_data_in_query.json")
    assert cassette =~ "password=***"
    refute cassette =~ "password=sample"

    ExVCR.Config.filter_sensitive_data(nil)
  end

  test "replace sensitive data in request header" do
    ExVCR.Config.filter_request_headers("X-My-Secret-Token")

    use_cassette "sensitive_data_in_request_header" do
      {:ok, response} =
        Finch.build(:get, @url_with_query, [{"X-My-Secret-Token", "my-secret-token"}]) |> Finch.request(ExVCRFinch)

      assert response.body =~ ~r/test_response/
    end

    # The recorded cassette should contain replaced data.
    cassette = File.read!("#{@dummy_cassette_dir}/sensitive_data_in_request_header.json")
    assert cassette =~ "\"X-My-Secret-Token\": \"***\""
    refute cassette =~ "\"X-My-Secret-Token\": \"my-secret-token\""

    ExVCR.Config.filter_request_headers(nil)
  end

  test "replace sensitive data in matching request header" do
    ExVCR.Config.filter_sensitive_data("Basic [a-z]+", "Basic ***")

    use_cassette "sensitive_data_matches_in_request_headers", match_requests_on: [:headers] do
      {:ok, response} =
        Finch.build(:get, @url_with_query, [{"Authorization", "Basic credentials"}]) |> Finch.request(ExVCRFinch)

      assert response.body =~ ~r/test_response/
    end

    # The recorded cassette should contain replaced data.
    cassette = File.read!("#{@dummy_cassette_dir}/sensitive_data_matches_in_request_headers.json")
    assert cassette =~ "\"Authorization\": \"Basic ***\""

    # Attempt another request should match on filtered header
    use_cassette "sensitive_data_matches_in_request_headers", match_requests_on: [:headers] do
      {:ok, response} =
        Finch.build(:get, @url_with_query, [{"Authorization", "Basic credentials"}]) |> Finch.request(ExVCRFinch)

      assert response.body =~ ~r/test_response/
    end

    ExVCR.Config.filter_sensitive_data(nil)
  end

  test "replace sensitive data in request options" do
    ExVCR.Config.filter_request_options("pool_timeout")

    use_cassette "sensitive_data_in_request_options" do
      {:ok, response} =
        Finch.build(:get, @url_with_query, [{"Authorization", "Basic credentials"}])
        |> Finch.request(ExVCRFinch, pool_timeout: 5_000)

      assert response.body =~ ~r/test_response/
    end

    # The recorded cassette should contain replaced data.
    cassette = File.read!("#{@dummy_cassette_dir}/sensitive_data_in_request_options.json")
    assert cassette =~ "\"pool_timeout\": \"***\""
    refute cassette =~ "\"pool_timeout\": 5000"

    ExVCR.Config.filter_request_options(nil)
  end

  test "filter url param flag removes url params when recording cassettes" do
    ExVCR.Config.filter_url_params(true)

    use_cassette "example_ignore_url_params" do
      {:ok, response} = Finch.build(:get, "#{@url}?should_not_be_contained") |> Finch.request(ExVCRFinch)
      assert response.body =~ ~r/test_response/
    end

    json = File.read!("#{__DIR__}/../#{@dummy_cassette_dir}/example_ignore_url_params.json")
    refute String.contains?(json, "should_not_be_contained")
    ExVCR.Config.filter_url_params(false)
  end

  test "remove blacklisted headers" do
    ExVCR.Config.response_headers_blacklist(["date"])

    use_cassette "remove_blacklisted_headers" do
      {:ok, response} = Finch.build(:get, @url) |> Finch.request(ExVCRFinch)

      assert Enum.sort(response.headers) == [
               {"content-length", "13"},
               {"server", "Cowboy"}
             ]
    end

    ExVCR.Config.response_headers_blacklist([])
  end

  defp collected_body(entries) do
    entries
    |> Enum.reverse()
    |> Enum.filter(&match?({:data, _}, &1))
    |> Enum.map_join(fn {:data, data} -> data end)
  end
end
