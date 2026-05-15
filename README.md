# Arc Testnet — RPC Compliance & Observability Report

Findings from a read-only probe of Arc Testnet (Chain ID `5042002`, Circle's stablecoin-native L1) on **2026-05-15**.

Three public RPC providers were compared against the Ethereum JSON-RPC spec:

| Provider | Endpoint | Client |
|---|---|---|
| Circle (official) | `https://rpc.testnet.arc.network` | `reth/v1.11.3` |
| dRPC | `https://arc-testnet.drpc.org` | `Geth/v10.0.0/drpc` |
| Thirdweb | `https://5042002.rpc.thirdweb.com` | `thirdweb/1.0` |

The probe is read-only (no transactions submitted, no destructive operations). Reproducible via [`repro/probe.sh`](repro/probe.sh); captured output at [`repro/2026-05-15-run.log`](repro/2026-05-15-run.log).

## Summary

| # | Finding | Severity | Affects |
|---|---|---|---|
| [01](findings/01-eth-mining-unimplemented.md) | `eth_mining` returns non-standard error instead of `false` | Low | Circle official RPC |
| [02](findings/02-eth-coinbase-unimplemented.md) | `eth_coinbase` returns non-standard error instead of zero address | Low | Circle official RPC |
| [03](findings/03-eth-subscribe-internal-error.md) | `eth_subscribe` returns `"Internal error"` instead of `-32601` over HTTP | Low-Medium | Circle official RPC |
| [04](findings/04-canonical-rpc-block-tip-lag.md) | Canonical RPC trails Thirdweb's view of the head | Observation | Circle official RPC |
| [05](findings/05-txpool-methods-disabled.md) | `txpool_status` / `txpool_content` disabled on testnet | Feature request | Circle official RPC |
| [06](findings/06-cross-provider-client-diversity.md) | DRPC runs Geth-compatible client; Circle runs reth | Observation | Ecosystem-wide |

## Common root cause for findings 01–03

All three are the same shape: Circle's reth-based public node returns a non-spec error response for a standard JSON-RPC method. The method is either intercepted by an edge proxy or disabled in the node config. **Proof of fixability**: dRPC, mirroring the same chain, returns the spec-correct response for all three.

These are not security issues. They are integration-friction bugs: web3 client libraries (ethers, viem, web3.py) probe these methods during init or feature detection, and a non-standard error response can't be differentiated from a real failure.

## Each finding contains a "Solution" section

Every finding file has two parts under **Solution**:

- **Server-side** — what Circle (or the affected provider) should change. Includes concrete nginx/Lua snippets, reth configuration flags, and links to upstream references where relevant.
- **Client-side** — what a developer using Arc Testnet *today* can do as a workaround until Circle ships a fix. Includes copy-pasteable code for ethers v6, viem, and web3.py.

This way the report is useful both for Circle's infra team and for any dApp team that wants to keep shipping while they wait for a fix.

## Scope and ethics

- Only read-only JSON-RPC methods were called.
- No fuzzing, no malformed bursts, no concurrent flooding.
- All public endpoints; no authentication bypass attempted.
- Total request volume: ~90 requests across all three providers (~30 each).

## Where to report

For Circle's official RPC issues (findings 01–05):
- Developer portal: <https://developers.circle.com>
- Community / Discord (linked from the developer portal)

For DRPC issues (none here; finding 06 is an observation, not a bug):
- <https://drpc.org>

## Methodology

See [`METHODOLOGY.md`](METHODOLOGY.md).
