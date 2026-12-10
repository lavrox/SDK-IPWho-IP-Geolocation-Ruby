# frozen_string_literal: true

# IPWho Ruby SDK v2.0.0
# ======================
#
# Enterprise-grade client for the IPWho IP Geolocation API.
# Requires Ruby >= 2.5. Uses only the standard library.
#
# Endpoints:
#   - lookup(ip)     — geolocation for a specific IPv4/IPv6 address
#   - me()           — geolocation for the caller's IP
#   - bulk(ips)      — batch lookup for multiple IPs
#
# API docs: https://api.ipwho.org

require "json"
require "net/http"
require "openssl"
require "uri"

module IpwhoApi
  VERSION = "2.0.0".freeze

  # ── Exceptions ────────────────────────────────────────────────────

  class Error < StandardError
    attr_accessor :error
  end
  class InvalidIPError < Error; end
  class RateLimitError < Error; end
  class APIResponseError < Error; end

  # ── Data objects (Struct-based, mirror OpenAPI schema) ────────────

  module ResponseFields
    def self.object(hash, key, type)
      value = hash[key]
      return nil if value.nil?
      raise APIResponseError, "Malformed JSON response: expected an object for #{key}" unless value.is_a?(Hash)

      type.from_hash(value)
    end
  end
  private_constant :ResponseFields

  # All data objects use camelCase keys matching the API response.

  GeoLocation = Struct.new(
    :continent, :continentCode, :country, :countryCode, :capital,
    :region, :regionCode, :city, :postalCode, :dialCode,
    :isInEu, :latitude, :longitude, :accuracyRadius,
    keyword_init: true
  ) do
    def self.from_hash(hash)
      new(
        continent:      hash["continent"],
        continentCode:  hash["continentCode"],
        country:        hash["country"],
        countryCode:    hash["countryCode"],
        capital:        hash["capital"],
        region:         hash["region"],
        regionCode:     hash["regionCode"],
        city:           hash["city"],
        postalCode:     hash["postal_Code"],
        dialCode:       hash["dial_code"],
        isInEu:         hash["is_in_eu"],
        latitude:       hash["latitude"],
        longitude:      hash["longitude"],
        accuracyRadius: hash["accuracy_radius"]
      )
    end
  end

  Timezone = Struct.new(
    :timeZone, :abbr, :offset, :isDst, :utc, :currentTime,
    keyword_init: true
  ) do
    def self.from_hash(hash)
      new(
        timeZone:    hash["time_zone"],
        abbr:        hash["abbr"],
        offset:      hash["offset"],
        isDst:       hash["is_dst"],
        utc:         hash["utc"],
        currentTime: hash["current_time"]
      )
    end
  end

  Flag = Struct.new(:flagIcon, :flagUnicode, keyword_init: true) do
    def self.from_hash(hash)
      new(flagIcon: hash["flag_Icon"], flagUnicode: hash["flag_unicode"])
    end
  end

  Currency = Struct.new(
    :code, :symbol, :name, :namePlural, :hexUnicode,
    keyword_init: true
  ) do
    def self.from_hash(hash)
      new(
        code:       hash["code"],
        symbol:     hash["symbol"],
        name:       hash["name"],
        namePlural: hash["name_plural"],
        hexUnicode: hash["hex_unicode"]
      )
    end
  end

  Connection = Struct.new(
    :asnNumber, :asnOrg, :isp, :org, :domain, :connectionType,
    keyword_init: true
  ) do
    def self.from_hash(hash)
      new(
        asnNumber:      hash["asn_number"],
        asnOrg:         hash["asn_org"],
        isp:            hash["isp"],
        org:            hash["org"],
        domain:         hash["domain"],
        connectionType: hash["connection_type"]
      )
    end
  end

  Security = Struct.new(:isVpn, :isTor, :isThreat, keyword_init: true) do
    def self.from_hash(hash)
      new(
        isVpn:    hash["isVpn"],
        isTor:    hash["isTor"],
        isThreat: hash["isThreat"]
      )
    end
  end

  UserAgentBrowser = Struct.new(:name, :version, keyword_init: true) do
    def self.from_hash(hash)
      new(name: hash["name"], version: hash["version"])
    end
  end

  UserAgentEngine = Struct.new(:name, :version, keyword_init: true) do
    def self.from_hash(hash)
      new(name: hash["name"], version: hash["version"])
    end
  end

  UserAgentOS = Struct.new(:name, :version, keyword_init: true) do
    def self.from_hash(hash)
      new(name: hash["name"], version: hash["version"])
    end
  end

  UserAgentDevice = Struct.new(:type, :vendor, :model, keyword_init: true) do
    def self.from_hash(hash)
      new(type: hash["type"], vendor: hash["vendor"], model: hash["model"])
    end
  end

  UserAgentCPU = Struct.new(:architecture, keyword_init: true) do
    def self.from_hash(hash)
      new(architecture: hash["architecture"])
    end
  end

  UserAgent = Struct.new(:browser, :engine, :os, :device, :cpu, keyword_init: true) do
    def self.from_hash(hash)
      new(
        browser: ResponseFields.object(hash, "browser", UserAgentBrowser),
        engine:  ResponseFields.object(hash, "engine", UserAgentEngine),
        os:      ResponseFields.object(hash, "os", UserAgentOS),
        device:  ResponseFields.object(hash, "device", UserAgentDevice),
        cpu:     ResponseFields.object(hash, "cpu", UserAgentCPU)
      )
    end
  end

  GeoData = Struct.new(
    :ip, :geoLocation, :timezone, :flag, :currency, :connection, :security, :userAgent,
    keyword_init: true
  ) do
    def self.from_hash(hash)
      new(
        ip:          hash["ip"] || "",
        geoLocation: ResponseFields.object(hash, "geoLocation", GeoLocation),
        timezone:    ResponseFields.object(hash, "timezone", Timezone),
        flag:        ResponseFields.object(hash, "flag", Flag),
        currency:    ResponseFields.object(hash, "currency", Currency),
        connection:  ResponseFields.object(hash, "connection", Connection),
        security:    ResponseFields.object(hash, "security", Security),
        userAgent:   ResponseFields.object(hash, "userAgent", UserAgent)
      )
    end
  end

  ErrorResponse = Struct.new(:success, :message, keyword_init: true) do
    def self.from_hash(hash)
      new(success: hash["success"], message: hash["message"])
    end
  end

  # The +data+ of a bulk response: one IpGeoResponse per address.
  BulkData = Struct.new(:responseArray, keyword_init: true)

  IpGeoResponse = Struct.new(:success, :data, :message, keyword_init: true) do
    attr_accessor :error

    def self.from_hash(hash)
      data = hash.fetch("data", hash)
      unless data.nil? || data.is_a?(Hash)
        raise APIResponseError, "Malformed JSON response: expected an object for data"
      end

      mapped = if data && data.key?("responseArray")
                 rows = data["responseArray"]
                 unless rows.is_a?(Array)
                   raise APIResponseError, "Malformed JSON response: expected a responseArray"
                 end
                 BulkData.new(responseArray: rows.map { |row| from_bulk_row(row) })
               elsif data && (hash.key?("data") || GeoData.members.any? { |key| data.key?(key.to_s) })
                 GeoData.from_hash(data)
               end
      response = new(success: hash["success"], data: mapped, message: hash["message"])
      response.error = hash["error"]
      response
    end

    # The API sends flat rows. Legacy gateways wrap the IP data in "data".
    def self.from_bulk_row(row)
      unless row.is_a?(Hash) && [true, false].include?(row["success"])
        raise APIResponseError, "Malformed JSON response: expected a bulk row with boolean success"
      end

      data = row.fetch("data", row)
      unless data.is_a?(Hash) || (data.nil? && !row["success"])
        raise APIResponseError, "Malformed JSON response: expected an object for bulk row data"
      end

      data = GeoData.new(ip: (data && data["ip"]) || row["ip"] || "") unless row["success"]
      data = GeoData.from_hash(data) if row["success"]
      response = new(success: row["success"], data: data, message: row["message"])
      response.error = row["error"]
      response
    end
  end

  # ── Client ──────────────────────────────────────────────────────────

  class Client
    DEFAULT_BASE_URL = "https://api.ipwho.org".freeze

    # @param api_key [String] Your IPWho API key (required).
    # @param options [Hash]
    # @option options [String] :base_url Override base URL (default https://api.ipwho.org).
    # @option options [Numeric] :timeout Request timeout in seconds (default 30).
    def initialize(api_key, options = {})
      api_key = api_key.to_s.strip
      raise APIResponseError, "api_key is required" if api_key.empty?
      # The key is sent in a header. Reject it here, without repeating it.
      unless api_key.each_byte.all? { |byte| byte.between?(0x20, 0x7e) }
        raise APIResponseError, "api_key contains characters that are not allowed"
      end

      @api_key = api_key
      encoded_key = URI.encode_www_form_component(api_key)
      @key_pattern = Regexp.union(api_key, encoded_key, encoded_key.gsub("+", "%20"), JSON.generate(api_key)[1...-1])
      @base_url = URI.parse(options[:base_url] || DEFAULT_BASE_URL)
      unless @base_url.is_a?(URI::HTTP) && @base_url.host && !@base_url.host.empty? && !@base_url.userinfo
        raise APIResponseError, "base_url must be an HTTP(S) URL without user information"
      end

      @base_query = URI.decode_www_form(@base_url.query.to_s)
      if @base_query.any? { |name, _| name.match?(/\Aapi_?key\z/i) }
        raise APIResponseError, "Send the API key via the api_key argument"
      end
      @timeout = options[:timeout] || 30
    rescue URI::Error, ArgumentError, TypeError
      raise APIResponseError, "Invalid base_url", cause: nil
    end

    def inspect
      "#<#{self.class}:0x#{object_id.to_s(16)}>"
    end

    # ── public API ──────────────────────────────────────────────────

    # Look up geolocation for a specific IPv4 or IPv6 address.
    #
    # @param ip [String] The IP address.
    # @param options [Hash]
    # @option options [String] :format json|xml|csv (default json)
    # @option options [String] :fields Comma-separated fields filter
    # @return [IpwhoApi::IpGeoResponse]
    # @raise [IpwhoApi::InvalidIPError] – 404
    # @raise [IpwhoApi::RateLimitError] – 429
    # @raise [IpwhoApi::APIResponseError] – other errors
    def lookup(ip, options = {})
      format = options[:format] || "json"
      params = build_params(format, options[:fields])
      get("/ip/#{encode_segment(ip)}", params, format)
    end

    # Look up geolocation for the caller's own IP address.
    #
    # @param options [Hash]
    # @option options [String] :format json|xml|csv (default json)
    # @option options [String] :fields Comma-separated fields filter
    # @return [IpwhoApi::IpGeoResponse]
    # @raise [IpwhoApi::APIResponseError]
    def me(options = {})
      format = options[:format] || "json"
      params = build_params(format, options[:fields])
      get("/me", params, format)
    end

    # Batch-lookup multiple IP addresses.
    #
    # @param ips [Array<String>] List of IPv4 or IPv6 addresses.
    # @return [IpwhoApi::IpGeoResponse] Response with data.responseArray: one
    #   IpGeoResponse per address. Check each row's success. A failed row has a
    #   message, and its data holds only the ip.
    # @raise [IpwhoApi::APIResponseError]
    def bulk(ips)
      raise APIResponseError, "ips must not be empty" if ips.nil? || ips.empty?

      bulk_param = ips.join(",")
      get("/bulk/#{encode_segment(bulk_param)}", {}, "json", bulk: true)
    end

    private

    # Percent-encode one path segment.
    def encode_segment(value)
      URI.encode_www_form_component(value.to_s).gsub("+", "%20")
    end

    # Build query parameters. The API key is sent in a header instead.
    def build_params(format, fields)
      params = {}
      params[:format] = format if format != "json"
      params[:get]    = fields if fields && !fields.empty?
      params
    end

    # Send one GET request. Any transport failure becomes APIResponseError.
    def perform(uri)
      request = Net::HTTP::Get.new(uri)
      request["Accept"]        = "application/json"
      request["Authorization"] = "Bearer #{@api_key}"
      request["User-Agent"]    = "ipwho-ruby-sdk/#{VERSION}"

      http = http_connection(uri)
      http.start { |connection| connection.request(request) }
    rescue StandardError => e
      raise APIResponseError, "Request failed: #{redact(e.message)}", cause: nil
    end

    def http_connection(uri)
      # Use the destination's scheme and no_proxy rules. Ruby 2.5 and 2.6 on
      # Windows ignore credentials when Net::HTTP resolves the proxy itself.
      proxy = uri.find_proxy
      http = if proxy
               parser = URI::DEFAULT_PARSER
               Net::HTTP.new(uri.hostname, uri.port, proxy.hostname, proxy.port,
                             proxy.user && parser.unescape(proxy.user),
                             proxy.password && parser.unescape(proxy.password))
             else
               Net::HTTP.new(uri.hostname, uri.port, nil)
             end
      if uri.scheme == "https"
        http.use_ssl = true
        http.verify_mode = OpenSSL::SSL::VERIFY_PEER
      end
      http.open_timeout = @timeout
      http.read_timeout = @timeout
      http.write_timeout = @timeout if http.respond_to?(:write_timeout=)
      # Net::HTTP would otherwise repeat a timed-out GET.
      http.max_retries = 0
      http
    end

    # Execute a GET request and return typed response.
    def get(path, params, format, bulk: false)
      uri = @base_url.dup
      uri.path = uri.path.sub(%r{/+\z}, "") + path
      names = params.keys.map(&:to_s)
      query = @base_query.reject { |name, _| names.include?(name) } + params.to_a
      uri.query = query.empty? ? nil : URI.encode_www_form(query)

      response = perform(uri)
      status   = response.code.to_i
      body     = response.body.to_s.dup.force_encoding(Encoding::UTF_8)

      raise_http_error(status, body) unless status.between?(200, 299)

      # Non-JSON formats: wrap raw text
      unless format == "json"
        return IpGeoResponse.new(
          success: true,
          data: GeoData.new(ip: body),
          message: nil
        )
      end

      # JSON success path
      raise APIResponseError, "Invalid JSON response" unless body.valid_encoding?
      payload = JSON.parse(body)
      unless payload.is_a?(Hash) && [true, false].include?(payload["success"])
        raise APIResponseError, "Malformed JSON response: expected an object with boolean success"
      end

      unless payload["success"]
        message = text(payload["message"]) || text(payload["error"]) || "API returned success=false"
        raise_response_error(APIResponseError, message, payload["error"])
      end

      result = IpGeoResponse.from_hash(payload)
      if bulk
        unless result.data.is_a?(BulkData)
          raise APIResponseError, "Malformed JSON response: expected bulk responseArray"
        end
        result.data.responseArray.each { |row| redact_response(row) }
      elsif result.data.is_a?(BulkData) || (result.data.nil? && !payload.key?("data"))
        raise APIResponseError, "Malformed JSON response: expected IP data"
      end
      redact_response(result)
    rescue JSON::ParserError
      raise APIResponseError, "Invalid JSON response", cause: nil
    end

    def raise_http_error(status, body)
      payload = parse_error_body(body)
      code = payload["error"]
      message = text(payload["message"]) || text(code) || text(body) || "Unknown API error"
      case status
      when 404 then raise_response_error(InvalidIPError, message, code)
      when 429 then raise_response_error(RateLimitError, message, code)
      else raise_response_error(APIResponseError, "HTTP #{status}: #{message}", code)
      end
    end

    def parse_error_body(body)
      payload = JSON.parse(body)
      payload.is_a?(Hash) ? payload : {}
    rescue JSON::ParserError
      {}
    end

    def raise_response_error(type, message, code)
      error = type.new(redact(message))
      error.error = redact(code)
      raise error
    end

    def redact_response(response)
      response.message = redact(response.message)
      response.error = redact(response.error)
      response
    end

    def text(value)
      value if value.is_a?(String) && !value.empty?
    end

    def redact(value)
      return nil unless value.is_a?(String)

      value.scrub.gsub(@key_pattern) { "[REDACTED]" }
    end
  end
end

# ═══════════════════════════════════════════════════════════════════════
# Example usage
# ═══════════════════════════════════════════════════════════════════════

if __FILE__ == $PROGRAM_NAME
  api_key = ENV["IPWHO_API_KEY"] || "sk.xxxx"
  client = IpwhoApi::Client.new(api_key)

  # Single lookup
  resp = client.lookup("8.8.8.8")
  if resp.data&.geoLocation
    gl = resp.data.geoLocation
    puts "IP: #{resp.data.ip}  |  #{gl.city}, #{gl.country} (#{gl.latitude}, #{gl.longitude})"
  end
  if resp.data&.currency
    puts "Currency: #{resp.data.currency.code} (#{resp.data.currency.symbol})"
  end

  # Self lookup
  me = client.me
  puts "\nMy IP: #{me.data&.ip || 'unknown'}"

  # Bulk
  bulk = client.bulk(["8.8.8.8", "1.1.1.1"])
  puts "\nBulk: success=#{bulk.success}"
end
