# Methodology

## Goal

Identify spec-compliance bugs and behavioral inconsistencies in Arc Testnet's RPC layer by comparing the official endpoint to two independent public providers, against the Ethereum JSON-RPC specification.

## Scope

- **Network**: Arc Testnet, Chain ID `5042002` (`0x4cef52`), Circle's stablecoin-native L1.
- **Targets**: three public HTTPS RPC endpoints (see [README.md](README.md)).
- **Methods exercised**: read-only standard methods only (`eth_*`, `net_*`, `web3_*`, plus optional `debug_*` and `trace_*`). No `eth_sendRawTransaction`, no `personal_*`.
- **Date of run**: 2026-05-15.

## Approach

1. **Parity probes** — Call the same method against all three endpoints, compare results. Expected: identical for chain-level state (chain ID, genesis hash), eventually-consistent for tip state (block number).
2. **Method coverage** — Enumerate ~25 standard methods, record per-endpoint support / error response.
3. **Error-format compliance** — Send a bogus method name; verify each endpoint returns spec-compliant JSON-RPC 2.0 error (`code: -32601`, `jsonrpc: "2.0"`, `id` echoed).
4. **Genesis hash check** — Confirm all three providers see the same chain (same block-0 hash).
5. **Batch JSON-RPC** — Send a 2-call batch; verify each provider honors batching.
6. **CORS preflight** — `OPTIONS` request from an arbitrary origin; record headers (relevant for browser dApps).

## Tools

- `curl` for HTTP transport.
- `jq` for response parsing.
- A single Bash script ([repro/probe.sh](repro/probe.sh)) runs all probes sequentially.

## Spec references used

- [Ethereum JSON-RPC API spec](https://ethereum.org/en/developers/docs/apis/json-rpc/)
- [JSON-RPC 2.0 specification](https://www.jsonrpc.org/specification) — for error codes.
- [EIP-1474: Remote Procedure Call Specification](https://eips.ethereum.org/EIPS/eip-1474) — for canonical error code list.

## Ethical considerations

- Read-only probing of a public testnet that explicitly invites developer testing.
- Total request volume kept small (~90 requests across all providers in a single run).
- No fuzzing, no rate amplification, no attempts to bypass authentication or rate limiting.
- All endpoints used are publicly advertised on Circle's developer portal, ChainList, and provider home pages.

## Reproducing

```bash
bash repro/probe.sh > repro/$(date +%Y-%m-%d)-run.log 2>&1
```

The script depends only on `curl` and `jq`.
