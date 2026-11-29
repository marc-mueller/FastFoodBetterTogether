# Sourced by run.sh. Bash 3.2+, jq, yq v4; no Python runtime.
fail() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }
note() { printf '%s\n' "$*"; }
sha() { shasum -a 256 "$1" | awk '{print $1}'; }
jconfig() { jq -r ".$1" "$STATE/config.json"; }
image_ref() { jq -r --arg name "$1" '.images[$name]' "$HERE/versions.json"; }
json_edit() { local path="$1"; shift; jq "$@" "$path" > "$path.tmp" && mv "$path.tmp" "$path"; }
raw_k() { kubectl --kubeconfig "$STATE/kubeconfig" --context "$CONTEXT" --request-timeout=30s "$@"; }
k() { guard; raw_k "$@"; }
h() { guard; helm --kubeconfig "$STATE/kubeconfig" --kube-context "$CONTEXT" "$@"; }
nodes() { kind get nodes --name "$CLUSTER" 2>/dev/null; }
owned() {
  local kind="$1" name="$2" found
  if ! found="$(docker "$kind" inspect "$name" 2>/dev/null)"; then return 1; fi
  [[ "$(jq -r '.[0] | (.Labels // .Config.Labels)["dev.fastfood.local.owner"]' <<< "$found")" == "$OWNER" ]] || fail "Refusing unrelated $kind $name"
}
guard() {
  [[ -f "$STATE/cluster.json" ]] || fail 'No recorded owned cluster; run up first.'
  [[ "$(jq -r .owner "$STATE/cluster.json")" == "$OWNER" ]] || fail 'Cluster ownership mismatch'
  local node actual expected server mapped uid actual_nodes
  actual="$(nodes | sort)"; expected="$(jq -r '.nodes | keys[]' "$STATE/cluster.json" | sort)"
  [[ "$actual" == "$expected" && -n "$actual" ]] || fail 'Cluster node set changed'
  actual_nodes="$actual"
  while IFS= read -r node; do
    actual="$(docker inspect --format '{{.Id}} {{index .Config.Labels "io.x-k8s.kind.cluster"}}' "$node")"
    expected="$(jq -r --arg n "$node" '.nodes[$n]' "$STATE/cluster.json") $CLUSTER"
    [[ "$actual" == "$expected" ]] || fail 'Node identity changed; refusing mutation'
  done <<< "$actual_nodes"
  server="$(raw_k config view --minify -o json | jq -r '.clusters[0].cluster.server')"
  [[ "$server" == "$(jq -r .server "$STATE/cluster.json")" ]] || fail 'Dedicated kubeconfig endpoint changed'
  mapped="$(docker inspect "$CLUSTER-control-plane" | jq -r '.[0].NetworkSettings.Ports["6443/tcp"][] | select(.HostIp == "127.0.0.1") | .HostPort')"
  [[ "$server" == "https://127.0.0.1:$mapped" ]] || fail 'API endpoint does not belong to owned Docker node'
  uid="$(jq -r '.uid // empty' "$STATE/cluster.json")"
  [[ -z "$uid" || "$uid" == "$(raw_k get namespace kube-system -o jsonpath='{.metadata.uid}')" ]] || fail 'Cluster identity changed'
}

