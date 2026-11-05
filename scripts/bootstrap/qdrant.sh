#!/bin/sh
set -eu

case "$QDRANT_VECTOR_SIZE" in ''|*[!0-9]*|0) echo 'QDRANT_VECTOR_SIZE must be positive' >&2; exit 2;; esac
case "$QDRANT_DISTANCE" in Cosine|Euclid|Dot|Manhattan) ;; *) echo 'QDRANT_DISTANCE is invalid' >&2; exit 2;; esac
case "${BIND_ADDRESS:-127.0.0.1}" in
  0.0.0.0|::) base='http://127.0.0.1:6333';;
  *) base="http://${BIND_ADDRESS:-127.0.0.1}:6333";;
esac
response_file=$(mktemp "${TMPDIR:-/tmp}/qdrant-collection.XXXXXX")
trap 'rm -f "$response_file"' EXIT

collection_matches_config() {
  collection="$1"
  actual=
  actual=$(ruby -rjson -e '
    data = JSON.parse(STDIN.read)
    vectors = data.dig("result", "config", "params", "vectors")
    abort "named vectors are not supported by this local bootstrap" unless vectors.is_a?(Hash) && vectors["size"] && vectors["distance"]
    puts "#{vectors["size"]}|#{vectors["distance"]}"
  ' <"$response_file") || {
    echo "$collection has an unreadable vector configuration" >&2
    return 1
  }
  expected="${QDRANT_VECTOR_SIZE}|${QDRANT_DISTANCE}"
  if [ "$actual" != "$expected" ]; then
    echo "$collection has vectors ${actual}, expected ${QDRANT_VECTOR_SIZE}|${QDRANT_DISTANCE}; migrate or run make reset SERVICE=qdrant CONFIRM=1" >&2
    return 1
  fi
}

for collection in demo test; do
  status=$(curl -sS -o "$response_file" -w '%{http_code}' -H "api-key: $QDRANT_API_KEY" "$base/collections/$collection" || true)
  case "$status" in
    200)
      ruby -rjson -e 'data = JSON.parse(STDIN.read); abort unless data.dig("result", "status") == "green"' <"$response_file" || { echo "$collection is not green" >&2; exit 1; }
      collection_matches_config "$collection";;
    404)
      curl -fsS -H "api-key: $QDRANT_API_KEY" -H 'Content-Type: application/json' \
        -X PUT -d "{\"vectors\":{\"size\":$QDRANT_VECTOR_SIZE,\"distance\":\"$QDRANT_DISTANCE\"}}" \
        "$base/collections/$collection" >/dev/null;;
    *)
      echo "$collection lookup failed with HTTP status $status" >&2
      exit 1;;
  esac
done
echo 'qdrant bootstrap complete'
