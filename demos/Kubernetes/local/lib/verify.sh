probe_job() {
  local name="$1" manifest="$2" timeout="$3" attempt status
  k -n fastfood delete job "$name" --ignore-not-found --wait >/dev/null
  k apply -f "$manifest" >/dev/null
  mkdir -p "$STATE/validation"
  # Poll both Complete and Failed; never wait the full deadline after an early failure.
  for ((attempt=0; attempt<timeout; attempt+=2)); do
    status="$(k -n fastfood get job "$name" -o json)"
    if jq -e 'any(.status.conditions[]?; .type=="Complete" and .status=="True")' <<< "$status" >/dev/null; then
      k -n fastfood logs "job/$name" | tee "$STATE/validation/$name.log"; return 0
    fi
    if jq -e 'any(.status.conditions[]?; .type=="Failed" and .status=="True")' <<< "$status" >/dev/null; then break; fi
    sleep 2
  done
  k -n fastfood logs "job/$name" > "$STATE/validation/$name.log" 2>&1 || :
  fail "Probe failed; see .local-demo/validation/$name.log (Job retained)"
}
make_job() {
  # Container and volume JSON are streamed from files, so secret values are never argv.
  local name="$1" container="$2" volumes="$3" deadline="$4" out="$5"
  jq -n --arg name "$name" --slurpfile container "$container" --slurpfile volumes "$volumes" --argjson deadline "$deadline" '{apiVersion:"batch/v1",kind:"Job",metadata:{name:$name,namespace:"fastfood"},spec:{backoffLimit:0,activeDeadlineSeconds:$deadline,template:{metadata:{annotations:{"dapr.io/enabled":"false"}},spec:{automountServiceAccountToken:false,restartPolicy:"Never",securityContext:{seccompProfile:{type:"RuntimeDefault"}},containers:[($container[0]+{securityContext:{runAsNonRoot:true,runAsUser:1654,allowPrivilegeEscalation:false,readOnlyRootFilesystem:true,capabilities:{drop:["ALL"]}},resources:{requests:{cpu:"50m",memory:"64Mi"},limits:{cpu:"500m",memory:"256Mi"}}})],volumes:$volumes[0]}}}}' > "$out"
}
sql_ready() {
  local subject
  subject="$(jq -r .subject "$(release_path financeservice-dbdeployment)/release.json")"
  jq -n --arg image "$subject" '{name:"sql-ready",image:$image,imagePullPolicy:"IfNotPresent",command:["dotnet","FinanceService.Db.Cli.dll","wait"],env:[{name:"CONNECTIONSTRING",valueFrom:{secretKeyRef:{name:"finance-database",key:"ConnectionStrings__FinanceDatabase"}}}],volumeMounts:[{name:"tmp",mountPath:"/tmp"}]}' > "$STATE/sql-ready-container.json"
  echo '[{"name":"tmp","emptyDir":{"sizeLimit":"64Mi"}}]' > "$STATE/sql-ready-volumes.json"
  make_job local-sql-ready "$STATE/sql-ready-container.json" "$STATE/sql-ready-volumes.json" 210 "$STATE/sql-ready-job.json"
  probe_job local-sql-ready "$STATE/sql-ready-job.json" 220
}
https_verify() {
  local ca host hub status rc=0 origin key
  ca="$(mkcert -CAROOT)/rootCA.pem"
  for host in pos kitchen orderstatus grafana; do
    origin="$(curl -sS --max-time 15 --noproxy '*' --resolve "$host.$DOMAIN:$HTTP_PORT:127.0.0.1" -o /dev/null -w '%{redirect_url}' "http://$host.$DOMAIN:$HTTP_PORT/")"
    if [[ "$HTTPS_PORT" == 443 ]]; then
      [[ "$origin" == "https://$host.$DOMAIN/" || "$origin" == "https://$host.$DOMAIN:443/" ]] || fail "HTTP redirect failed: $host"
    else [[ "$origin" == "https://$host.$DOMAIN:$HTTPS_PORT/" ]] || fail "HTTP redirect port failed: $host"; fi
    curl -fsS --max-time 15 --noproxy '*' --cacert "$ca" --resolve "$host.$DOMAIN:$HTTPS_PORT:127.0.0.1" "https://$host.$DOMAIN:$HTTPS_PORT/" >/dev/null || fail "HTTPS route failed: $host"
  done
  for host in pos kitchen orderstatus; do
    hub=orderupdatehub; [[ "$host" != kitchen ]] || hub=kitchenorderupdatehub
    key="$(openssl rand -base64 16)"; rc=0
    curl --http1.1 -sS --max-time 2 --noproxy '*' --cacert "$ca" --resolve "$host.$DOMAIN:$HTTPS_PORT:127.0.0.1" \
      -H 'Connection: Upgrade' -H 'Upgrade: websocket' -H 'Sec-WebSocket-Version: 13' -H "Sec-WebSocket-Key: $key" \
      -H "Origin: https://$host.$DOMAIN:$HTTPS_PORT" -D "$STATE/validation/$host-websocket.txt" \
      "https://$host.$DOMAIN:$HTTPS_PORT/$hub" -o /dev/null 2>/dev/null || rc=$?
    grep -q '101 Switching Protocols' "$STATE/validation/$host-websocket.txt" || fail "WebSocket upgrade failed: $host (curl $rc)"
  done
  note 'PASS HTTPS certificate/SNI and all SignalR WebSocket upgrades using direct loopback; hosts/trust unchanged.'
}
verify() {
  guard; image_identity
  [[ "$OFFLINE" == false ]] || offline_check
  k -n gateway-system get gateway fastfood -o json | jq -e 'any(.status.conditions[]; .type=="Accepted" and .status=="True") and any(.status.conditions[]; .type=="Programmed" and .status=="True")' >/dev/null || fail 'Gateway not accepted/programmed'
  k get httproute -A -o json | jq -e '(.items|length>=8) and all(.items[]; (.status.parents|length>0) and all(.status.parents[]; any(.conditions[]; .type=="Accepted" and .status=="True") and any(.conditions[]; .type=="ResolvedRefs" and .status=="True")))' >/dev/null || fail 'HTTPRoute attachment/reference failure'
  jq -n --rawfile script "$HERE/probe.sh" '{apiVersion:"v1",kind:"ConfigMap",metadata:{name:"local-acceptance",namespace:"fastfood"},data:{"probe.sh":$script}}' | k apply -f - >/dev/null
  jq -n --arg image "$(image_ref probe)" '{name:"probe",image:$image,imagePullPolicy:"Never",command:["bash","/probe/probe.sh"],volumeMounts:[{name:"probe",mountPath:"/probe",readOnly:true},{name:"tmp",mountPath:"/tmp"}]}' > "$STATE/probe-container.json"
  echo '[{"name":"probe","configMap":{"name":"local-acceptance"}},{"name":"tmp","emptyDir":{"sizeLimit":"64Mi"}}]' > "$STATE/probe-volumes.json"
  make_job local-acceptance "$STATE/probe-container.json" "$STATE/probe-volumes.json" 600 "$STATE/probe-job.json"
  probe_job local-acceptance "$STATE/probe-job.json" 610
  https_verify
  jq -n --arg at "$(date -u +%FT%TZ)" --arg db "$DATABASE" --argjson offline "$OFFLINE" '{verifiedAt:$at,database:$db,offline:$offline,result:"passed"}' > "$STATE/validation/latest.json"
}
signature_test() {
  doctor; registry_up
  local folder="$STATE/signature-test" config subject digest key
  mkdir -p "$folder"; config="$folder/notation"
  printf 'Local signature rejection fixture\n' > "$folder/payload.txt"
  (cd "$folder"; oras push --plain-http "$REGISTRY/fixture/signatures:$(date +%s)" payload.txt --format json > result.json)
  digest="$(jq -r .digest "$folder/result.json")"; subject="$REGISTRY/fixture/signatures@$digest"
  for key in trusted wrong; do
    [[ -f "$config/localkeys/$key.fixture.key" ]] || NOTATION_CONFIG="$config" notation cert generate-test "$key.fixture" >/dev/null
    NOTATION_CONFIG="$config" notation cert add --type ca --store local "$config/localkeys/$key.fixture.crt" >/dev/null 2>&1 || :
  done
  jq -n --arg scope "$REGISTRY/fixture/signatures" '{version:"1.0",trustPolicies:[{name:"fixture",registryScopes:[$scope],signatureVerification:{level:"strict"},trustStores:["ca:local"],trustedIdentities:["x509.subject: CN=trusted.fixture,O=Notary,L=Seattle,ST=WA,C=US"]}]}' > "$folder/policy.json"
  NOTATION_CONFIG="$config" notation policy import --force "$folder/policy.json" >/dev/null
  if NOTATION_CONFIG="$config" notation verify --insecure-registry "$subject" > "$folder/unsigned.log" 2>&1; then fail 'Unsigned fixture unexpectedly accepted'; fi
  note 'PASS unsigned signature rejected'
  NOTATION_CONFIG="$config" notation sign --insecure-registry --key wrong.fixture "$subject" >/dev/null
  if NOTATION_CONFIG="$config" notation verify --insecure-registry "$subject" > "$folder/wrong.log" 2>&1; then fail 'Wrong signer unexpectedly accepted'; fi
  note 'PASS wrong signer rejected'
  NOTATION_CONFIG="$config" notation sign --insecure-registry --key trusted.fixture "$subject" >/dev/null
  NOTATION_CONFIG="$config" notation verify --insecure-registry "$subject" > "$folder/trusted.log" 2>&1
  note 'PASS trusted signature accepted'
}
seal_offline() {
  [[ "$OFFLINE" == false ]] || fail 'seal-offline refreshes the scanner database; run online'
  doctor; guard
  local service manifest file source
  : > "$STATE/offline-subjects.txt"
  while IFS= read -r service; do
    validate_release "$service"; manifest="$(release_path "$service")/release.json"
    oras manifest fetch --plain-http "$(jq -r .subject "$manifest")" >/dev/null
    jq -r .subject "$manifest" >> "$STATE/offline-subjects.txt"
  done < <(selected_releases)
  TRIVY_CACHE_DIR="$STATE/trivy" trivy image --download-db-only --skip-version-check > "$STATE/scanner-prepare.log" 2>&1
  # Keep exact charts, prepared archives, source configuration, release references and scanner age.
  : > "$STATE/offline-files.txt"
  while IFS= read -r -d '' file; do printf '%s  %s\n' "$(sha "$file")" "${file#"$ROOT"/}" >> "$STATE/offline-files.txt"; done < <(find "$HERE" "$STATE/vendor" -type f ! -name '*.pyc' -print0)
  for source in "$ROOT/src/chart" "$ROOT"/src/services/*/*/chart "$ROOT/infrastructure-dev/grafana/provisioning/dashboards/general"; do
    [[ -d "$source" ]] || continue
    while IFS= read -r -d '' file; do printf '%s  %s\n' "$(sha "$file")" "${file#"$ROOT"/}" >> "$STATE/offline-files.txt"; done < <(find "$source" -type f -print0)
  done
  printf '%s  %s\n' "$(sha "$STATE/prepared.json")" .local-demo/prepared.json >> "$STATE/offline-files.txt"
  printf '%s  %s\n' "$(sha "$STATE/build-bases.json")" .local-demo/build-bases.json >> "$STATE/offline-files.txt"
  jq -n --arg at "$(date -u +%FT%TZ)" --argjson epoch "$(date +%s)" --slurpfile db "$STATE/trivy/db/metadata.json" '{sealedAt:$at,sealedEpoch:$epoch,scanner:$db[0]}' > "$STATE/offline.json"
  note "Prepared artifacts sealed. Scanner UpdatedAt: $(jq -r .UpdatedAt "$STATE/trivy/db/metadata.json")"
}
offline_check() {
  [[ -f "$STATE/offline.json" && -f "$STATE/offline-files.txt" ]] || fail 'Offline bundle missing; prepare/build/up/seal-offline online first'
  (cd "$ROOT"; shasum -a 256 -c "$STATE/offline-files.txt" >/dev/null) || fail 'Offline artifact missing/changed; reseal online'
  local service manifest record archive age updated
  [[ -f "$STATE/trivy/db/metadata.json" ]] || fail 'Offline scanner database missing'
  updated="$(jq -r '.UpdatedAt|sub("\\.[0-9]+Z$";"Z")' "$STATE/trivy/db/metadata.json")"
  age="$(jq -n --arg updated "$updated" '((now-($updated|fromdateiso8601))/86400)')"
  note "Scanner DB age: $age days (never hidden/refreshed offline)"
  jq -en --argjson age "$age" '$age<=7' >/dev/null || fail 'Scanner database older than 7 days; refresh/reseal online'
  while IFS= read -r record; do archive="$STATE/images/$(jq -r .archive <<< "$record")"; [[ -f "$archive" ]] || fail "Missing prepared archive: $(jq -r .image <<< "$record")"; done < <(jq -c '.images[]' "$STATE/prepared.json")
  : > "$STATE/current-subjects.txt"
  while IFS= read -r service; do
    validate_release "$service"; manifest="$(release_path "$service")/release.json"
    jq -r .subject "$manifest" >> "$STATE/current-subjects.txt"
    oras manifest fetch --plain-http "$(jq -r .subject "$manifest")" >/dev/null
  done < <(selected_releases)
  cmp "$STATE/current-subjects.txt" "$STATE/offline-subjects.txt" >/dev/null || fail 'Known-good digests changed; reseal online'
  local base
  while IFS= read -r base; do
    [[ "$(oras resolve --plain-http "$(jq -r .target <<< "$base")")" == "$(jq -r .digest <<< "$base")" ]] || fail 'Prepared build base changed/missing'
  done < <(jq -c '.[]' "$STATE/build-bases.json")
}
offline_unblock() {
  [[ -f "$STATE/offline-firewall.json" ]] || return 0
  guard
  [[ "$(jq -r .owner "$STATE/offline-firewall.json")" == "$OWNER" ]] || fail 'Foreign isolation ownership record'
  local node binary parent
  while IFS= read -r node; do
    nodes | grep -Fxq "$node" || fail 'Isolation node no longer owned'
    for binary in iptables ip6tables; do
      for parent in OUTPUT FORWARD; do docker exec "$node" "$binary" -w 5 -D "$parent" -j FFLOCAL_OFFLINE >/dev/null 2>&1 || :; done
      docker exec "$node" "$binary" -w 5 -F FFLOCAL_OFFLINE >/dev/null 2>&1 || :
      docker exec "$node" "$binary" -w 5 -X FFLOCAL_OFFLINE >/dev/null 2>&1 || :
    done
  done < <(jq -r '.nodes[]' "$STATE/offline-firewall.json")
  rm "$STATE/offline-firewall.json"
  note 'Removed only temporary task-owned node egress rules.'
}
offline_rehearsal() {
  doctor; guard; OFFLINE=true; offline_check
  [[ ! -f "$STATE/offline-firewall.json" ]] || fail 'Run offline-unblock to recover previous isolation first'
  local node binary parent cidr subnets
  # Preflight ALL chains before recording ownership or modifying any rules.
  while IFS= read -r node; do for binary in iptables ip6tables; do
    if docker exec "$node" "$binary" -S FFLOCAL_OFFLINE >/dev/null 2>&1; then fail 'Refusing pre-existing isolation chain'; fi
  done; done < <(nodes)
  nodes | jq -Rn --arg owner "$OWNER" '{owner:$owner,nodes:[inputs]}' > "$STATE/offline-firewall.json"
  trap 'offline_unblock; cleanup' EXIT
  subnets="$(docker network inspect kind | jq -r '.[0].IPAM.Config[].Subnet|select(contains(":")|not)')"
  while IFS= read -r node; do
    for binary in iptables ip6tables; do
      docker exec "$node" "$binary" -N FFLOCAL_OFFLINE
      docker exec "$node" "$binary" -A FFLOCAL_OFFLINE -m conntrack --ctstate ESTABLISHED,RELATED -j RETURN
      if [[ "$binary" == iptables ]]; then
        for cidr in 127.0.0.0/8 10.244.0.0/16 10.96.0.0/12 $subnets; do docker exec "$node" "$binary" -A FFLOCAL_OFFLINE -d "$cidr" -j RETURN; done
      else for cidr in ::1/128 fc00::/7; do docker exec "$node" "$binary" -A FFLOCAL_OFFLINE -d "$cidr" -j RETURN; done; fi
      docker exec "$node" "$binary" -A FFLOCAL_OFFLINE -j REJECT
      for parent in OUTPUT FORWARD; do docker exec "$node" "$binary" -I "$parent" 1 -j FFLOCAL_OFFLINE; done
    done
  done < <(nodes)
  jq -n --arg image "$(image_ref probe)" '{name:"egress",image:$image,imagePullPolicy:"Never",command:["bash","-c","if nc -z -w 3 1.1.1.1 443; then echo Egress-unexpectedly-open; exit 1; else echo PASS-public-egress-blocked; fi"]}' > "$STATE/egress-container.json"
  echo '[]' > "$STATE/egress-volumes.json"
  make_job local-offline-egress "$STATE/egress-container.json" "$STATE/egress-volumes.json" 30 "$STATE/egress-job.json"
  probe_job local-offline-egress "$STATE/egress-job.json" 40
  deploy
  k -n fastfood rollout restart deployment >/dev/null
  k -n fastfood rollout status deployment --timeout=300s >/dev/null
  verify
  offline_unblock
  trap cleanup EXIT
  note 'PASS prepared deployment/restart and order/telemetry acceptance with public node/pod egress blocked. Workstation networking unchanged.'
}