fetch() {
  local url="$1" file="$2" checksum="$3"
  [[ ! -f "$file" || "$(sha "$file")" != "$checksum" ]] || return 0
  [[ "$OFFLINE" == false ]] || fail "Missing/corrupt offline artifact: $file"
  mkdir -p "$(dirname "$file")"
  curl --fail --silent --show-error --location --connect-timeout 15 --max-time 180 "$url" -o "$file.part"
  [[ "$(sha "$file.part")" == "$checksum" ]] || fail "Checksum mismatch: $url"
  mv "$file.part" "$file"
}
tools_setup() {
  [[ "$OFFLINE" == false ]] || fail 'Install tools during online preparation'
  local system machine key name url checksum archive target
  system="$(uname -s | tr '[:upper:]' '[:lower:]')"; machine="$(uname -m)"
  case "$machine" in arm64|aarch64) machine=arm64;; x86_64) machine=amd64;; *) fail 'Unsupported architecture';; esac
  key="$system-$machine"; mkdir -p "$STATE/bin" "$STATE/tool-cache"
  while IFS= read -r name; do
    url="$(jq -r --arg k "$key" --arg n "$name" '.[$k][$n].url' "$HERE/tool-pins.json")"
    checksum="$(jq -r --arg k "$key" --arg n "$name" '.[$k][$n].sha256' "$HERE/tool-pins.json")"
    archive="$STATE/tool-cache/${url##*/}"
    fetch "$url" "$archive" "$checksum"
    if [[ "$(jq -r --arg k "$key" --arg n "$name" '.[$k][$n].archive // false' "$HERE/tool-pins.json")" == true ]]; then
      tar -xOf "$archive" "$name" > "$STATE/bin/$name"
    else cp "$archive" "$STATE/bin/$name"; fi
    chmod 755 "$STATE/bin/$name"
  done < <(jq -r --arg k "$key" '.[$k] | keys[]' "$HERE/tool-pins.json")
  note 'Pinned kind, kubectl, ORAS, Notation and Trivy installed locally. Docker Desktop, Helm, jq, yq v4 and mkcert are workstation prerequisites.'
}
check_port() {
  # lsof sees host bindings (including Docker Desktop's published ports).
  if lsof -nP -iTCP:"$1" -sTCP:LISTEN >/dev/null 2>&1; then fail "Port $1 is occupied; choose explicit alternative ports"; fi
}
doctor() {
  local tool info client node existing
  for tool in docker kind kubectl helm jq yq curl openssl shasum lsof oras trivy notation mkcert; do command -v "$tool" >/dev/null || fail "Missing $tool; see README and ./local-demo tools"; done
  yq --version | grep -q 'version v4\.' || fail 'Mike Farah yq v4 is required'
  info="$(docker info --format '{{json .}}')"
  jq -e '.OSType == "linux" and (.OperatingSystem | contains("Docker Desktop")) and .NCPU >= 4 and .MemTotal >= 8589934592' <<< "$info" >/dev/null || fail 'Select Docker Desktop Linux engine with at least 4 CPUs/8 GiB explicitly'
  ARCH="$(jq -r .Architecture <<< "$info")"; case "$ARCH" in aarch64) ARCH=arm64;; x86_64) ARCH=amd64;; esac
  [[ "$DATABASE" != sql-kubernetes || "$ARCH" == amd64 ]] || fail 'SQL inside Kubernetes requires x86-64 nodes; ARM emulation is only supported as an explicit external sql-container demo mode'
  kind version | grep -q 'v0.31.0' || fail 'Use pinned kind: ./local-demo tools'
  client="$(kubectl version --client -o json | jq -r '.clientVersion.minor | tonumber')"
  (( client >= 34 && client <= 36 )) || fail 'kubectl must be within one minor of Kubernetes 1.35; tools installs 1.35.0'
  helm version --short | grep -Eq '^v[34]\.' || fail 'Helm 3/4 required'
  for existing in "$REGISTRY_NAME" "$CLUSTER-sql"; do owned container "$existing" || :; done
  owned volume "$REGISTRY_NAME-data" || :; owned network "$BUILD_NETWORK" || :
  if owned container "$REGISTRY_NAME"; then
    docker inspect "$REGISTRY_NAME" | jq -e --arg port "$REGISTRY_PORT" '.[0].HostConfig.PortBindings[$port+"/tcp"] == [{HostIp:"127.0.0.1",HostPort:$port}]' >/dev/null || fail 'Existing registry port/binding differs'
  else check_port "$REGISTRY_PORT"; fi
  if [[ -n "$(nodes)" ]]; then guard; else check_port "$HTTP_PORT"; check_port "$HTTPS_PORT"; fi
  note "Docker $(docker context show); linux/$ARCH; $(jq -r .NCPU <<< "$info") CPUs; $(jq '.MemTotal/1073741824 | floor' <<< "$info") GiB; $CONTEXT"
}
save_config() {
  if [[ -f "$STATE/cluster.json" ]]; then
    jq -e --slurpfile proposed "$STATE/proposed.json" '(.cluster == $proposed[0].cluster) and (.profile == $proposed[0].profile) and (.http_port == $proposed[0].http_port) and (.https_port == $proposed[0].https_port) and (.registry_port == $proposed[0].registry_port)' "$STATE/config.json" >/dev/null || fail 'Cluster/profile/port changes require explicit destroy-cluster'
    if [[ "$(jconfig database)" != "$DATABASE" ]]; then
      k -n fastfood get deployment -o json | jq -e 'all(.items[]; .spec.replicas == 0)' >/dev/null || fail 'Run down before explicitly changing database mode'
    fi
  fi
  cp "$STATE/proposed.json" "$STATE/config.json"
}
image_archive() { printf '%s/images/%s.tar\n' "$STATE" "$(printf %s "$1" | shasum -a 256 | awk '{print $1}')"; }
ensure_image() {
  local image="$1" platform="${2:-linux/$ARCH}" archive actual
  actual="$(docker image inspect --format '{{.Os}}/{{.Architecture}}' "$image" 2>/dev/null || :)"
  [[ "$actual" != "$platform" ]] || return 0
  [[ -z "$actual" ]] || fail "Prepared image platform mismatch: $image has $actual; required $platform"
  archive="$(image_archive "$image")"
  if [[ -f "$archive" ]]; then run_logged "$STATE/image-load.log" 600 docker load -i "$archive"
  else [[ "$OFFLINE" == false ]] || fail "Missing offline image: $image"; note "Pulling $image"; run_logged "$STATE/pull.log" 600 docker pull --platform "$platform" "$image"; fi
  [[ "$(docker image inspect --format '{{.Os}}/{{.Architecture}}' "$image")" == "$platform" ]] || fail "Image platform mismatch after load/pull: $image"
}
chart_archive() { printf '%s/vendor/%s-%s.tgz\n' "$STATE" "$1" "$(jq -r --arg n "$1" '.charts[$n].version' "$HERE/versions.json")"; }
stage_charts() {
  # Assemble unpacked dependencies from the current source, without touching CI packages.
  rm -rf "$STATE/charts"
  mkdir -p "$STATE/charts/fastfood/charts"
  cp "$ROOT/src/chart/fastfood/Chart.yaml" "$ROOT/src/chart/fastfood/values.yaml" "$STATE/charts/fastfood/"
  cp -R "$ROOT/src/chart/fastfood/templates" "$STATE/charts/fastfood/"
  cp -R "$ROOT/src/chart/daprenv" "$STATE/charts/fastfood/charts/"
  local source name
  for source in "$ROOT"/src/services/*/*/chart/*; do
    [[ -d "$source" ]] || continue; name="${source##*/}"
    [[ "$name" == orderserviceactors ]] && continue
    cp -R "$source" "$STATE/charts/fastfood/charts/"
    rm -rf "$STATE/charts/fastfood/charts/$name/charts"
  done
  mkdir -p "$STATE/charts/fastfood/charts/orderservice/charts"
  cp -R "$ROOT/src/services/order/OrderService.Actors/chart/orderserviceactors" "$STATE/charts/fastfood/charts/orderservice/charts/"
  cp -R "$HERE/charts/support" "$STATE/charts/support"
  mkdir -p "$STATE/charts/support/dashboards"
  cp "$ROOT"/infrastructure-dev/grafana/provisioning/dashboards/general/*.json "$STATE/charts/support/dashboards/"
}
