# Changelog

## [2.0.0] - Unreleased

- Changed authentication to `Authorization: Bearer`. Upgrade custom gateways to accept or forward the header and remove `apiKey` from gateway URLs.
- Replaced Faraday with `Net::HTTP` and removed the Faraday dependency. Applications using Faraday directly should declare it in their Gemfile.
- Replaced bulk `OpenStruct` data with `IpwhoApi::BulkData`. Continue reading `data.responseArray` and use that documented field in place of dynamic fields.
- Fixed flat and legacy nested response parsing, partial bulk failures, and gateway path and routing queries. Bulk results keep the server's order and duplicate entries.
- Exposed wire error codes through `row.error` and `exception.error` when present. Malformed JSON and response shapes raise `APIResponseError`. Request diagnostics redact the API key.

## [1.0.0] - 2026-08-15

- `IpwhoApi::Client` with `lookup`, `me`, and `bulk` for [api.ipwho.org](https://api.ipwho.org)
- Full typed Struct models for geo, timezone, flag, currency, connection, security, and user-agent