builder_isolate() {
  local node="buildx_buildkit_${BUILDER}0" binary cidr
  [[ ! -f "$STATE/builder-firewall.json" ]] || fail 'Recover prior builder isolation with offline-unblock first'
  for binary in iptables ip6tables; do
    if docker exec "$node" "$binary" -S FFLOCAL_BUILD_OFFLINE >/dev/null 2>&1; then fail 'Refusing existing builder firewall chain'; fi
  done
  jq -n --arg owner "$OWNER" --arg id "$(docker inspect --format '{{.Id}}' "$node")" '{owner:$owner,container:$id}' > "$STATE/builder-firewall.json"
  for binary in iptables ip6tables; do
    docker exec "$node" "$binary" -N FFLOCAL_BUILD_OFFLINE
    if [[ "$binary" == iptables ]]; then
      for cidr in 127.0.0.0/8 10.0.0.0/8 172.16.0.0/12 192.168.0.0/16; do docker exec "$node" "$binary" -A FFLOCAL_BUILD_OFFLINE -d "$cidr" -j RETURN; done
    else for cidr in ::1/128 fc00::/7; do docker exec "$node" "$binary" -A FFLOCAL_BUILD_OFFLINE -d "$cidr" -j RETURN; done; fi
    docker exec "$node" "$binary" -A FFLOCAL_BUILD_OFFLINE -j REJECT
    docker exec "$node" "$binary" -I OUTPUT 1 -j FFLOCAL_BUILD_OFFLINE
    docker exec "$node" "$binary" -I FORWARD 1 -j FFLOCAL_BUILD_OFFLINE
  done
  docker exec "$node" sh -c 'if nc -z -w 3 1.1.1.1 443; then exit 1; else echo PASS-builder-public-egress-blocked; fi' || fail 'Builder public egress unexpectedly open'
}
builder_unblock() {
  [[ -f "$STATE/builder-firewall.json" ]] || return 0
  local node="buildx_buildkit_${BUILDER}0" binary parent
  [[ "$(jq -r .owner "$STATE/builder-firewall.json")" == "$OWNER" && "$(docker inspect --format '{{.Id}}' "$node")" == "$(jq -r .container "$STATE/builder-firewall.json")" ]] || fail 'Builder isolation identity mismatch'
  for binary in iptables ip6tables; do
    for parent in OUTPUT FORWARD; do docker exec "$node" "$binary" -D "$parent" -j FFLOCAL_BUILD_OFFLINE >/dev/null 2>&1 || :; done
    docker exec "$node" "$binary" -F FFLOCAL_BUILD_OFFLINE >/dev/null 2>&1 || :
    docker exec "$node" "$binary" -X FFLOCAL_BUILD_OFFLINE >/dev/null 2>&1 || :
  done
  rm "$STATE/builder-firewall.json"
}
