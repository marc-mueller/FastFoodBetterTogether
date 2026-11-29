prepare() {
  doctor; save_config; stage_charts
  local name version url checksum image archive platform info
  mkdir -p "$STATE/vendor" "$STATE/images"
  for name in dapr traefik; do
    url="$(jq -r --arg n "$name" '.charts[$n].url' "$HERE/versions.json")"
    checksum="$(jq -r --arg n "$name" '.charts[$n].sha256' "$HERE/versions.json")"
    fetch "$url" "$(chart_archive "$name")" "$checksum"
    helm template "$name" "$(chart_archive "$name")" -n "$([[ "$name" == dapr ]] && echo dapr-system || echo gateway-system)" -f "$HERE/$name.values.yaml" --include-crds > "$STATE/$name-rendered.yaml"
  done
  fetch 'https://github.com/kubernetes-sigs/gateway-api/releases/download/v1.6.3/standard-install.yaml' "$STATE/vendor/gateway-api.yaml" 356c2b8e286a964dc20995435659ad1095386329974793af10bbfe3eff977fe5
  helm template fastfood "$STATE/charts/fastfood" -n fastfood --set financeservice.migration.enabled=true --set financeservice.database.useInMemoryDatabase=false --set financeservice.database.existingSecret=finance-database > "$STATE/all-app-images.yaml"
  {
    jq -r '.node, (.images | to_entries[] | select(.key != "sql") | .value)' "$HERE/versions.json"
    [[ "$DATABASE" != sql-container && "$DATABASE" != sql-kubernetes ]] || image_ref sql
    printf '%s\n' ghcr.io/dapr/daprd:1.19.1
    for name in dapr-rendered traefik-rendered all-app-images; do
      yq -o=json -I=0 '.' "$STATE/$name.yaml" | jq -r '.. | objects | .image? // empty' | grep -v 'azurecr.io' || :
    done
  } | sort -u > "$STATE/image-list.txt"
  : > "$STATE/image-inventory.jsonl"
  while IFS= read -r image; do
    platform="linux/$ARCH"; [[ "$image" != "$(image_ref sql)" ]] || platform=linux/amd64
    ensure_image "$image" "$platform"; archive="$(image_archive "$image")"
    [[ -f "$archive" ]] || docker save -o "$archive" "$image"
    info="$(docker image inspect "$image")"
    jq -n --arg image "$image" --arg platform "$(jq -r '.[0] | .Os+"/"+.Architecture' <<< "$info")" --arg id "$(jq -r '.[0].Id' <<< "$info")" --arg archive "${archive##*/}" --arg sha "$(sha "$archive")" '{image:$image,platform:$platform,id:$id,archive:$archive,sha256:$sha}' >> "$STATE/image-inventory.jsonl"
  done < "$STATE/image-list.txt"
  jq -s --arg at "$(date -u +%FT%TZ)" --slurpfile config "$STATE/config.json" '{preparedAt:$at,images:.,config:$config[0]}' "$STATE/image-inventory.jsonl" > "$STATE/prepared.json"
  prepare_build_bases
  note 'Prepared infrastructure/controller/build-tool images and charts. Build application releases, then seal-offline.'
}
prepare_build_bases() {
  registry_up
  local key source target digest bases='{}'
  for key in sdk aspnet aspnet-full nodejs sbom; do
    source="$(image_ref "$key")"
    case "$key" in
      sdk) target="$REGISTRY/build-base/sdk:11.0.100";;
      aspnet) target="$REGISTRY/build-base/aspnet:11.0.0-resolute-chiseled-extra";;
      aspnet-full) target="$REGISTRY/build-base/aspnet:11.0.0";;
      nodejs) target="$REGISTRY/build-base/node:26.13.1-bookworm-slim";;
      sbom) target="$REGISTRY/build-base/sbom:1.9.0";;
    esac
    if [[ "$OFFLINE" == true ]]; then
      [[ -f "$STATE/build-bases.json" ]] || fail 'Missing local build base inventory; prepare online'
      digest="$(oras resolve --plain-http "$target")"
      [[ "$digest" == "$(jq -r --arg key "$key" '.[$key].digest' "$STATE/build-bases.json")" ]] || fail 'Offline build base digest changed'
    else
      note "Preparing local build base: $key"
      # Reuse the platform already pulled and archived during preparation.
      # Docker Desktop can push to this exact loopback HTTP registry without
      # changing its global insecure-registry settings.
      docker tag "$source" "$target"
      run_logged "$STATE/base-$key.log" 600 docker push --platform "linux/$ARCH" "$target"
      digest="$(oras resolve --plain-http "$target")"
    fi
    bases="$(jq --arg key "$key" --arg source "$source" --arg target "$target" --arg digest "$digest" '.+{($key):{source:$source,target:$target,digest:$digest}}' <<< "$bases")"
  done
  printf '%s\n' "$bases" > "$STATE/build-bases.json"
}
registry_up() {
  owned network "$BUILD_NETWORK" || docker network create --label "$LABEL=$OWNER" "$BUILD_NETWORK" >/dev/null
  owned volume "$REGISTRY_NAME-data" || docker volume create --label "$LABEL=$OWNER" "$REGISTRY_NAME-data" >/dev/null
  ensure_image "$(image_ref registry)"
  if owned container "$REGISTRY_NAME"; then docker start "$REGISTRY_NAME" >/dev/null
  else
    docker run -d --name "$REGISTRY_NAME" --label "$LABEL=$OWNER" --restart unless-stopped --network "$BUILD_NETWORK" \
      -p "127.0.0.1:$REGISTRY_PORT:$REGISTRY_PORT" -v "$REGISTRY_NAME-data:/var/lib/registry" \
      -e REGISTRY_STORAGE_DELETE_ENABLED=true -e REGISTRY_HTTP_DEBUG_ADDR=127.0.0.1:0 \
      -e OTEL_TRACES_EXPORTER=none -e "REGISTRY_HTTP_ADDR=0.0.0.0:$REGISTRY_PORT" "$(image_ref registry)" >/dev/null
  fi
  local attempt
  for attempt in {1..30}; do curl -fsS --max-time 2 "http://$REGISTRY/v2/" >/dev/null 2>&1 && return 0; sleep 1; done
  fail 'Owned registry did not become ready in 30 seconds'
}
cluster_up() {
  [[ -z "$(nodes)" ]] || { guard; return; }
  ensure_image "$(jq -r .node "$HERE/versions.json")"
  jq -n --argjson http "$HTTP_PORT" --argjson https "$HTTPS_PORT" --arg profile "$PROFILE" '{kind:"Cluster",apiVersion:"kind.x-k8s.io/v1alpha4",networking:{apiServerAddress:"127.0.0.1"},nodes:([{role:"control-plane",extraPortMappings:[{containerPort:30080,hostPort:$http,listenAddress:"127.0.0.1"},{containerPort:30443,hostPort:$https,listenAddress:"127.0.0.1"}]}]+if $profile=="three-node" then [{role:"worker"},{role:"worker"}] else [] end)}' > "$STATE/kind.json"
  note "Creating $CLUSTER"
  kind create cluster --name "$CLUSTER" --image "$(jq -r .node "$HERE/versions.json")" --config "$STATE/kind.json" --kubeconfig "$STATE/kubeconfig" --wait 180s > "$STATE/cluster-create.log" 2>&1 || fail 'kind creation failed; see cluster-create.log (no automatic adoption on retry)'
  local node entries='{}' server uid
  while IFS= read -r node; do entries="$(jq --arg n "$node" --arg id "$(docker inspect --format '{{.Id}}' "$node")" '.+{($n):$id}' <<< "$entries")"; done < <(nodes)
  server="$(raw_k config view --minify -o json | jq -r '.clusters[0].cluster.server')"
  uid="$(raw_k get namespace kube-system -o jsonpath='{.metadata.uid}')"
  jq -n --arg owner "$OWNER" --argjson nodes "$entries" --arg server "$server" --arg uid "$uid" '{owner:$owner,nodes:$nodes,server:$server,uid:$uid}' > "$STATE/cluster.json"
  chmod 600 "$STATE/kubeconfig"
}
wire_registry() {
  guard; owned container "$REGISTRY_NAME" || fail 'Missing registry'
  docker inspect "$REGISTRY_NAME" | jq -e '.[0].NetworkSettings.Networks.kind' >/dev/null || docker network connect kind "$REGISTRY_NAME"
  local node path="/etc/containerd/certs.d/$REGISTRY"
  while IFS= read -r node; do
    docker exec "$node" mkdir -p "$path"
    printf '[host."http://%s:%s"]\n  capabilities = ["pull", "resolve"]\n' "$REGISTRY_NAME" "$REGISTRY_PORT" | docker exec -i "$node" cp /dev/stdin "$path/hosts.toml"
  done < <(nodes)
  jq -n --arg host "$REGISTRY" '{apiVersion:"v1",kind:"ConfigMap",metadata:{name:"local-registry-hosting",namespace:"kube-public"},data:{"localRegistryHosting.v1":("host: "+$host+"\nhelp: https://kind.sigs.k8s.io/docs/user/local-registry/\n")}}' | k apply -f - >/dev/null
}
load_prepared() {
  [[ -f "$STATE/prepared.json" ]] || fail 'Run prepare online first'
  local record image archive platform node imported canonical repository digest legacy
  local import_args=()
  while IFS= read -r record; do
    image="$(jq -r .image <<< "$record")"
    case "$image" in
      mcr.microsoft.com/mssql/*) if [[ "$DATABASE" != sql-kubernetes ]]; then continue; fi;;
      kindest/*|registry:*|moby/buildkit:*|mcr.microsoft.com/dotnet/*|node:*|docker/buildkit-syft*) continue;;
    esac
    archive="$STATE/images/$(jq -r .archive <<< "$record")"; platform="$(jq -r .platform <<< "$record")"
    [[ -f "$archive" ]] || fail "Missing archive: $image"
    [[ "$OFFLINE" == false || "$(sha "$archive")" == "$(jq -r .sha256 <<< "$record")" ]] || fail "Corrupt archive: $image"
    import_args=(--platform "$platform" --digests --snapshotter=overlayfs)
    if [[ "$image" == *@sha256:* ]]; then
      canonical="$image"
      if [[ "$image" != */* ]]; then canonical="docker.io/library/$image"
      else case "${image%%/*}" in *.*|*:*) :;; *) canonical="docker.io/$image";; esac; fi
      repository="${canonical%@*}"; repository="${repository%:*}"
      import_args+=(--base-name "$repository")
    fi
    while IFS= read -r node; do
      # Docker Desktop exports partial multi-platform indexes. kind's --all-platforms
      # import fails; select exactly the prepared platform instead.
      docker exec -i "$node" ctr --namespace=k8s.io images import "${import_args[@]}" - < "$archive" > "$STATE/image-import.log" 2>&1 || fail "Image import failed: $image; see image-import.log"
      if [[ "$image" == *@sha256:* ]]; then
        digest="${image##*@}"
        imported="$(docker exec "$node" ctr -n k8s.io images ls | awk -v digest="$digest" '$3==digest && !found {print $1; found=1}')"
        [[ -n "$imported" ]] || fail "Imported digest missing: $image"
        canonical="$image"
        if [[ "$image" != */* ]]; then canonical="docker.io/library/$image"
        else case "${image%%/*}" in *.*|*:*) :;; *) canonical="docker.io/$image";; esac; fi
        repository="${canonical%@*}"; repository="${repository%:*}"
        docker exec "$node" ctr -n k8s.io images tag --force "$imported" "$repository@$digest" >/dev/null
        if [[ "$canonical" != "$repository@$digest" ]]; then
          docker exec "$node" ctr -n k8s.io images tag --force "$imported" "$canonical" >/dev/null
        fi
        # Old unqualified import-* names confuse CRI's checkpoint lookup. The
        # --base-name above avoids them on fresh nodes; remove only this digest's
        # legacy aliases when upgrading a previously prepared task-owned node.
        while IFS= read -r legacy; do
          docker exec "$node" ctr -n k8s.io images rm "$legacy" >/dev/null
        done < <(docker exec "$node" ctr -n k8s.io images ls | awk -v digest="$digest" '$3==digest && $1~/^import-/ {print $1}')
      fi
    done < <(nodes)
  done < <(jq -c '.images[]' "$STATE/prepared.json")
}
secrets_up() {
  if [[ ! -f "$STATE/credentials.json" ]]; then
    jq -n --arg rabbitmq "Ff9!$(openssl rand -hex 20)" --arg sql "Ff9!$(openssl rand -hex 20)" --arg grafana "Ff9!$(openssl rand -hex 20)" '{rabbitmq:$rabbitmq,sql:$sql,grafana:$grafana}' > "$STATE/credentials.json"
  fi
  # Credentials are read from a private file and sent on stdin, never shown or stored in Helm history.
  jq --arg mode "$DATABASE" '{apiVersion:"v1",kind:"List",items:([
    {apiVersion:"v1",kind:"Secret",metadata:{name:"rabbitmq-auth",namespace:"fastfood-data"},stringData:{username:"fastfood",password:.rabbitmq}},
    {apiVersion:"v1",kind:"Secret",metadata:{name:"fastfood-rabbitmq",namespace:"fastfood"},stringData:{connectionString:("amqp://fastfood:"+.rabbitmq+"@rabbitmq.fastfood-data.svc.cluster.local:5672")}},
    {apiVersion:"v1",kind:"Secret",metadata:{name:"fastfood-redis",namespace:"fastfood"},stringData:{"redis-password":""}},
    {apiVersion:"v1",kind:"Secret",metadata:{name:"grafana-auth",namespace:"observability"},stringData:{password:.grafana}}
  ] + if ($mode=="sql-container" or $mode=="sql-kubernetes") then [
    {apiVersion:"v1",kind:"Secret",metadata:{name:"sql-auth",namespace:"fastfood-data"},stringData:{password:.sql}},
    {apiVersion:"v1",kind:"Secret",metadata:{name:"finance-database",namespace:"fastfood"},stringData:{"ConnectionStrings__FinanceDatabase":("Server=sql.fastfood-data.svc.cluster.local;Database=Finance;User Id=sa;Password="+.sql+";Encrypt=True;TrustServerCertificate=True")}}
  ] else [] end)}' "$STATE/credentials.json" | k apply -f - >/dev/null
  if [[ "$DATABASE" == external ]]; then
    [[ -f "$STATE/external-sql.txt" ]] || fail 'Create .local-demo/external-sql.txt with the SQL connection string and chmod 600'
    [[ "$(stat -f %Lp "$STATE/external-sql.txt" 2>/dev/null || stat -c %a "$STATE/external-sql.txt")" == 600 ]] || fail 'external-sql.txt must have mode 600'
    jq -n --rawfile cs "$STATE/external-sql.txt" '{apiVersion:"v1",kind:"Secret",metadata:{name:"finance-database",namespace:"fastfood"},stringData:{"ConnectionStrings__FinanceDatabase":($cs|rtrimstr("\n"))}}' | k apply -f - >/dev/null
  fi
}
certs() {
  command -v mkcert >/dev/null || fail 'Install mkcert explicitly first'
  mkdir -p "$STATE/tls"
  mkcert -cert-file "$STATE/tls/tls.crt" -key-file "$STATE/tls/tls.key" "*.$DOMAIN" "$DOMAIN" > "$STATE/tls/generation.log" 2>&1
  chmod 600 "$STATE/tls/tls.key"; save_config
  note 'Leaf certificate generated. CA stays outside repository/cluster. Explicit workstation trust action: mkcert -install'
}
tls_up() {
  [[ -f "$STATE/tls/tls.crt" && -f "$STATE/tls/tls.key" ]] || fail 'Generate a leaf certificate explicitly: ./local-demo certs'
  jq -n --rawfile cert "$STATE/tls/tls.crt" --rawfile key "$STATE/tls/tls.key" '{apiVersion:"v1",kind:"Secret",metadata:{name:"fastfood-local-tls",namespace:"gateway-system"},type:"kubernetes.io/tls",stringData:{"tls.crt":$cert,"tls.key":$key}}' | k apply -f - >/dev/null
}
hosts() {
  printf '# BEGIN fastfood-local\n127.0.0.1 %s pos.%s kitchen.%s orderstatus.%s grafana.%s' "$DOMAIN" "$DOMAIN" "$DOMAIN" "$DOMAIN" "$DOMAIN"
  [[ "$RABBITMQ_UI" == false ]] || printf ' rabbitmq.%s' "$DOMAIN"
  printf '\n# END fastfood-local\n'
}
sql_container() {
  local name="$CLUSTER-sql" volume="$CLUSTER-sql-data" ip deadline
  [[ "$ARCH" != arm64 ]] || note 'SQL Server under AMD64 emulation is an unsupported Microsoft local-demo limitation; no fallback will occur.'
  owned volume "$volume" || docker volume create --label "$LABEL=$OWNER" "$volume" >/dev/null
  ensure_image "$(image_ref sql)" linux/amd64
  if owned container "$name"; then docker start "$name" >/dev/null
  else
    jq -r '"ACCEPT_EULA=Y\nMSSQL_PID=Developer\nMSSQL_SA_PASSWORD="+.sql' "$STATE/credentials.json" > "$STATE/sql.env"
    docker run -d --name "$name" --platform linux/amd64 --network kind --label "$LABEL=$OWNER" --restart unless-stopped --memory 3g --cpus 2 --env-file "$STATE/sql.env" -v "$volume:/var/opt/mssql" "$(image_ref sql)" >/dev/null
    rm "$STATE/sql.env"
  fi
  ip="$(docker inspect "$name" | jq -r '.[0].NetworkSettings.Networks.kind.IPAddress')"
  jq -n --arg ip "$ip" '{apiVersion:"v1",kind:"List",items:[
    {apiVersion:"v1",kind:"Service",metadata:{name:"sql",namespace:"fastfood-data"},spec:{ports:[{name:"sql",port:1433,targetPort:1433}]}},
    {apiVersion:"discovery.k8s.io/v1",kind:"EndpointSlice",metadata:{name:"sql-container",namespace:"fastfood-data",labels:{"kubernetes.io/service-name":"sql","endpointslice.kubernetes.io/managed-by":"fastfood.local"}},addressType:"IPv4",ports:[{name:"sql",protocol:"TCP",port:1433}],endpoints:[{addresses:[$ip],conditions:{ready:true}}]}]}' | k apply -f - >/dev/null
  deadline=$((SECONDS+180))
  while (( SECONDS < deadline )); do
    docker exec "$name" bash -c 'SQLCMDPASSWORD="$MSSQL_SA_PASSWORD" /opt/mssql-tools18/bin/sqlcmd -S localhost -U sa -C -l 2 -t 2 -Q "SELECT 1" -b' >/dev/null 2>&1 && return 0
    sleep 3
  done
  fail 'SQL emulated container failed query readiness; no fallback. Inspect its local logs privately.'
}
up() {
  doctor; save_config; [[ -f "$STATE/prepared.json" ]] || fail 'Run prepare first'
  [[ -f "$STATE/tls/tls.crt" ]] || fail 'Run certs explicitly first'
  registry_up; [[ "$OFFLINE" == false ]] || offline_check
  cluster_up; wire_registry; load_prepared; stage_charts
  k apply -f "$HERE/namespaces.yaml" >/dev/null; secrets_up; tls_up
  k apply --server-side -f "$STATE/vendor/gateway-api.yaml" >/dev/null
  local name ns crd crd_name
  # Dapr updates conversion-webhook fields itself. After data reset its CRDs
  # remain; Helm 4 must not reapply chart defaults over those live fields.
  helm show crds "$(chart_archive dapr)" > "$STATE/dapr-crds.yaml"
  while IFS= read -r crd; do
    crd_name="$(jq -r .metadata.name <<< "$crd")"
    if ! k get crd "$crd_name" >/dev/null 2>&1; then
      printf '%s\n' "$crd" | k create -f - >/dev/null
    fi
  done < <(yq -o=json -I=0 '.' "$STATE/dapr-crds.yaml" | jq -c 'select(.kind=="CustomResourceDefinition")')
  for name in dapr traefik; do
    ns=gateway-system; [[ "$name" != dapr ]] || ns=dapr-system
    note "Installing $name"
    h upgrade --install "$name" "$(chart_archive "$name")" -n "$ns" -f "$HERE/$name.values.yaml" --skip-crds --wait --timeout 5m > "$STATE/$name-install.log" 2>&1 || fail "Controller install failed; see $name-install.log"
  done
  k -n dapr-system rollout status deployment/dapr-sidecar-injector --timeout=120s >/dev/null
  local overrides=(); [[ ! -f "$STATE/support.values.yaml" ]] || overrides=(-f "$STATE/support.values.yaml")
  h upgrade --install local-support "$STATE/charts/support" -n fastfood-data --set-string "grafanaUrl=https://grafana.$DOMAIN:$HTTPS_PORT" --set "sql.enabled=$([[ "$DATABASE" == sql-kubernetes ]] && echo true || echo false)" ${overrides[@]+"${overrides[@]}"} --wait --timeout 5m > "$STATE/support-install.log" 2>&1 || fail 'Supporting services failed; see support-install.log'
  [[ "$DATABASE" != sql-container ]] || sql_container
  k apply -f "$HERE/dapr-tracing.yaml" >/dev/null
  # Routes use a dedicated Helm release; same-namespace backend references need no ReferenceGrant.
  h upgrade --install local-routing "$HERE/charts/routing" -n gateway-system --set-string "domain=$DOMAIN" --set "httpsPort=$HTTPS_PORT" --set "rabbitmqUI=$RABBITMQ_UI" > "$STATE/routes-install.log" 2>&1 || fail 'Routing install failed'
  if [[ "$SKIP_APPLICATION" == true ]]; then note 'Infrastructure ready; build then deploy the application.'; else deploy; fi
  status
}
status() {
  k get pods -A -o wide; k get gateway,httproute -A
  local host
  for host in pos kitchen orderstatus grafana; do
    note "https://$host.$DOMAIN:$HTTPS_PORT"
    if [[ "${COMMAND:-}" == up && "$host" == grafana ]]; then
      jq -r '"  Username: admin", ("  Password: " + .grafana)' "$STATE/credentials.json"
    fi
  done
  note "Lens: open $STATE/kubeconfig; context $CONTEXT"
}
down() {
  guard
  local ns; for ns in fastfood fastfood-data observability gateway-system; do k -n "$ns" scale deployment --all --replicas=0 >/dev/null; done
  owned container "$CLUSTER-sql" && docker stop "$CLUSTER-sql" >/dev/null || :
  note 'Deployments stopped. kind/Dapr, registry, PVCs and SQL volume retained. up restores workloads.'
}
destroy_cluster() {
  [[ "$CONFIRM" == "$CLUSTER" ]] || fail "Explicit cluster/PVC loss requires --confirm $CLUSTER"
  guard
  kind delete cluster --name "$CLUSTER" --kubeconfig "$STATE/kubeconfig"
  rm -f "$STATE/cluster.json" "$STATE/kubeconfig"
  note 'Owned cluster destroyed. Registry/cache and external SQL storage retained.'
}
reset_data() {
  [[ "$CONFIRM" == "$CLUSTER" ]] || fail "Data loss requires --confirm $CLUSTER"
  guard
  h uninstall fastfood -n fastfood --ignore-not-found --wait >/dev/null
  h uninstall local-support -n fastfood-data --ignore-not-found --wait >/dev/null
  h uninstall dapr -n dapr-system --ignore-not-found --wait >/dev/null
  k delete namespace fastfood-data observability dapr-system --wait --timeout=180s >/dev/null
  owned container "$CLUSTER-sql" && docker rm -f "$CLUSTER-sql" >/dev/null || :
  owned volume "$CLUSTER-sql-data" && docker volume rm "$CLUSTER-sql-data" >/dev/null || :
  note 'Owned application, actor, scheduler, telemetry and SQL data reset. External SQL is never reset. Run up.'
}
remove_registry() {
  [[ "$CONFIRM" == "$REGISTRY_NAME" ]] || fail "Requires --confirm $REGISTRY_NAME; application images/signatures/cache will be deleted"
  [[ -z "$(nodes)" ]] || fail 'Destroy owned cluster before removing registry'
  builder_reset
  owned container "$REGISTRY_NAME" && docker rm -f "$REGISTRY_NAME" >/dev/null || :
  owned volume "$REGISTRY_NAME-data" && docker volume rm "$REGISTRY_NAME-data" >/dev/null || :
  owned network "$BUILD_NETWORK" && docker network rm "$BUILD_NETWORK" >/dev/null || :
}
diagnostics() {
  guard; local out="$STATE/diagnostics/$(date +%s)"; mkdir -p "$out"
  k get pods -A -o wide > "$out/pods.txt"
  k get events -A --sort-by=.lastTimestamp > "$out/events.txt"
  k get gateway,httproute -A -o json > "$out/routes.json"
  k get pvc -A > "$out/storage.txt"
  note "Resource diagnostics: $out. Secret/env/pod specs and raw logs are deliberately excluded."
}
