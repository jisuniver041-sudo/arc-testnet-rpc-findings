#!/usr/bin/env bash
# Arc Testnet observational probe — read-only, looks for cross-provider
# inconsistencies, missing methods, and protocol-compliance issues.
# Run: bash scripts/arc-bugs.sh

set -u

RPCS=(
  "https://rpc.testnet.arc.network|circle"
  "https://arc-testnet.drpc.org|drpc"
  "https://5042002.rpc.thirdweb.com|thirdweb"
)

CHAIN_ID_EXPECTED="0x4cef52"   # 5042002

call() {
  # call <url> <method> <params-json>
  local url="$1"; local method="$2"; local params="${3:-[]}"
  curl -s -m 8 -X POST -H "Content-Type: application/json" \
    --data "{\"jsonrpc\":\"2.0\",\"method\":\"$method\",\"params\":$params,\"id\":1}" \
    "$url"
}

header() { printf "\n========== %s ==========\n" "$1"; }
row()    { printf "  %-10s %s\n" "$1" "$2"; }

# -----------------------------------------------------------------
header "1. chain id parity"
# -----------------------------------------------------------------
for entry in "${RPCS[@]}"; do
  url="${entry%|*}"; name="${entry#*|}"
  r=$(call "$url" eth_chainId | jq -r '.result // .error.message // "no result"')
  flag=""
  [ "$r" != "$CHAIN_ID_EXPECTED" ] && flag="  <- MISMATCH (expected $CHAIN_ID_EXPECTED)"
  row "$name" "$r$flag"
done

# -----------------------------------------------------------------
header "2. block-number divergence"
# -----------------------------------------------------------------
declare -a BLOCKS
i=0
for entry in "${RPCS[@]}"; do
  url="${entry%|*}"; name="${entry#*|}"
  r=$(call "$url" eth_blockNumber | jq -r '.result // "err"')
  BLOCKS[$i]="$r"; i=$((i+1))
  if [ "$r" != "err" ]; then
    dec=$((r))
  else
    dec="error"
  fi
  row "$name" "$r ($dec)"
done

# -----------------------------------------------------------------
header "3. Ethereum JSON-RPC method coverage"
# -----------------------------------------------------------------
METHODS=(
  "web3_clientVersion|[]"
  "net_version|[]"
  "net_listening|[]"
  "net_peerCount|[]"
  "eth_protocolVersion|[]"
  "eth_syncing|[]"
  "eth_mining|[]"
  "eth_hashrate|[]"
  "eth_coinbase|[]"
  "eth_accounts|[]"
  "eth_gasPrice|[]"
  "eth_maxPriorityFeePerGas|[]"
  "eth_feeHistory|[\"0x5\",\"latest\",[25,50,75]]"
  "eth_blobBaseFee|[]"
  "eth_getBlockByNumber|[\"latest\",false]"
  "eth_getBlockByNumber|[\"earliest\",false]"
  "eth_getBlockByNumber|[\"pending\",false]"
  "eth_getBlockByNumber|[\"finalized\",false]"
  "eth_getBlockByNumber|[\"safe\",false]"
  "eth_getTransactionCount|[\"0x0000000000000000000000000000000000000000\",\"latest\"]"
  "eth_getBalance|[\"0x0000000000000000000000000000000000000000\",\"latest\"]"
  "eth_getCode|[\"0x0000000000000000000000000000000000000000\",\"latest\"]"
  "eth_getStorageAt|[\"0x0000000000000000000000000000000000000000\",\"0x0\",\"latest\"]"
  "txpool_status|[]"
  "txpool_content|[]"
  "debug_traceBlockByNumber|[\"latest\",{}]"
  "trace_block|[\"latest\"]"
  "eth_subscribe|[\"newHeads\"]"
)

for entry in "${RPCS[@]}"; do
  url="${entry%|*}"; name="${entry#*|}"
  printf "\n  -- %s --\n" "$name"
  for m in "${METHODS[@]}"; do
    method="${m%|*}"; params="${m#*|}"
    raw=$(call "$url" "$method" "$params")
    err=$(echo "$raw" | jq -r '.error.message // empty')
    if [ -n "$err" ]; then
      printf "    %-40s ERR: %s\n" "$method" "$err"
    else
      v=$(echo "$raw" | jq -c '.result' 2>/dev/null | head -c 80)
      printf "    %-40s OK  %s\n" "$method" "$v"
    fi
  done
done

# -----------------------------------------------------------------
header "4. error-format compliance (bogus method)"
# -----------------------------------------------------------------
for entry in "${RPCS[@]}"; do
  url="${entry%|*}"; name="${entry#*|}"
  r=$(call "$url" nonexistent_method "[]")
  code=$(echo "$r" | jq -r '.error.code // "missing"')
  msg=$(echo "$r" | jq -r '.error.message // "missing"' | head -c 60)
  jrpc=$(echo "$r" | jq -r '.jsonrpc // "missing"')
  row "$name" "code=$code  jsonrpc=$jrpc  msg=\"$msg\""
done

# -----------------------------------------------------------------
header "5. gas price + native fee model"
# -----------------------------------------------------------------
for entry in "${RPCS[@]}"; do
  url="${entry%|*}"; name="${entry#*|}"
  gp=$(call "$url" eth_gasPrice | jq -r '.result // .error.message')
  tip=$(call "$url" eth_maxPriorityFeePerGas | jq -r '.result // .error.message')
  block=$(call "$url" eth_getBlockByNumber '["latest",false]' | jq -r '.result.baseFeePerGas // "none"')
  row "$name" "gasPrice=$gp  tip=$tip  baseFee=$block"
done

# -----------------------------------------------------------------
header "6. genesis block parity"
# -----------------------------------------------------------------
declare -a HASHES
i=0
for entry in "${RPCS[@]}"; do
  url="${entry%|*}"; name="${entry#*|}"
  h=$(call "$url" eth_getBlockByNumber '["0x0",false]' | jq -r '.result.hash // "err"')
  HASHES[$i]="$h"; i=$((i+1))
  row "$name" "genesis hash=$h"
done
if [ "${HASHES[0]}" != "${HASHES[1]}" ] || [ "${HASHES[1]}" != "${HASHES[2]}" ]; then
  echo "  WARN: genesis hashes diverge -> the providers are not on the same chain state"
fi

# -----------------------------------------------------------------
header "7. JSON-RPC batch support"
# -----------------------------------------------------------------
batch='[{"jsonrpc":"2.0","id":1,"method":"eth_blockNumber","params":[]},{"jsonrpc":"2.0","id":2,"method":"eth_chainId","params":[]}]'
for entry in "${RPCS[@]}"; do
  url="${entry%|*}"; name="${entry#*|}"
  r=$(curl -s -m 8 -X POST -H "Content-Type: application/json" --data "$batch" "$url" | head -c 200)
  row "$name" "$r"
done

# -----------------------------------------------------------------
header "8. CORS preflight (browser access)"
# -----------------------------------------------------------------
for entry in "${RPCS[@]}"; do
  url="${entry%|*}"; name="${entry#*|}"
  r=$(curl -s -m 5 -I -X OPTIONS \
    -H "Origin: https://example.com" \
    -H "Access-Control-Request-Method: POST" \
    -H "Access-Control-Request-Headers: Content-Type" \
    "$url" | grep -i 'access-control\|HTTP/' | tr -d '\r' | paste -sd '; ' -)
  row "$name" "$r"
done

echo
echo "done."
