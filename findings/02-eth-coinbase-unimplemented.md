# 02 — `eth_coinbase` returns non-standard error instead of an address

| | |
|---|---|
| **Severity** | Low |
| **Type** | JSON-RPC spec compliance |
| **Endpoint** | `https://rpc.testnet.arc.network` (Circle official) |
| **Status** | Reproducible 2026-05-15 |

## Summary

The Arc Testnet canonical RPC endpoint returns `"unimplemented"` for `eth_coinbase`. Per the spec, this method should return an `address` (20-byte hex string). On a chain with no traditional miners, returning the zero address (`0x000…000`) or a system address is the conventional answer.

## Reproduction

```bash
curl -s -X POST -H "Content-Type: application/json" \
  --data '{"jsonrpc":"2.0","method":"eth_coinbase","params":[],"id":1}' \
  https://rpc.testnet.arc.network
```

### Actual response (Circle official, reth)

```json
{"jsonrpc":"2.0","id":1,"error":{"code":-32601,"message":"unimplemented"}}
```

### Expected response (zero address convention)

```json
{"jsonrpc":"2.0","id":1,"result":"0x0000000000000000000000000000000000000000"}
```

### dRPC response (same chain, Geth-compatible client) — for comparison

```json
{"jsonrpc":"2.0","id":1,"result":"0x0000000000000000000000000000000000000000"}
```

## Spec reference

- [Ethereum JSON-RPC — eth_coinbase](https://ethereum.org/en/developers/docs/apis/json-rpc/#eth_coinbase): *"Returns the client coinbase address."* Return type is `DATA, 20 Bytes`, not an error.

## Impact

- Same shape as finding 01: web3 libraries probe `eth_coinbase` during initialization, especially under signing flows that distinguish "remote signer" vs "local node has account" topologies.
- Behavior differs from dRPC's mirror, so dApp portability suffers across providers of the same chain.

## Solution

### Server-side (Circle)

Same shape as [finding 01](01-eth-mining-unimplemented.md). The minimal change is an edge-proxy rewrite that returns either the zero address or — preferably — the actual sequencer fee-recipient address. If Arc has a designated system fee-recipient address (a Circle-controlled treasury, the gas-receipts address, or similar), returning that is more informative than the zero address.

```nginx
location /rpc {
    access_by_lua_block {
        ngx.req.read_body()
        local body = ngx.req.get_body_data()
        if body and body:find('"method"%s*:%s*"eth_coinbase"') then
            ngx.header.content_type = "application/json"
            local id = body:match('"id"%s*:%s*(%d+)') or "1"
            -- replace with Arc's sequencer fee-recipient if it exists
            ngx.say(string.format(
                '{"jsonrpc":"2.0","id":%s,"result":"0x0000000000000000000000000000000000000000"}',
                id
            ))
            ngx.exit(200)
        end
    }
    proxy_pass http://reth_upstream;
}
```

Alternative: enable reth's default `eth_coinbase` handler (it returns a configurable address per `--miner-address` / config field).

### Client-side (workaround for developers)

See the `ArcSafeProvider` example in [finding 01](01-eth-mining-unimplemented.md#client-side-workaround-for-developers-using-circles-rpc-today) — the same middleware short-circuits `eth_coinbase` as well. If you only need this for one specific library:

**web3.py:**

```python
from web3 import Web3
from web3.middleware import construct_simple_cache_middleware

def arc_compat_middleware(make_request, w3):
    def middleware(method, params):
        if method == "eth_coinbase":
            return {"jsonrpc": "2.0", "id": 1,
                    "result": "0x0000000000000000000000000000000000000000"}
        return make_request(method, params)
    return middleware

w3 = Web3(Web3.HTTPProvider("https://rpc.testnet.arc.network"))
w3.middleware_onion.add(arc_compat_middleware)
```

**Or, simplest workaround**: stop calling `eth_coinbase` in your code. Modern dApps shouldn't need it at all — it's only meaningful on local-node setups. If a library you depend on calls it internally, file an issue with that library, not with Arc.
