# 05 — `txpool_status` / `txpool_content` disabled on Circle's canonical RPC

| | |
|---|---|
| **Severity** | Feature request (not a bug) |
| **Type** | Developer ergonomics |
| **Endpoint** | `https://rpc.testnet.arc.network` (Circle official) |
| **Status** | Confirmed 2026-05-15 |

## Summary

Circle's canonical RPC rejects both `txpool_status` and `txpool_content` with `"this request method is not supported"`. dRPC exposes `txpool_content` on the same chain, returning real pending transactions.

For a *public testnet*, mempool read access is a high-value developer feature — it lets developers debug stuck transactions, observe nonce gaps, and validate fee estimation. Disabling it on mainnet for ops reasons is reasonable; disabling it on testnet hurts the developer experience without obvious benefit.

## Reproduction

```bash
curl -s -X POST -H "Content-Type: application/json" \
  --data '{"jsonrpc":"2.0","method":"txpool_status","params":[],"id":1}' \
  https://rpc.testnet.arc.network
```

### Circle official response

```json
{"jsonrpc":"2.0","id":1,"error":{"code":-32601,"message":"this request method is not supported"}}
```

### dRPC response for `txpool_content` — for comparison

```json
{"jsonrpc":"2.0","id":1,"result":{"pending":{"0x04f7b64c9f16489774c8952f3123c5ae778e44c4":{"4440":{"type":"0x0", ...}}}, "queued":{}}}
```

dRPC exposes a real pending transaction from address `0x04f7b64c…`.

## Why this matters on testnet

- **Debugging stuck transactions**: with `txpool_content`, developers can confirm whether their transaction made it to the mempool or was rejected at submission.
- **Nonce-gap detection**: agent-based wallets (which Arc is positioning for) frequently produce nonce gaps; mempool visibility is essential to spot them.
- **Fee-estimation testing**: developers can observe what tip levels are actually clearing on testnet without writing a separate block-watcher.

## Note on the error code

The JSON-RPC error code returned (`-32601`) is correct for an unavailable method. The implementation is technically spec-compliant. This is purely a feature request, not a bug.

## Solution

### Server-side (Circle)

reth supports `txpool_*` natively. To enable on testnet only, add the `txpool` namespace to the RPC `--api` list at startup:

```bash
reth node \
  --http \
  --http.addr 0.0.0.0 \
  --http.api eth,net,web3,txpool \
  ...
```

If the disable is enforced at the edge proxy (more likely), remove `txpool_*` from the proxy's method allowlist on the testnet endpoint only. Leave mainnet configuration unchanged.

If concerned about abuse (mempool scrapers, MEV bots warming up against testnet patterns), apply per-IP rate limits to the `txpool_*` methods rather than blocking entirely. Example with nginx:

```nginx
limit_req_zone $binary_remote_addr zone=txpool:10m rate=5r/s;

location /rpc {
    access_by_lua_block {
        ngx.req.read_body()
        local body = ngx.req.get_body_data()
        if body and body:find('"method"%s*:%s*"txpool_') then
            ngx.var.limit_zone = "txpool"
        end
    }
    limit_req zone=txpool burst=10 nodelay;
    proxy_pass http://reth_upstream;
}
```

### Client-side (workaround for developers)

While Circle's endpoint blocks these methods, use dRPC's mirror:

```ts
import { JsonRpcProvider } from "ethers";

// Use Circle for everything by default
const main = new JsonRpcProvider("https://rpc.testnet.arc.network");

// Use dRPC just for mempool reads
const mempool = new JsonRpcProvider("https://arc-testnet.drpc.org");

// Returns { pending: { [address]: { [nonce]: tx } }, queued: { ... } }
async function getMempoolContent() {
  return mempool.send("txpool_content", []);
}

// Quick "is my tx still pending?" check
async function isPending(hash: string): Promise<boolean> {
  const pool = await getMempoolContent();
  for (const txByNonce of Object.values<any>(pool.pending ?? {})) {
    for (const tx of Object.values<any>(txByNonce)) {
      if (tx.hash?.toLowerCase() === hash.toLowerCase()) return true;
    }
  }
  return false;
}
```

If you specifically need the *canonical* mempool (not dRPC's view), there is no workaround until Circle enables the method. Fall back to polling `eth_getTransactionReceipt` and treating "no receipt yet" as "still pending" — less precise, but transport-independent.
