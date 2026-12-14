#!/usr/bin/env bash
# Fetch every source component of the artifact at the exact commit used for the paper.
#
#   ./fetch.sh            sources for the experiments (Coyote, guest Linux, QEMU, ns-3 simulator)
#   ./fetch.sh --hw       also Coyote's network-stack submodule (only needed to rebuild bitstreams)
#
# Each component is fetched shallowly (one commit) into src/<name>. Re-running is safe: a component
# already at its pinned commit is left alone. To fetch from a mirror, set JIGSAW_URL_<NAME>
# (e.g. JIGSAW_URL_COYOTE=/path/to/Coyote).
set -euo pipefail
cd "$(dirname "$0")"

#      name            url                                                               commit
COMPONENTS="
Coyote          https://github.com/harshanavkis/Coyote.git                          9533c0874ef24ec6d527d67b4dd3060b94e54e8d
spdm-linux      https://github.com/harshanavkis/spdm-linux.git                      63c92832d3707a9ab971268d3095003815684353
qemu            https://github.com/harshanavkis/jigsaw-nsdi27-qemu.git               9b855bf9251a7744671c6964de543dd610136317
jigsaw-ns3-sim  https://github.com/harshanavkis/High-Precision-Congestion-Control.git b12fdb8388e9e2fb5125d01a63294f248514b4bc
"
# Coyote's network stack (hw/services/network), as pinned by the Coyote commit above
NETWORK_URL=https://github.com/fpgasystems/fpga-network-stack.git
NETWORK_COMMIT=9eda6ce9a55c0761ee9e66d1eba38ad5c9474aa9

fetch() {   # fetch <dir> <url> <commit>
    local dir=$1 url=$2 commit=$3
    if [ -d "$dir/.git" ] && [ "$(git -C "$dir" rev-parse HEAD 2>/dev/null)" = "$commit" ]; then
        echo "  $dir: at ${commit:0:12}"
        return
    fi
    echo "  $dir: fetching ${commit:0:12} from $url"
    mkdir -p "$dir"
    git -C "$dir" init -q
    git -C "$dir" remote remove origin 2>/dev/null || true
    git -C "$dir" remote add origin "$url"
    # large shallow fetches (the guest kernel) sometimes get an HTTP/2 stream reset from GitHub:
    # retry, the later attempts over HTTP/1.1
    local try ok=0
    for try in 1 2 3; do
        if [ $try = 1 ]; then git -C "$dir" -c protocol.version=2 fetch -q --depth 1 origin "$commit" && { ok=1; break; }
        else git -C "$dir" -c protocol.version=2 -c http.version=HTTP/1.1 fetch -q --depth 1 origin "$commit" && { ok=1; break; }; fi
        echo "  $dir: fetch attempt $try failed, retrying"; sleep 5
    done
    [ $ok = 1 ] || { echo "fetch.sh: could not fetch $dir"; exit 1; }
    git -C "$dir" -c advice.detachedHead=false checkout -q FETCH_HEAD
    [ "$(git -C "$dir" rev-parse HEAD)" = "$commit" ] || { echo "fetch.sh: $dir is not at $commit"; exit 1; }
}

echo "fetching sources into src/"
echo "$COMPONENTS" | while read -r name url commit; do
    [ -n "$name" ] || continue
    var=JIGSAW_URL_$(echo "$name" | tr 'a-z-' 'A-Z_')
    fetch "src/$name" "${!var:-$url}" "$commit"
done
if [ "${1:-}" = --hw ]; then
    fetch src/Coyote/hw/services/network "${JIGSAW_URL_NETWORK:-$NETWORK_URL}" "$NETWORK_COMMIT"
fi
echo "done"
