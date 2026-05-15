# 03 — `eth_subscribe` returns `"Internal error"` instead of `-32601` over HTTP

| | |
|---|---|
| **Severity** | Low-Medium |
| **Type** | JSON-RPC spec compliance + client compatibility |
| **Endpoint** | `https://rpc.testnet.arc.network` (Circle official) |
| **Status** | Reproducible 2026-05-15 |

## Summary

When `eth_subscribe` is called over the HTTPS transport (where push subscriptions are not possible), Circle's canonical RPC returns a generic `"Internal error"` instead of the spec-compliant `-32601 Method not found`. Clients can't tell the difference between "method unavailable on this transport" and "node failure" — they have to guess.

This is the highest-impact of the three spec-compliance bugs because the generic error implies node instability, where the truth is just transport mismatch.

## Reproduction

```bash
curl -s -X POST -H "Content-Type: application/json" \
  --data '{"jsonrpc":"2.0","method":"eth_subscribe","params":["newHeads"],"id":1}' \
  https://rpc.testnet.arc.network
```

### Actual response (Circle official, reth)

```json
{"jsonrpc":"2.0","id":1,"error":{"code":-32603,"message":"Internal error"}}
```

(`-32603` is "Internal error" — a generic fallback.)

### Expected response (HTTP transport, subscription not supported)

```json
{"jsonrpc":"2.0","id":1,"error":{"code":-32601,"message":"Method not found"}}
```

### dRPC response (same chain) — for comparison

```json
{"jsonrpc":"2.0","id":1,"error":{"code":-32603,"message":"Temporary internal error. Please retry..."}}
```

Note that dRPC has the same issue here. Thirdweb returns `"Internal error"` similarly. **However**, Circle's canonical endpoint is the one developers anchor their tooling against, so the fix there has the largest impact.

## Spec reference

- [JSON-RPC 2.0 — error codes](https://www.jsonrpc.org/specification#error_object):
  - `-32601 Method not found` — "The method does not exist / is not available."
  - `-32603 Internal error` — "Internal JSON-RPC error." (Reserved as a *catch-all*, not for predictable conditions.)
- [EIP-1474 — error code table](https://eips.ethereum.org/EIPS/eip-1474#error-codes): Same distinction.

The correct code is `-32601` when a method is *predictably not available on the current transport*. Reserving `-32603` for unanticipated failures lets clients distinguish protocol mismatches from genuine node faults.

## Impact

- WebSocket-aware libraries (ethers.js with `WebSocketProvider`, viem with `webSocket()`) fall back to polling when HTTP-only RPCs reject `eth_subscribe`. Receiving `-32603 Internal error` causes some libraries to mark the provider as unhealthy and either retry, fail open, or escalate to a circuit-breaker — none of which is correct here.
- Observability tooling that tracks RPC error rates sees inflated "internal error" counts from a predictable transport behavior, hiding real internal errors in the noise.

## Solution

### Server-side (Circle) — two parts

**Part A — Fix the error code over HTTP (small change, high value):**

Map `eth_subscribe` and `eth_unsubscribe` requests on the HTTPS endpoint to return `-32601 Method not found` explicitly, instead of falling through to the `-32603 Internal error` default. This is a one-line conditional at the edge proxy:

```nginx
location /rpc {
    access_by_lua_block {
        ngx.req.read_body()
        local body = ngx.req.get_body_data()
        if body and (body:find('"method"%s*:%s*"eth_subscribe"')
                  or body:find('"method"%s*:%s*"eth_unsubscribe"')) then
            ngx.header.content_type = "application/json"
            local id = body:match('"id"%s*:%s*(%d+)') or "1"
            ngx.say(string.format(
                '{"jsonrpc":"2.0","id":%s,"error":{"code":-32601,"message":"Method not found"}}',
                id
            ))
            ngx.exit(200)
        end
    }
    proxy_pass http://reth_upstream;
}
```

**Part B — Publish a WebSocket endpoint (larger change, larger value):**

Expose a `wss://rpc.testnet.arc.network` (or `wss://ws.testnet.arc.network`) endpoint that supports subscriptions properly. reth has native WebSocket support — enable it with:

```bash
reth node \
  --ws \
  --ws.addr 0.0.0.0 \
  --ws.port 8546 \
  --ws.api eth,net,web3
```

Then route it through TLS termination (nginx, Cloudflare, Envoy — whatever sits in front of HTTPS already).

### Client-side (workaround for developers)

If you need push-style updates on Arc Testnet today, your options:

1. **Use polling instead of subscriptions** — ethers v6's `JsonRpcProvider` does this automatically when you call `provider.on("block", ...)`. It will poll `eth_blockNumber` every `pollingInterval` ms (default 4000). Set it lower for testnet:

   ```ts
   const provider = new JsonRpcProvider("https://rpc.testnet.arc.network");
   provider.pollingInterval = 1000;
   provider.on("block", (n) => console.log("new block", n));
   ```

2. **Detect HTTP-only providers and short-circuit** — wrap the provider so subscription calls return a clean error instead of pretending to fail:

   ```ts
   class ArcSafeProvider extends JsonRpcProvider {
     async send(method: string, params: any[]): Promise<any> {
       if (method === "eth_subscribe" || method === "eth_unsubscribe") {
         const err: any = new Error("Method not found");
         err.code = -32601;
         throw err;
       }
       return super.send(method, params);
     }
   }
   ```

3. **Use a 3rd-party WebSocket provider** — Alchemy and Quicknode both have Arc Testnet WebSocket support (API key required). Use them for subscriptions, use Circle's HTTPS for everything else.
