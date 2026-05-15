# 06 — Cross-provider client diversity (observation, not a bug)

| | |
|---|---|
| **Severity** | Observation / ecosystem signal |
| **Type** | Client diversity |
| **Endpoints** | All three probed providers |
| **Status** | Confirmed 2026-05-15 |

## Summary

Arc Testnet is being served by at least two different client implementations:

| Provider | `web3_clientVersion` response |
|---|---|
| Circle official | `reth/v1.11.3-2b7bd5e/x86_64-unknown-linux-gnu` |
| dRPC | `Geth/v10.0.0/drpc` |
| Thirdweb | `thirdweb/1.0` (proxy banner; underlying client unclear) |

Two distinct client implementations (reth and Geth) producing the same canonical state for the same chain is generally a **healthy signal** for a network — it means there is execution-layer diversity. But it also means apps that depend on subtle off-spec behaviors will not behave identically across providers.

## Why this is in the report

The three spec-compliance bugs (findings 01–03) all manifest on the reth-based canonical endpoint but not on the Geth-based dRPC mirror. This is consistent with two possibilities:

1. reth (or Circle's specific reth deployment) has gaps in its standard-method coverage that Geth fills in by default.
2. dRPC is post-processing responses to normalize them.

Either way, **developers should not anchor their dApp's behavior to whichever endpoint they happened to develop against**. Test against at least one provider running the canonical client (reth on Arc) AND one running a non-canonical client.

## Implications for `eth_protocolVersion`

A small artifact of the same divergence:

```
circle     "0x5"  (5)
drpc       "0x3f" (63)
thirdweb   "0x5"  (5)
```

`eth_protocolVersion` is deprecated in modern Ethereum specs, but the discrepancy is a useful canary: dRPC's Geth returns the historical Geth constant `63`, while Circle's reth returns `5`. Same chain, different reported protocol version. Tools that parse this for anything load-bearing will misbehave on one provider or the other.

## Solution

### Server-side (Circle / providers)

Nothing to fix — client diversity is the healthy state for any chain. The only meaningful action is for Circle to maintain a single source of truth for *spec expectations* (a docs page listing which methods Arc supports and what their canonical responses are) so 3rd-party providers can normalize correctly. Today this list lives inside reth's implementation and has to be reverse-engineered.

A "supported methods" reference page on <https://developers.circle.com> would resolve this. Format something like:

```
| Method               | Supported | Notes                              |
|----------------------|-----------|------------------------------------|
| eth_blockNumber      | yes       |                                    |
| eth_mining           | yes       | always returns false (post-merge)  |
| eth_coinbase         | yes       | returns sequencer fee-recipient    |
| eth_subscribe        | wss only  | not available on HTTPS endpoint    |
| txpool_content       | no        | disabled on public endpoint        |
| debug_traceCall      | yes       | requires tracer parameter          |
| trace_block          | yes       |                                    |
```

### Client-side (workaround for developers)

You're going to deal with multi-client variance whether you like it or not. Defensive coding:

1. **Don't anchor production behavior to one provider's response shape.** If your code relies on `web3_clientVersion` returning something specific, you're going to break.

2. **Test against at least two providers in CI.** A minimal CI matrix:

   ```yaml
   strategy:
     matrix:
       rpc:
         - https://rpc.testnet.arc.network    # reth (canonical)
         - https://arc-testnet.drpc.org       # Geth-compatible (3rd party)
   env:
     ARC_RPC_URL: ${{ matrix.rpc }}
   ```

   If your tests pass against both, you have decent portability assurance.

3. **For `eth_protocolVersion` and similar deprecated/non-uniform methods**: stop reading them. They are deprecated. If a library you depend on reads them, file an issue with the library.

4. **Use multi-provider routing in production.** ArcSpeed's [rpc-engine](../../arcspeed/packages/rpc-engine/src/engine.ts) is one example: pick the fastest healthy provider per call, fail over on errors. That gives you both latency wins *and* implicit protection against any single provider going off-spec.
