# frozen_string_literal: true

# Runs against a local stand-in server that replays recorded API responses.
# No API key and no network access are needed.

require "minitest/autorun"
require "socket"
require "ipwho"

class ClientTest < Minitest::Test
  KEY = "sk.test_secret_value"

  def setup
    @requests = []
    reply(200, fixture("lookup"))
    @server = TCPServer.new("127.0.0.1", 0)
    @thread = Thread.new { serve }
    @client = IpwhoApi::Client.new(KEY, base_url: "http://127.0.0.1:#{@server.addr[1]}", timeout: 5)
  end

  def teardown
    @thread.kill
    @thread.join
    @server.close
  end

  def test_key_is_in_the_header_and_never_in_the_url
    @client.lookup("8.8.8.8")
    @client.me
    reply(200, fixture("bulk"))
    @client.bulk(["8.8.8.8", "1.1.1.1"])

    assert_equal 3, @requests.length
    @requests.each do |request|
      assert_equal "Bearer #{KEY}", request[:headers]["authorization"]
      assert_equal "ipwho-ruby-sdk/#{IpwhoApi::VERSION}", request[:headers]["user-agent"]
      refute_includes request[:target], KEY
      refute_match(/api_?key/i, request[:target])
    end
  end

  def test_key_with_surrounding_whitespace_is_trimmed
    url = "http://127.0.0.1:#{@server.addr[1]}"
    IpwhoApi::Client.new("  #{KEY}\n", base_url: url).lookup("8.8.8.8")
    assert_equal "Bearer #{KEY}", @requests[0][:headers]["authorization"]
  end

  def test_key_with_invalid_characters_is_rejected_without_repeating_it
    error = assert_raises(IpwhoApi::APIResponseError) { IpwhoApi::Client.new("sk.secret_part\nmore") }
    refute_includes error.message, "secret_part"
    assert_raises(IpwhoApi::APIResponseError) { IpwhoApi::Client.new("  \n") }
  end

  def test_lookup_maps_the_response
    data = @client.lookup("8.8.8.8").data
    assert_equal "/ip/8.8.8.8", @requests[0][:target]
    assert_equal "8.8.8.8", data.ip
    assert_equal "United States", data.geoLocation.country
    assert_equal "US", data.geoLocation.countryCode
    assert_equal "+1", data.geoLocation.dialCode
    assert_equal 15169, data.connection.asnNumber
    assert_equal "America/Chicago", data.timezone.timeZone
    assert_equal "USD", data.currency.code
    assert_equal Encoding::UTF_8, data.flag.flagIcon.encoding
  end

  def test_lookup_accepts_a_null_currency
    reply(200, fixture("lookup-null-currency"))
    data = @client.lookup("1.1.1.1").data
    assert_equal "1.1.1.1", data.ip
    assert_nil data.currency
  end

  def test_bulk_returns_the_data_for_every_address
    reply(200, fixture("bulk"))
    rows = @client.bulk(["8.8.8.8", "1.1.1.1", "192.168.0.1", "9.9.9.9"]).data.responseArray
    assert_equal 4, rows.length

    assert rows[0].success
    assert_equal "8.8.8.8", rows[0].data.ip
    assert_equal "United States", rows[0].data.geoLocation.country
    assert_equal 15169, rows[0].data.connection.asnNumber

    assert rows[1].success
    assert_equal "1.1.1.1", rows[1].data.ip
    assert_nil rows[1].data.currency

    refute rows[2].success
    assert_equal "192.168.0.1", rows[2].data.ip
    assert_nil rows[2].data.geoLocation
    assert_equal "Reserved range/Invalid IP address", rows[2].message

    refute rows[3].success
    assert_equal "9.9.9.9", rows[3].data.ip
    assert_match(/quota/, rows[3].message)
    assert_equal "rate_limit_exceeded", rows[3].error
  end

  def test_bulk_preserves_mixed_legacy_rows_order_and_duplicates
    reply(200, JSON.generate(
      "success" => true,
      "responseArray" => [
        { "success" => true, "data" => { "ip" => "2001:db8::1", "geoLocation" => { "country" => "First" } } },
        { "success" => false, "data" => { "ip" => "192.0.2.1" }, "error" => "invalid_ip", "message" => KEY },
        { "success" => true, "ip" => "2001:db8::1", "geoLocation" => { "country" => "Last" } }
      ]
    ))
    rows = @client.bulk(["2001:db8::1", "192.0.2.1", "2001:db8::1"]).data.responseArray
    assert_equal "/bulk/2001%3Adb8%3A%3A1%2C192.0.2.1%2C2001%3Adb8%3A%3A1", @requests[0][:target]
    assert_equal ["2001:db8::1", "192.0.2.1", "2001:db8::1"], rows.map { |row| row.data.ip }
    assert_equal ["First", nil, "Last"], rows.map { |row| row.data.geoLocation&.country }
    assert_equal [true, false, true], rows.map(&:success)
    assert_equal "invalid_ip", rows[1].error
    assert_equal "[REDACTED]", rows[1].message
    assert_equal [:success, :data, :message], rows[1].members
  end

  def test_gateway_keeps_the_path_and_routing_query_with_flat_responses
    client = IpwhoApi::Client.new(KEY, base_url: "http://127.0.0.1:#{@server.addr[1]}/gateway/v1/?tenant=a&get=ip")
    reply(200, '{"success":true,"ip":"2001:db8::1","geoLocation":null,"userAgent":{"os":null}}')
    result = client.me(fields: "geoLocation,userAgent")
    assert_equal "/gateway/v1/me?tenant=a&get=geoLocation%2CuserAgent", @requests[0][:target]
    assert_equal "2001:db8::1", result.data.ip
    assert_nil result.data.geoLocation
    assert_nil result.data.userAgent.os
    assert_equal "2001:db8::1", client.lookup("2001:db8::1").data.ip
    assert_equal "/gateway/v1/ip/2001%3Adb8%3A%3A1?tenant=a&get=ip", @requests[1][:target]
  end

  def test_invalid_gateway_urls_do_not_disclose_credentials
    urls = ["http://#{KEY}@", "ftp://127.0.0.1", "http://127.0.0.1?apiKey=#{KEY}"]
    urls.each do |url|
      error = assert_raises(IpwhoApi::APIResponseError) { IpwhoApi::Client.new(KEY, base_url: url) }
      refute_includes error.message, KEY
      assert_nil error.cause
    end
  end

  def test_authenticated_proxy_uses_decoded_credentials
    saved = ENV.to_hash
    ENV.delete("no_proxy")
    ENV.delete("REQUEST_METHOD")
    ENV["http_proxy"] = "http://review:pass%2Bword@127.0.0.1:#{@server.addr[1]}"
    client = IpwhoApi::Client.new(KEY, base_url: "http://192.0.2.10", timeout: 2)
    client.me
    assert_equal "http://192.0.2.10/me", @requests[0][:target]
    assert_equal "Basic cmV2aWV3OnBhc3Mrd29yZA==", @requests[0][:headers]["proxy-authorization"]
  ensure
    ENV.replace(saved)
  end

  def test_fields_and_format_are_the_only_query_parameters
    @client.lookup("8.8.8.8", fields: "geoLocation,timezone")
    assert_equal "/ip/8.8.8.8?get=geoLocation%2Ctimezone", @requests[0][:target]
    reply(200, "ip,8.8.8.8")
    assert_equal "ip,8.8.8.8", @client.lookup("8.8.8.8", format: "csv").data.ip
    assert_equal "/ip/8.8.8.8?format=csv", @requests[1][:target]
  end

  {
    404 => ["invalid_ip", "Reserved range/Invalid IP address", IpwhoApi::InvalidIPError],
    429 => ["rate_limit_exceeded", nil, IpwhoApi::RateLimitError],
    401 => ["invalid_api_key", nil, IpwhoApi::APIResponseError]
  }.each do |status, (code, message, expected)|
    define_method("test_http_#{status}_raises") do
      reply(status, JSON.generate("error" => code, "message" => message && "#{message}: #{KEY}"))
      error = assert_raises(expected) { @client.lookup("8.8.8.8") }
      assert_equal code, error.error
      expected_message = { 404 => "#{message}: [REDACTED]", 429 => code, 401 => "HTTP 401: #{code}" }.fetch(status)
      assert_equal expected_message, error.message
    end
  end

  def test_error_messages_redact_raw_and_url_encoded_keys
    key = "sk.test+private"
    client = IpwhoApi::Client.new(key, base_url: "http://127.0.0.1:#{@server.addr[1]}")
    refute_includes client.inspect, key
    reply(502, "Gateway echoed #{key} and sk.test%2Bprivate")
    error = assert_raises(IpwhoApi::APIResponseError) { client.me }
    assert_equal "HTTP 502: Gateway echoed [REDACTED] and [REDACTED]", error.message
    assert_nil error.error

    reply(200, JSON.generate("success" => false, "message" => "Token #{key}", "error" => "invalid_api_key"))
    error = assert_raises(IpwhoApi::APIResponseError) { client.me }
    assert_equal "Token [REDACTED]", error.message
    assert_equal "invalid_api_key", error.error
  end

  def test_malformed_success_responses_raise_the_sdk_error
    ["null", "[]", '"text"', '{"success":"true"}', '{"success":true,"data":[]}',
     '{"success":true,"data":{"userAgent":{"os":"bad"}}}', "{#{KEY}", "\xFF"].each do |body|
      reply(200, body)
      error = assert_raises(IpwhoApi::APIResponseError) { @client.me }
      assert_match(/(Invalid|Malformed) JSON response/, error.message)
      assert_nil error.cause
    end
  end

  def test_invalid_bulk_containers_and_rows_raise_the_sdk_error
    ['{"ip":"8.8.8.8"}', '{"responseArray":null}', '{"responseArray":[null]}',
     '{"responseArray":[{"success":true,"data":3}]}'].each do |data|
      reply(200, "{\"success\":true,\"data\":#{data}}")
      assert_raises(IpwhoApi::APIResponseError) { @client.bulk(["8.8.8.8"]) }
    end
  end

  def test_a_timeout_is_not_retried
    @delay = 2
    client = IpwhoApi::Client.new(KEY, base_url: "http://127.0.0.1:#{@server.addr[1]}", timeout: 0.5)
    assert_raises(IpwhoApi::APIResponseError) { client.lookup("8.8.8.8") }
    sleep 3
    assert_equal 1, @requests.length
  end

  def test_connection_failure_raises_without_the_key
    unreachable = IpwhoApi::Client.new(KEY, base_url: "http://127.0.0.1:1", timeout: 5)
    error = assert_raises(IpwhoApi::APIResponseError) { unreachable.lookup("8.8.8.8") }
    assert_match(/\ARequest failed:/, error.message)
    refute_includes error.message, KEY
    assert_nil error.cause
  end

  def test_faraday_is_not_loaded
    refute defined?(Faraday)
  end

  private

  def fixture(name)
    File.read(File.join(__dir__, "fixtures", "#{name}.json"), encoding: "UTF-8")
  end

  def reply(status, body)
    @status = status
    @body = body
  end

  # A very small HTTP server: one thread per connection.
  def serve
    loop do
      socket = @server.accept
      Thread.new(socket) { |connection| answer(connection) }
    end
  end

  def answer(socket)
    target = socket.gets.to_s.split(" ")[1]
    headers = {}
    while (line = socket.gets) && line != "\r\n"
      name, value = line.split(":", 2)
      headers[name.downcase] = value.strip
    end
    @requests << { target: target, headers: headers }
    sleep @delay if @delay
    socket.write("HTTP/1.1 #{@status} Test\r\nContent-Type: application/json\r\n" \
                 "Content-Length: #{@body.bytesize}\r\nConnection: close\r\n\r\n")
    socket.write(@body)
  rescue IOError, SystemCallError
    # The client went away, which the timeout test does on purpose.
  ensure
    socket.close
  end
end
