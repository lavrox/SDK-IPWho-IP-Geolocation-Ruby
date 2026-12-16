# IPWho ([ipwho.org](https://www.ipwho.org)) Ruby SDK

[![Gem version](https://img.shields.io/gem/v/ipwho?style=flat-square)](https://rubygems.org/gems/ipwho) [![Ruby version](https://img.shields.io/badge/ruby-2.5+-red.svg)](https://www.ruby-lang.org/) [![license](https://img.shields.io/badge/license-MIT-green.svg)](https://github.com/lavrox/SDK-IPWho-IP-Geolocation-Ruby/blob/main/LICENSE)

Official Ruby SDK for the [IPWho](https://www.ipwho.org) **IP geolocation API** — geoip lookup, IP location, IP to country / latitude / longitude, ASN/ISP, timezone, currency, flag, and basic VPN, Tor and threat-level signals. Works as an IP lookup / ip-geolocation client for IPv4 and IPv6 (`lookup`, `me`, `bulk`).

- Product: [ipwho.org](https://www.ipwho.org)
- API docs: [ipwho.org/docs](https://www.ipwho.org/docs)
- Get an API key: [ipwho.org/free-plan](https://www.ipwho.org/free-plan) (free [Lavrox](https://lavrox.com) account)
- Live API host: `https://api.ipwho.org`

## API key

Open a free [Lavrox](https://lavrox.com) account to get an API key for [IPWho](https://www.ipwho.org). Create your key at [ipwho.org/free-plan](https://www.ipwho.org/free-plan) — no credit card required.

## Installation

```bash
gem install ipwho
```

```ruby
gem "ipwho", "~> 2.0"
```

Requires Ruby >= 2.5. It uses only the standard library, so there are no other gems to install. Client class: `IpwhoApi::Client`.

## Quick Start

```ruby
require "ipwho"

client = IpwhoApi::Client.new(ENV.fetch("IPWHO_API_KEY"))

res  = client.lookup("8.8.8.8")                  # GET /ip/{ip}
me   = client.me                                 # GET /me
bulk = client.bulk(["8.8.8.8", "1.1.1.1"])       # GET /bulk/{a,b,c}
```

Successful JSON:

```
IpwhoApi::IpGeoResponse
├── success
├── message
├── error (when supplied)
└── data  (GeoData, or BulkData on bulk)
    ├── ip
    ├── geoLocation
    ├── timezone
    ├── flag
    ├── currency
    ├── connection
    ├── security
    ├── userAgent
    └── responseArray   # bulk
```

The client sends your API key in the `Authorization` header, so it isn't part of the request URL.

## Reading the full response (8.8.8.8)

Live [IPWho](https://www.ipwho.org) values: United States, ASN 15169, America/Chicago, dial code +1.

```ruby
res  = client.lookup("8.8.8.8")
data = res.data

puts data.ip # 8.8.8.8

geo = data.geoLocation
puts geo.continent, geo.continentCode # North America, NA
puts geo.country, geo.countryCode     # United States, US
puts geo.capital, geo.region, geo.regionCode, geo.city
puts geo.postalCode, geo.dialCode     # +1
puts geo.isInEu, geo.latitude, geo.longitude, geo.accuracyRadius

tz = data.timezone
puts tz.timeZone # America/Chicago
puts tz.abbr, tz.offset, tz.isDst, tz.utc, tz.currentTime

puts data.flag.flagIcon    # 🇺🇸
puts data.flag.flagUnicode # U+1F1FA U+1F1F8

# currency is nil for some addresses, such as 1.1.1.1
puts data.currency&.code, data.currency&.symbol, data.currency&.name
puts data.currency&.namePlural # US dollars

conn = data.connection
puts conn.asnNumber      # 15169
puts conn.asnOrg         # Google LLC
puts conn.isp, conn.org, conn.domain
puts conn.connectionType # Corporate

puts data.security.isVpn, data.security.isTor, data.security.isThreat

if data.userAgent
  puts data.userAgent.browser&.name, data.userAgent.os&.name
end

me = client.me
puts me.data.ip

bulk = client.bulk(["8.8.8.8", "1.1.1.1"])
bulk.data.responseArray.each do |row|
  if row.success
    puts "#{row.data.ip} #{row.data.geoLocation&.country}"
  else
    puts "#{row.data.ip} #{row.error} #{row.message}"
  end
end
```

### Example JSON (mapped fields)

```json
{
  "success": true,
  "data": {
    "ip": "8.8.8.8",
    "geoLocation": {
      "country": "United States",
      "countryCode": "US",
      "dialCode": "+1",
      "isInEu": false
    },
    "timezone": { "timeZone": "America/Chicago" },
    "flag": { "flagIcon": "🇺🇸", "flagUnicode": "U+1F1FA U+1F1F8" },
    "currency": { "code": "USD", "namePlural": "US dollars" },
    "connection": {
      "asnNumber": 15169,
      "asnOrg": "Google LLC",
      "connectionType": "Corporate"
    },
    "security": { "isVpn": false, "isTor": false, "isThreat": "low" }
  }
}
```

## API Reference

### `IpwhoApi::Client.new(api_key, options = {})`

The client sends the required key as `Authorization: Bearer <key>`. `options[:base_url]` defaults to `https://api.ipwho.org`. A custom gateway can supply a path prefix and routing query parameters. Use HTTPS for remote gateways. `options[:timeout]` sets open and read timeouts in seconds and defaults to `30`.

### `lookup(ip, options = {})`

`options[:format]` accepts `"json"`, `"xml"`, or `"csv"`. `options[:fields]` accepts a comma-separated filter. With XML or CSV, the response body is available as text in `response.data.ip`.

### `me(options = {})`

Looks up the caller's address and accepts the same options as `lookup`.

### `bulk(ips)`

Per-IP rows are available at `data.responseArray` in the order returned by the server, including repeated IPs. Check each row's `success`. A failed row carries its IP in `row.data.ip`. Read `row.message` and `row.error` when the server supplies them.

### Errors

`IpwhoApi::InvalidIPError` (404), `RateLimitError` (429), and `APIResponseError` (other HTTP errors, request failures, malformed JSON responses, and unsuccessful JSON envelopes). Read `exception.error` for the server's error code when available.

## Type Definitions

Structs (keyword init):

- **GeoLocation**: `continent`, `continentCode`, `country`, `countryCode`, `capital`, `region`, `regionCode`, `city`, `postalCode`, `dialCode`, `isInEu`, `latitude`, `longitude`, `accuracyRadius`
- **Timezone**: `timeZone`, `abbr`, `offset`, `isDst`, `utc`, `currentTime`
- **Flag**: `flagIcon`, `flagUnicode`
- **Currency**: `code`, `symbol`, `name`, `namePlural`, `hexUnicode`
- **Connection**: `asnNumber`, `asnOrg`, `isp`, `org`, `domain`, `connectionType`
- **Security**: `isVpn`, `isTor`, `isThreat`
- **UserAgent**: `browser`, `engine`, `os`, `device`, `cpu`
- **GeoData**: `ip` plus the objects above
- **IpGeoResponse**: `success`, `data`, `message`
- **BulkData**: `responseArray`

Wire keys such as `postal_Code` and `flag_Icon` are mapped onto these members.

## Troubleshooting

- Empty key → `APIResponseError`. Key: [ipwho.org](https://www.ipwho.org).
- HTTP 403: SDK sends `ipwho-ruby-sdk/2.0.0`.
- HTTP 429 / 404: `RateLimitError` / `InvalidIPError`.
- Nil nested structs on some IPs.

## Testing

```bash
bundle install
bundle exec ruby -Ilib test/client_test.rb
```

These tests need no API key: they run against a local stand-in server. For a live check, which uses lookups from your quota:

```bash
IPWHO_API_KEY=your_key ruby test_ipwho.rb
```

## Upgrading from 1.x

- Update custom gateways to accept or forward the Bearer header. Remove query-string keys from gateway URLs. If a gateway relied on 1.x dropping a path prefix, use the gateway's root URL.
- Continue iterating over `bulk.data.responseArray`. The container is now `IpwhoApi::BulkData`. Code that requires an `OpenStruct` can adapt the array in the application. Dynamic gateway fields on the old container are unavailable.
- Add Faraday to your application's Gemfile if your code uses it. The SDK uses `Net::HTTP` and Ruby's proxy environment handling.

See [CHANGELOG.md](CHANGELOG.md) for the release history.

## License

MIT License — see [LICENSE](LICENSE).

## Support

- Documentation: [ipwho.org/docs](https://www.ipwho.org/docs)
- Contact: [ipwho.org/contact](https://www.ipwho.org/contact)
- GitHub Issues: [lavrox/SDK-IPWho-IP-Geolocation-Ruby](https://github.com/lavrox/SDK-IPWho-IP-Geolocation-Ruby/issues)
- Website: [ipwho.org](https://www.ipwho.org)

---

[IPWho](https://www.ipwho.org) — a [Lavrox](https://lavrox.com) network API.

[Lavrox](https://lavrox.com) — Independent API infrastructure. Lower latency, lower cost.
