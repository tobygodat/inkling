#!/bin/bash
# Fetch or reuse the pinned ONNX Runtime static library (same build ort-sys 2.0.0-rc.15 links).
set -euo pipefail
cd "$(dirname "$0")"

case "${1:-mac}" in
  mac)
    triple=aarch64-apple-darwin
    archive_sha=4033efca0e6c1606bd2ec3870d4cb19d0dba0ad0160dbfb616e66cae969ed68c
    lib_sha=8a9d7b9ce57feaa0456df9b5c158c4c0ff948925edb58f523126a3bf27136641
    ;;
  sim)
    triple=aarch64-apple-ios-sim
    archive_sha=b16714ab5dd8e39e09677b14d4badcb90388e12d036349cd813f885cabfb8736
    lib_sha=4c5285c1cfc13ae8f79503ec01896647d30e97cfc6cbf142100b4b63226a9044
    ;;
  device)
    triple=aarch64-apple-ios
    archive_sha=fa5242714c3d26d06ba8f2b92a4d75943dd580f8c78a1f0252498155a1630d31
    lib_sha=9c9186089e161be3a464e84fa5b2b9eff76e610c40eee2fa83001972f0c0e80f
    ;;
  *)
    echo "usage: ort.sh mac|sim|device" >&2
    exit 2
    ;;
esac

target="${1:-mac}"
dest="$PWD/.ort/$target/libonnxruntime.a"
mkdir -p "$(dirname "$dest")"

sha_of() {
  if command -v shasum >/dev/null 2>&1; then
    shasum -a 256 "$1" | awk '{print $1}'
  else
    sha256sum "$1" | awk '{print $1}'
  fi
}

if [[ -f "$dest" && "$(sha_of "$dest")" == "$lib_sha" ]]; then
  exit 0
fi

# Reuse ort-sys's local cache when present and matching the pinned hash.
for cache_root in "${ORT_CACHE_DIR:-}" "$HOME/Library/Caches/ort.pyke.io" "$HOME/.cache/ort.pyke.io"; do
  [[ -n "$cache_root" ]] || continue
  cached="$cache_root/dfbin/$triple/$archive_sha/libonnxruntime.a"
  if [[ -f "$cached" && "$(sha_of "$cached")" == "$lib_sha" ]]; then
    cp -f "$cached" "$dest.tmp"
    mv -f "$dest.tmp" "$dest"
    exit 0
  fi
done

url="https://cdn.pyke.io/0/pyke:ort-rs/ms@1.31.0/${triple}+coreml.tar.lzma2"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
curl -fsSL --proto '=https' --tlsv1.2 "$url" -o "$tmp/ort.tar.lzma2"
got_archive=$(sha_of "$tmp/ort.tar.lzma2")
if [[ "$got_archive" != "$archive_sha" ]]; then
  echo "ONNX Runtime archive SHA-256 mismatch: expected $archive_sha, got $got_archive" >&2
  exit 1
fi

python3 - "$tmp/ort.tar.lzma2" "$tmp/libonnxruntime.a" <<'PY'
import io, lzma, sys, tarfile

src, dst = sys.argv[1], sys.argv[2]
decomp = lzma.LZMADecompressor(
    format=lzma.FORMAT_RAW,
    filters=[{"id": lzma.FILTER_LZMA2, "dict_size": 1 << 26}],
)
with open(src, "rb") as f:
    tar_bytes = decomp.decompress(f.read())
with tarfile.open(fileobj=io.BytesIO(tar_bytes), mode="r:") as tf:
    for m in tf.getmembers():
        if m.isfile() and m.name.endswith("libonnxruntime.a"):
            with tf.extractfile(m) as src_f, open(dst, "wb") as out_f:
                out_f.write(src_f.read())
            sys.exit(0)
sys.exit("libonnxruntime.a not found in archive")
PY

got_lib=$(sha_of "$tmp/libonnxruntime.a")
if [[ "$got_lib" != "$lib_sha" ]]; then
  echo "libonnxruntime.a SHA-256 mismatch: expected $lib_sha, got $got_lib" >&2
  exit 1
fi
mv -f "$tmp/libonnxruntime.a" "$dest"
