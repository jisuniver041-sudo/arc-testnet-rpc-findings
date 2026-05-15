# 01 — `eth_mining` returns non-standard error instead of `false`

| | |
|---|---|
| **Severity** | Low |
| **Type** | JSON-RPC spec compliance |
| **Endpoint** | `https://rpc.testnet.arc.network` (Circle official) |
| **Status** | Reproducible 2026-05-15 |

## Summary

The Arc Testnet canonical RPC endpoint returns an `"unimplemented"` error for `eth_mining`. Per the Ethereum JSON-RPC spec, this method should return `false` on any non-PoW chain (which includes all post-merge networks). Returning an error breaks client libraries that probe this method during initialization.

## Reproduction

```bash
curl -s -X POST -H "Content-Type: application/json" \
  --data '{"jsonrpc":"2.0","method":"eth_mining","params":[],"id":1}' \
  https://rpc.testnet.arc.network
```

### Actual response (Circle official, reth)

```json
{"jsonrpc":"2.0","id":1,"error":{"code":-32601,"message":"unimplemented"}}
```

### Expected response

```json
{"jsonrpc":"2.0","id":1,"result":false}
```

### dRPC response (same chain, Geth-compatible client) — for comparison

```json
{"jsonrpc":"2.0","id":1,"result":false}
```

## Spec reference

- [Ethereum JSON-RPC — eth_mining](https://ethereum.org/en/developers/docs/apis/json-rpc/#eth_mining): *"Returns whether the client is actively mining new blocks."* Return type is `Boolean`, not an error.

## Impact

- Client libraries (ethers.js, viem, web3.py, ethers-rs) probe `eth_mining` during provider feature-detection or status checks. They expect a boolean and will throw or fall through to error paths when they receive `code: -32601` / `"unimplemented"`.
- Affects portability of dApp code: same source compiled against ethers.js works on dRPC's mirror but throws on Circle's canonical endpoint.
- Returning the JSON-RPC code `-32601` (Method not found) with message `"unimplemented"` is partially conformant — the code is correct — but the spec for *this method* is to return `false`, not to raise an error at all.

## Solution

### Server-side (Circle)

The smallest change is an edge-proxy rewrite. If the public endpoint sits behind nginx, Cloudflare Workers, or a similar L7 proxy, intercept requests where the body's `method` is `eth_mining` and return a canned response without forwarding to reth.

Example **nginx + Lua** snippet (OpenResty):

```nginx
location /rpc {
    access_by_lua_block {
        ngx.req.read_body()
        local body = ngx.req.get_body_data()
        if body and body:find('"method"%s*:%s*"eth_mining"') then
            ngx.header.content_type = "application/json"
            local id = body:match('"id"%s*:%s*(%d+)') or "1"
            ngx.say(string.format('{"jsonrpc":"2.0","id":%s,"result":false}', id))
            ngx.exit(200)
        end
    }
    proxy_pass http://reth_upstream;
}
```

Alternative (slightly more work, more correct): patch reth's RPC method handler to return `Ok(false)` for `eth_mining` on post-merge chains. The relevant trait is `EthApi` in `reth-rpc-eth-api`. PRs in this area have already been accepted upstream — see [paradigmxyz/reth #11487](https://github.com/paradigmxyz/reth/pull/11487) as a reference for similar small-method fixes.

### Client-side (workaround for developers using Circle's RPC today)

If you can't wait for the fix, wrap the provider to short-circuit the call.

**ethers v6:**

```ts
import { JsonRpcProvider } from "ethers";

class ArcSafeProvider extends JsonRpcProvider {
  async send(method: string, params: Array<any>): Promise<any> {
    if (method === "eth_mining")  return false;
    if (method === "eth_coinbase") return "0x0000000000000000000000000000000000000000";
    return super.send(method, params);
  }
}

const provider = new ArcSafeProvider("https://rpc.testnet.arc.network");
```

**viem:**

```ts
import { createPublicClient, http, custom } from "viem";

const transport = custom({
  async request({ method, params }) {
    if (method === "eth_mining")  return false;
    if (method === "eth_coinbase") return "0x0000000000000000000000000000000000000000";
    return fetch("https://rpc.testnet.arc.network", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ jsonrpc: "2.0", id: 1, method, params }),
    }).then((r) => r.json()).then((r) => r.result);
  },
});

const client = createPublicClient({ transport });
```

**Or, simplest workaround**: use dRPC's mirror (`https://arc-testnet.drpc.org`) for read paths that probe these methods — it already returns spec-compliant responses. Reserve Circle's canonical endpoint for transaction submission.
