# 04 — Canonical RPC trails Thirdweb's view of the head

| | |
|---|---|
| **Severity** | Observation |
| **Type** | Latency / freshness |
| **Endpoint** | `https://rpc.testnet.arc.network` (Circle official) |
| **Status** | Observed 2026-05-15 |

## Summary

In every snapshot taken during the probe run, Circle's canonical RPC reports a block number equal to or behind Thirdweb's view of the head — never ahead. This suggests a caching layer or geographically-distant edge in front of the canonical endpoint.

## Observation

Sample triple-call (within ~50 ms of each other):

```
circle     0x286e652  (42395218)
drpc       0x286e652  (42395218)
thirdweb   0x286e653  (42395219)
```

Another snapshot a minute later (from `repro/2026-05-15-run.log`, batch test):
```
circle     0x286e6b0  (42395440)
drpc       0x286e6b0  (42395440)
thirdweb   0x286e6b1  (42395441)
```

The pattern is consistent: Circle's canonical endpoint matches dRPC closely but Thirdweb is reliably ahead by 1 block. dRPC's edge is comparable to Circle's despite being a third-party mirror.

## Why this isn't necessarily a bug

- Block-tip freshness across providers is naturally noisy due to propagation, edge caching, and load-balancing.
- 1-block lag at ~2-second block times is small.

## Why it's still worth flagging

- The *canonical* endpoint being behind a third-party mirror is unusual. Developers default to `rpc.testnet.arc.network` because it's labeled official; if their tx-confirmation polling is slower against that endpoint than against Thirdweb's mirror, that's a discoverability issue.
- It suggests Circle's edge has a non-trivial cache TTL (or geographic distance from the sequencer) that could be tuned.

## Solution

### Validate the signal first

Before treating this as actionable, collect more data. A 5-call run isn't enough. Run continuously for 24 hours, sample every second, log per-provider block numbers:

```bash
# Save as scripts/tip-lag.sh
while true; do
  ts=$(date -u +%FT%TZ)
  for entry in \
    "https://rpc.testnet.arc.network|circle" \
    "https://arc-testnet.drpc.org|drpc" \
    "https://5042002.rpc.thirdweb.com|thirdweb" ; do
    url="${entry%|*}"; name="${entry#*|}"
    block=$(curl -s -m 3 -X POST -H "Content-Type: application/json" \
      --data '{"jsonrpc":"2.0","method":"eth_blockNumber","params":[],"id":1}' \
      "$url" | jq -r '.result // "err"')
    echo "$ts,$name,$block"
  done
  sleep 1
done > tip-lag.csv
```

Then group and check the distribution of `(thirdweb.block - circle.block)`. If the mean is consistently > 0, Circle has a measurable lag.

### Server-side (Circle) — if the lag is real

Most likely cause is edge caching. Cache headers for `eth_blockNumber`:

```nginx
location /rpc {
    proxy_pass http://reth_upstream;
    proxy_cache off;
    proxy_no_cache 1;
    proxy_cache_bypass 1;
}
```

Or if a CDN is involved, set `Cache-Control: no-cache, no-store` on RPC responses. The tip queries are tiny — there's no caching benefit.

A geographic move (placing the public endpoint closer to the sequencer region) may also help, but that's a deployment-level change, not a config tweak.

### Client-side (workaround for developers)

This is what ArcSpeed itself does — and what every serious dApp should do: **don't trust a single provider's view of the head**. Query multiple providers, take the max:

```ts
async function freshestBlockNumber(rpcs: string[]): Promise<number> {
  const results = await Promise.allSettled(
    rpcs.map(async (rpc) => {
      const res = await fetch(rpc, {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ jsonrpc: "2.0", id: 1, method: "eth_blockNumber", params: [] }),
      });
      const { result } = await res.json();
      return parseInt(result, 16);
    }),
  );
  const nums = results
    .filter((r): r is PromiseFulfilledResult<number> => r.status === "fulfilled")
    .map((r) => r.value);
  if (nums.length === 0) throw new Error("no provider responded");
  return Math.max(...nums);
}
```

The ArcSpeed engine ([packages/rpc-engine](../../arcspeed/packages/rpc-engine/src/engine.ts)) already does the cross-provider benchmark; the latency display reflects each provider's freshness implicitly.
