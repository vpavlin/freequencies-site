#!/usr/bin/env bash
# Refresh this repo from what is already published on apps.vpavlin.xyz, keeping
# only Scala, Freequencies and the packages they need. Run it after a Scala or
# Freequencies release, commit, push; the site workflow rebuilds freequencies.vpavlin.xyz.
#
# Nothing large is stored here:
#   - basecamp/index.json lists the Scala chain from the apps catalog, with
#     each package's url still pointing at the catalog's GitHub release asset;
#   - fdroid/repo holds a signed F-Droid index for Scala only (same repo key
#     as apps.vpavlin.xyz), built locally with fdroid from $FREEQ_FDROID; the
#     site workflow copies the APKs it names from apps.vpavlin.xyz and checks
#     them against the index's sha256.
#
#   FREEQ_FDROID   local F-Droid repo dir (default ~/freequencies-fdroid)
#   APPS_FDROID   the apps.vpavlin.xyz F-Droid dir to take APKs from (default ~/logos-apps-fdroid)
#   KEEP          Scala APK versions to keep (default 2)
set -euo pipefail
cd "$(dirname "$0")/.."
FREEQ_FDROID="${FREEQ_FDROID:-$HOME/freequencies-fdroid}"
APPS_FDROID="${APPS_FDROID:-$HOME/logos-apps-fdroid}"
KEEP="${KEEP:-2}"
CATALOG_URL="https://github.com/vpavlin/logos-basecamp-modules/releases/download/index/index.json"

# ── Basecamp: the Scala chain, newest version of each, urls unchanged ──────
# The API copy, not the CDN one (the CDN serves the old index for minutes after an upload).
gh release download index -p index.json --repo vpavlin/logos-basecamp-modules -O /tmp/freq-catalog.json --clobber 2>/dev/null \
  || curl -fsSL "$CATALOG_URL" -o /tmp/freq-catalog.json
python3 - /tmp/freq-catalog.json basecamp/index.json <<'PY'
import json, sys
src, dst = sys.argv[1:]
CHAIN = ["freequencies_ui", "freequencies_core", "scala", "scala_ui", "kith", "kith_ui", "whisperbox_core",
         "loam_core", "loam_ui"]
# Basecamp 0.4 brings these itself (bundled, or from the official Logos repo).
# Listing our old builds here made Basecamp install them instead.
EXTERNAL = {"delivery_module", "storage_module"}
cat = json.load(open(src))
pkgs = {p["name"]: p for p in cat["packages"]}
out = []
for name in CHAIN:
    if name not in pkgs:
        sys.exit(f"{name} is not in the apps catalog")
    p = dict(pkgs[name])
    p["versions"] = p["versions"][:1]          # newest only: nothing older can outrank it
    out.append(p)
names = {p["name"] for p in out}
for p in out:                                  # every dependency must be in this repo too
    for dep in p["versions"][0]["manifest"].get("dependencies") or []:
        if dep not in names and dep not in EXTERNAL:
            sys.exit(f"{p['name']} depends on {dep}, which is not in this repo's chain")
idx = {k: v for k, v in cat.items() if k != "packages"}
idx["repositoryName"] = "freequencies"
idx["packages"] = out
json.dump(idx, open(dst, "w"), indent=2)
for p in out:
    print(f"  basecamp: {p['name']} {p['versions'][0]['manifest']['version']}")
PY

# Icons: an index names them relative to itself (basecamp/<sha256>.png); copy
# them from the catalog's "index" release, check the hash, drop unused ones.
python3 - basecamp/index.json <<'PY'
import hashlib, json, os, sys, urllib.request
base = "https://github.com/vpavlin/logos-basecamp-modules/releases/download/index/"
want = set()
for p in json.load(open(sys.argv[1]))["packages"]:
    ic = p["versions"][0].get("icon")
    if not ic:
        continue
    want.add(ic["path"])
    dst = os.path.join("basecamp", ic["path"])
    if os.path.exists(dst) and hashlib.sha256(open(dst, "rb").read()).hexdigest() == ic["sha256"]:
        continue
    data = urllib.request.urlopen(base + ic["path"], timeout=60).read()
    if hashlib.sha256(data).hexdigest() != ic["sha256"]:
        sys.exit(f"icon {ic['path']}: sha256 mismatch")
    open(dst, "wb").write(data)
for f in os.listdir("basecamp"):
    if f.endswith(".png") and f not in want:
        os.remove(os.path.join("basecamp", f))
print(f"  basecamp: {len(want)} icons")
PY

# ── F-Droid: newest $KEEP APKs of each app, signed index, APKs not committed ─
# Freequencies and Scala, plus Loam (both need it on the phone) and Kith (the artists' address book).
for app in freequencies:xyz.vpavlin.freequencies scala:xyz.vpavlin.scala loam:xyz.vpavlin.loam kith:xyz.vpavlin.kith; do
  file=${app%%:*}; pkg=${app#*:}
  mapfile -t APKS < <(ls -t "$APPS_FDROID"/repo/"$file"-*.apk 2>/dev/null | head -n "$KEEP")
  [ "${#APKS[@]}" -gt 0 ] || { echo "no $file APK on apps.vpavlin.xyz" >&2; exit 1; }
  find "$FREEQ_FDROID/repo" -maxdepth 1 -name "$file-*.apk" -delete
  cp "${APKS[@]}" "$FREEQ_FDROID/repo/"
  cp "$APPS_FDROID/metadata/$pkg.yml" "$FREEQ_FDROID/metadata/"
  [ -d "$APPS_FDROID/metadata/$pkg" ] && cp -r "$APPS_FDROID/metadata/$pkg" "$FREEQ_FDROID/metadata/"
done
(cd "$FREEQ_FDROID" && ANDROID_HOME="${ANDROID_HOME:-$HOME/Android/Sdk}" \
    "${FDROID_BIN:-$HOME/fdroid-venv/bin/fdroid}" update 2>&1 | grep -iE "error|critical" | grep -v repo_icon || true)
rm -rf fdroid/repo && mkdir -p fdroid
rsync -a --checksum --exclude '*.apk' --exclude 'status' "$FREEQ_FDROID/repo/" fdroid/repo/
python3 -c '
import json
d = json.load(open("fdroid/repo/index-v2.json"))
for pkg, p in d["packages"].items():
    for v in p["versions"].values():
        print("  fdroid:", pkg, v["manifest"]["versionName"], v["file"]["name"])'
