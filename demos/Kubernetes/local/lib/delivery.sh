# Local delivery is independent of pipelines/. Dockerfiles still enforce the
# repository's src/build/Evidence gates, including client and server test suites.
builder_up() {
  registry_up; ensure_image "$(image_ref buildkit)"
  printf '[registry."%s"]\n  http = true\n' "$REGISTRY" > "$STATE/buildkit.toml"
  if docker buildx inspect "$BUILDER" >/dev/null 2>&1; then
    [[ -f "$STATE/builder.json" ]] || fail 'Refusing existing unowned BuildKit builder'
    [[ "$(jq -r .owner "$STATE/builder.json")" == "$OWNER" && "$(docker inspect --format '{{.Id}}' "buildx_buildkit_${BUILDER}0")" == "$(jq -r .container "$STATE/builder.json")" ]] || fail 'Builder identity changed'
  else
    # Mirrors rewrite pulls, not pushes. Sharing the owned registry namespace
    # makes its loopback endpoint valid for BOTH operations without host networking.
    docker buildx create --name "$BUILDER" --driver docker-container --driver-opt "network=container:$REGISTRY_NAME" --driver-opt "image=$(image_ref buildkit)" --buildkitd-config "$STATE/buildkit.toml" >/dev/null
    docker buildx inspect "$BUILDER" --bootstrap > "$STATE/builder.log" 2>&1
    jq -n --arg owner "$OWNER" --arg container "$(docker inspect --format '{{.Id}}' "buildx_buildkit_${BUILDER}0")" '{owner:$owner,container:$container}' > "$STATE/builder.json"
  fi
}
builder_reset() {
  if docker buildx inspect "$BUILDER" >/dev/null 2>&1; then
    [[ -f "$STATE/builder.json" && "$(jq -r .owner "$STATE/builder.json")" == "$OWNER" ]] || fail 'Refusing unowned builder'
    [[ "$(docker inspect --format '{{.Id}}' "buildx_buildkit_${BUILDER}0")" == "$(jq -r .container "$STATE/builder.json")" ]] || fail 'Builder identity changed'
    docker buildx rm "$BUILDER" >/dev/null
  fi
  rm -f "$STATE/builder.json"
  note 'Owned builder removed; registry cache retained.'
}
cache_build() {
  local cache_args=() ref="$REGISTRY/$(jq -r .cache_repository "$STATE/proposed.json")/$BUILD_SERVICE:linux-$ARCH"
  [[ -z "${LOCAL_DEMO_CACHE_FAULT:-}" ]] || ref="$LOCAL_DEMO_CACHE_FAULT"
  case "$CACHE" in
    off) docker buildx build "$@"; return;;
    read) cache_args=(--cache-from "type=registry,ref=$ref");;
    registry|read-write) cache_args=(--cache-from "type=registry,ref=$ref" --cache-to "type=registry,ref=$ref,mode=max,ignore-error=true");;
  esac
  docker buildx build "${cache_args[@]}" "$@" && return 0
  note 'Cached build failed; retrying without cache. Dockerfile test gates remain mandatory.'
  docker buildx build "$@"
}
run_logged() {
  local logfile="$1" limit="$2"; shift 2
  local start pid code=0 now
  start="$(date +%s)"
  "$@" > "$logfile" 2>&1 & pid=$!
  while kill -0 "$pid" 2>/dev/null; do
    now="$(date +%s)"
    if (( now - start >= limit )); then kill "$pid" 2>/dev/null || :; wait "$pid" 2>/dev/null || :; fail "Timed out; retained $logfile"; fi
    sleep 1
  done
  wait "$pid" || code=$?
  ELAPSED=$(( $(date +%s) - start ))
  (( code == 0 )) || fail "Step failed ($code); raw failure evidence retained in $logfile"
}
scan_image() {
  local subject="$1" output="$2" platform="$3" options=()
  [[ "$subject" == "$REGISTRY/apps/"* ]] || fail 'Scanner subject outside local registry'
  if [[ "$OFFLINE" == true ]]; then options=(--skip-db-update --skip-java-db-update --offline-scan); fi
  TRIVY_CACHE_DIR="$STATE/trivy" trivy image --skip-version-check --platform "$platform" --scanners vuln --ignore-unfixed=false \
    --format json --exit-code 0 --output "$output" ${options[@]+"${options[@]}"} "$subject" || return 1
  # Exact local gate: HIGH/CRITICAL including unfixed. No implicit exceptions.
  jq -e --arg subject "$subject" '.SchemaVersion == 2 and .ArtifactName == $subject and .ArtifactType=="container_image" and (.Metadata.ImageID|test("^sha256:[a-f0-9]{64}$")) and (.Results|length>0) and all(.Results[]; .Target and .Type and (.Class|IN("os-pkgs","lang-pkgs"))) and all(.Results[].Vulnerabilities[]?; (.Severity != "HIGH" and .Severity != "CRITICAL"))' "$output" >/dev/null
}
collect_attestations() {
  local subject="$1" directory="$2" repository="${1%@*}" digest="${1##*@}" platform manifest blob predicate file
  mkdir -p "$directory"
  oras manifest fetch --plain-http "$subject" > "$directory/index.json"
  [[ "sha256:$(sha "$directory/index.json")" == "$digest" ]] || fail 'Registry index checksum mismatch'
  jq -e '[.manifests[]|select(.platform.os != "unknown" and .platform.os != null)]|length>0' "$directory/index.json" >/dev/null || fail 'Missing platform manifests'
  : > "$directory/attestations.jsonl"
  while IFS= read -r platform; do
    : > "$directory/predicates.txt"
    while IFS= read -r manifest; do
      oras manifest fetch --plain-http "$repository@$manifest" > "$directory/attestation-manifest.json"
      [[ "sha256:$(sha "$directory/attestation-manifest.json")" == "$manifest" ]] || fail 'Attestation manifest checksum mismatch'
      while IFS= read -r blob; do
        file="${blob#sha256:}.json"
        oras blob fetch --plain-http --output "$directory/$file" "$repository@$blob" >/dev/null
        [[ "sha256:$(sha "$directory/$file")" == "$blob" ]] || fail 'Attestation blob checksum mismatch'
        jq -e --arg digest "${platform#sha256:}" '._type|IN("https://in-toto.io/Statement/v0.1","https://in-toto.io/Statement/v1")' "$directory/$file" >/dev/null
        jq -e --arg digest "${platform#sha256:}" 'any(.subject[]; .digest.sha256==$digest)' "$directory/$file" >/dev/null || fail 'Attestation subject mismatch'
        predicate="$(jq -r .predicateType "$directory/$file")"
        case "$predicate" in
          https://spdx.dev/Document) jq -e '.predicate.spdxVersion and .predicate.SPDXID and (.predicate.packages|length>0)' "$directory/$file" >/dev/null; echo sbom >> "$directory/predicates.txt";;
          https://slsa.dev/provenance/*) jq -e '.predicate.buildType // .predicate.buildDefinition.buildType' "$directory/$file" >/dev/null; echo provenance >> "$directory/predicates.txt";;
        esac
        jq -n --arg platform "$platform" --arg manifest "$manifest" --arg blob "$blob" --arg predicate "$predicate" --arg file "$file" '{platformDigest:$platform,manifest:$manifest,blob:$blob,predicateType:$predicate,file:$file}' >> "$directory/attestations.jsonl"
      done < <(jq -r '.layers[].digest' "$directory/attestation-manifest.json")
    done < <(jq -r --arg platform "$platform" '.manifests[]|select(.annotations["vnd.docker.reference.digest"]==$platform and .annotations["vnd.docker.reference.type"]=="attestation-manifest")|.digest' "$directory/index.json")
    [[ "$(sort -u "$directory/predicates.txt")" == $'provenance\nsbom' ]] || fail 'Missing SBOM or provenance'
  done < <(jq -r '.manifests[]|select(.platform.os != "unknown" and .platform.os != null)|.digest' "$directory/index.json")
}
record_tests() {
  local service="$1" raw="$2" run_id="$3" target="$4" suite file files='{}'
  while IFS= read -r suite; do
    [[ -f "$raw/$suite/status.json" ]] || fail "Missing test evidence: $suite"
    jq -e --arg run "$run_id-local" '.run==$run and .exitCode==0' "$raw/$suite/status.json" >/dev/null || fail 'Failed/stale test evidence'
  done < <(jq -r --arg service "$service" '.[$service].suites[].id' "$ROOT/src/build/images.json")
  while IFS= read -r -d '' file; do
    files="$(jq --arg file "${file#"$raw"/}" --arg hash "$(sha "$file")" '.+{($file):$hash}' <<< "$files")"
  done < <(find "$raw" -type f -print0)
  jq -n --arg key "$service-tests" --arg run "$run_id-local" --argjson files "$files" '{($key):{run:$run,files:$files,gate:"src/build/Evidence verify and Dockerfile final test-gate"}}' > "$target"
}
build() {
  doctor; save_config; [[ "$OFFLINE" == false ]] || offline_check; builder_up
  [[ -f "$STATE/build-bases.json" ]] || fail 'Run prepare to mirror pinned build bases into the local registry first'
  if [[ "$OFFLINE" == true ]]; then
    trap 'builder_unblock; cleanup' EXIT
    builder_isolate
  fi
  local service run_id folder repo raw directory digest subject tests_count start tests_time gate_time image_time scan_time base_key runtime_version
  local build_args=() selected=()
  if [[ "$SERVICE" == all ]]; then
    while IFS= read -r service; do [[ "$DATABASE" != in-memory || "$service" != financeservice-dbdeployment ]] || continue; selected+=("$service"); done < <(jq -r 'keys[]' "$ROOT/src/build/images.json")
  else selected=("$SERVICE"); fi
  run_id="$(date +%s)$RANDOM"; folder="$STATE/runs/$run_id"; mkdir -p "$folder"
  git diff --binary HEAD > "$folder/source.diff"
  jq -n --arg commit "$(git rev-parse HEAD)" --arg diff "$(sha "$folder/source.diff")" --arg status "$(git status --porcelain)" '{commit:$commit,dirtyDiffSha256:$diff,status:$status}' > "$folder/source.json"
  [[ -f "$STATE/releases.json" ]] || echo '{}' > "$STATE/releases.json"
  for service in "${selected[@]}"; do
    BUILD_SERVICE="$service"; repo="$REGISTRY/apps/$service"; raw="$folder/$service-tests-raw"; directory="$folder/release-evidence/$service"
    note "Build/test/push/evidence/scan: $service; logs: $folder"
    base_key=aspnet; [[ "$service" != financeservice-dbdeployment ]] || base_key=aspnet-full
    runtime_version="$(jq -r --arg key "$base_key" '.[$key]|(.target|split(":")|last)+"@"+.digest' "$STATE/build-bases.json")"
    build_args=(--builder "$BUILDER" --file "$ROOT/src/$(jq -r --arg s "$service" '.[$s].dockerfile' "$ROOT/src/build/images.json")" --platform "linux/$ARCH" --build-arg "EVIDENCE_RUN_ID=$run_id-local" --progress plain --secret "id=nugetconfig,src=$ROOT/nuget.config"
      --build-arg "IMAGE_NET_SDK=$REGISTRY/build-base/sdk" --build-arg "IMAGE_NET_ASPNET=$REGISTRY/build-base/aspnet"
      --build-arg "IMAGE_NET_SDK_VERSION=11.0.100@$(jq -r '.sdk.digest' "$STATE/build-bases.json")"
      --build-arg "IMAGE_NET_ASPNET_VERSION=$runtime_version" --build-arg ASPNET_SUFFIX=
      --build-arg "IMAGE_NODE=$(jq -r '.nodejs|.target+"@"+.digest' "$STATE/build-bases.json")")
    # Keep the network-mode cache key identical to the rehearsed online build.
    # builder_isolate blocks public OUTPUT/FORWARD traffic, including RUN steps.
    tests_count="$(jq -r --arg s "$service" '.[$s].suites|length' "$ROOT/src/build/images.json")"; tests_time=0; gate_time=0
    mkdir -p "$directory"
    if (( tests_count > 0 )); then
      run_logged "$folder/$service-tests.log" 1800 cache_build "${build_args[@]}" --target test-results --provenance=false --sbom=false --output "type=local,dest=$raw" "$ROOT/src"; tests_time="$ELAPSED"
      run_logged "$folder/$service-gate.log" 1800 cache_build "${build_args[@]}" --target test-gate "$ROOT/src"; gate_time="$ELAPSED"
      record_tests "$service" "$raw" "$run_id" "$directory/tests.json"
    else echo '{"policy":"build-only migration; no independent test suite"}' > "$directory/tests.json"; fi
    run_logged "$folder/$service-build.log" 1800 cache_build "${build_args[@]}" --target final --provenance=mode=max "--sbom=generator=$REGISTRY/build-base/sbom@$(jq -r '.sbom.digest' "$STATE/build-bases.json")" --metadata-file "$folder/$service-metadata.json" --tag "$repo:candidate-$run_id" --push "$ROOT/src"; image_time="$ELAPSED"
    digest="$(jq -r '."containerimage.digest"' "$folder/$service-metadata.json")"; [[ "$digest" =~ ^sha256:[a-f0-9]{64}$ ]] || fail 'Invalid image digest'
    subject="$repo@$digest"; collect_attestations "$subject" "$directory"
    jq -n --arg repo "$repo" --arg digest "$digest" --arg subject "$subject" --arg commit "$(git rev-parse HEAD)" --arg run "$run_id" \
      --slurpfile index "$directory/index.json" --slurpfile attestations "$directory/attestations.jsonl" --slurpfile tests "$directory/tests.json" \
      --arg meta "$(sha "$folder/$service-metadata.json")" '{schemaVersion:1,state:"candidate",repository:$repo,digest:$digest,subject:$subject,sourceCommit:$commit,producer:{pipeline:"0",run:$run},platforms:[$index[0].manifests[]|select(.platform.os != "unknown" and .platform.os != null)|{digest,platform}],attestations:$attestations,testEvidence:$tests[0],buildMetadataSha256:$meta}' > "$directory/release.json"
    run_logged "$folder/$service-scan.log" 600 scan_image "$subject" "$directory/scan-linux-$ARCH.json" "linux/$ARCH"; scan_time="$ELAPSED"
    json_edit "$directory/release.json" --arg platform "linux/$ARCH" --arg file "scan-linux-$ARCH.json" --arg sha "$(sha "$directory/scan-linux-$ARCH.json")" '.state="scanned" | .scan={reports:[{platform:$platform,file:$file,sha256:$sha}],policy:"HIGH,CRITICAL; includes unfixed; no local exceptions"}'
    json_edit "$STATE/releases.json" --arg service "$service" --arg path "${directory#"$STATE"/}" '.[$service]=$path'
    jq -n --argjson tests "$tests_time" --argjson gate "$gate_time" --argjson image "$image_time" --argjson scan "$scan_time" '{testExportSeconds:$tests,testGateSeconds:$gate,imageSeconds:$image,scanSeconds:$scan}' > "$folder/$service-timings.json"
    note "$subject ($(jq -c . "$folder/$service-timings.json"))"
  done
  if [[ "$OFFLINE" == true ]]; then
    builder_unblock; trap cleanup EXIT
    # Advance the prepared release map only after every selected build has passed
    # the same gates. Scanner age and artifact checksums are never refreshed here.
    : > "$STATE/offline-subjects.next"
    while IFS= read -r service; do
      jq -r .subject "$(release_path "$service")/release.json" >> "$STATE/offline-subjects.next"
    done < <(selected_releases)
    mv "$STATE/offline-subjects.next" "$STATE/offline-subjects.txt"
  fi
}
selected_releases() {
  local service
  jq -r 'keys[]' "$ROOT/src/build/images.json" | while IFS= read -r service; do
    [[ "$DATABASE" != in-memory || "$service" != financeservice-dbdeployment ]] || continue
    printf '%s\n' "$service"
  done
}
release_path() {
  local relative
  relative="$(jq -er --arg service "$1" '.[$service]' "$STATE/releases.json")" || fail "No gated release for $1; build first"
  [[ "$relative" == runs/*/release-evidence/"$1" && "$relative" != *..* ]] || fail 'Invalid release evidence path'
  printf '%s/%s\n' "$STATE" "$relative"
}
validate_release() {
  local service="$1" directory manifest entry file expected artifact raw
  directory="$(release_path "$service")"; manifest="$directory/release.json"
  jq -e --arg repo "$REGISTRY/apps/$service" '(.schemaVersion==1) and (.state|IN("scanned","approved")) and (.repository==$repo) and (.digest|test("^sha256:[a-f0-9]{64}$")) and (.subject==(.repository+"@"+.digest)) and (.attestations|length>0) and (.testEvidence|length>0) and (.scan.reports|length>0)' "$manifest" >/dev/null || fail 'Invalid/incomplete release evidence'
  [[ "$(jq '.platforms|length' "$manifest")" == "$(jq '.scan.reports|length' "$manifest")" ]] || fail 'Missing platform scan reports'
  while IFS= read -r file; do
    [[ "$file" != */* && "$file" != *..* ]] || fail 'Unsafe scan evidence path'
    jq -e --arg subject "$(jq -r .subject "$manifest")" '.ArtifactName==$subject and .SchemaVersion==2 and (.Results|length>0)' "$directory/$file" >/dev/null || fail 'Scan evidence belongs to a different image'
  done < <(jq -r '.scan.reports[].file' "$manifest")
  while IFS= read -r entry; do
    file="$(jq -r .file <<< "$entry")"; [[ "$file" != */* && "$file" != *..* ]] || fail 'Unsafe evidence path'
    expected="$(jq -r '.sha256 // (.blob|ltrimstr("sha256:"))' <<< "$entry")"
    [[ -f "$directory/$file" && "$(sha "$directory/$file")" == "$expected" ]] || fail 'Evidence checksum mismatch'
  done < <(jq -c '.scan.reports[],.attestations[]' "$manifest")
  while IFS= read -r artifact; do
    raw="$(dirname "$(dirname "$directory")")/$artifact-raw"
    while IFS= read -r entry; do
      file="$(jq -r .key <<< "$entry")"; [[ "$file" != /* && "$file" != *..* ]] || fail 'Unsafe test evidence path'
      [[ -f "$raw/$file" && "$(sha "$raw/$file")" == "$(jq -r .value <<< "$entry")" ]] || fail 'Test evidence checksum mismatch'
    done < <(jq -c --arg artifact "$artifact" '.testEvidence[$artifact].files|to_entries[]' "$manifest")
  done < <(jq -r '.testEvidence|to_entries[]|select(.value|type=="object")|.key' "$manifest")
  if [[ "$VERIFY_MODE" == required ]]; then
    jq -e '.state=="approved" and .signature.subject==.subject' "$manifest" >/dev/null || fail 'Required signature receipt missing; deployment stopped'
  fi
}
verify_signatures() {
  [[ "$VERIFY_MODE" == required ]] || return 0
  [[ -f "$STATE/fixture/trust.json" ]] || fail 'Required mode needs explicit local fixture trust; never downgrading'
  local config="$STATE/fixture/verify" service subject
  mkdir -p "$config"
  local cert="$STATE/fixture/certificate.crt"
  jq '{version:"1.0",trustPolicies:[{name:"fastfood-local",registryScopes:.registryScopes,signatureVerification:{level:"strict"},trustStores:["ca:local"],trustedIdentities:[.identity]}]}' "$STATE/fixture/trust.json" > "$config/policy.json"
  NOTATION_CONFIG="$config" notation cert add --type ca --store local "$cert" >/dev/null 2>&1 || [[ -f "$config/truststore/x509/ca/local/certificate.crt" ]]
  NOTATION_CONFIG="$config" notation policy import --force "$config/policy.json" >/dev/null
  while IFS= read -r service; do
    subject="$(jq -r .subject "$(release_path "$service")/release.json")"
    NOTATION_CONFIG="$config" notation verify --insecure-registry "$subject" > "$config/$service-verification.log" 2>&1 || fail "Signature verification failed for $service; deployment stopped"
  done < <(selected_releases)
}
deploy() {
  guard; save_config; stage_charts
  [[ "$OFFLINE" == false ]] || offline_check
  local service directory key repo digest
  local overrides=()
  cp "$HERE/application.values.yaml" "$STATE/application.values.yaml"
  # Local values carry references only; credentials remain Kubernetes Secrets.
  yq -i ".daprenv.pubsub.type = \"$(jq -r .pubsub "$STATE/proposed.json")\"" "$STATE/application.values.yaml"
  while IFS= read -r service; do
    validate_release "$service"; directory="$(release_path "$service")"
    repo="$(jq -r .repository "$directory/release.json")"; digest="$(jq -r .digest "$directory/release.json")"
    key="$service"; [[ "$service" != orderservice-actors ]] || key=orderservice.orderserviceactors
    if [[ "$service" == financeservice-dbdeployment ]]; then overrides+=(--set-string "financeservice.image.dbdeployclirepository=$repo" --set-string "financeservice.image.dbDeployDigest=$digest")
    else overrides+=(--set-string "$key.image.repository=$repo" --set-string "$key.image.digest=$digest"); fi
  done < <(selected_releases)
  verify_signatures
  if [[ "$DATABASE" != in-memory ]]; then overrides+=(--set financeservice.database.useInMemoryDatabase=false --set financeservice.migration.enabled=true --set-string financeservice.database.existingSecret=finance-database); sql_ready; fi
  helm template fastfood "$STATE/charts/fastfood" -n fastfood -f "$STATE/application.values.yaml" ${overrides[@]+"${overrides[@]}"} > "$STATE/application-rendered.yaml"
  note 'Deploying gated immutable application digests'
  h upgrade --install fastfood "$STATE/charts/fastfood" -n fastfood -f "$STATE/application.values.yaml" ${overrides[@]+"${overrides[@]}"} --wait --timeout 10m > "$STATE/application-install.log" 2>&1 || fail 'Rollout/migration failed; retained application-install.log and Jobs. Database changes are not rolled back.'
  k -n fastfood rollout status deployment --timeout=300s >/dev/null
  image_identity
}
image_identity() {
  local pods="$STATE/pods-identity.json" service manifest subject allowed container reported resolved
  k -n fastfood get pods -l app.kubernetes.io/instance=fastfood -o json > "$pods"
  while IFS= read -r service; do
    [[ "$service" != financeservice-dbdeployment ]] || continue
    manifest="$(release_path "$service")/release.json"; subject="$(jq -r .subject "$manifest")"; allowed="$(jq '[.digest,.platforms[].digest]' "$manifest")"
    jq -e --arg subject "$subject" '[.items[]|select(.metadata.deletionTimestamp==null)|. as $pod|.spec.containers[]|select(.image==$subject)|. as $container|$pod.status.containerStatuses[]?|select(.name==$container.name)]|length>0 and all(.[]; .ready==true)' "$pods" >/dev/null || fail "Runtime readiness mismatch: $service"
    while IFS= read -r reported; do
      if jq -e --arg digest "${reported##*@}" 'index($digest)!=null' <<< "$allowed" >/dev/null; then continue; fi
      # CRI may report an older index for an identical platform image (only its
      # attestation index changed). Resolve it locally and require the exact
      # recorded platform manifest, never just a matching tag/config label.
      [[ "$reported" == "${subject%@*}@sha256:"* ]] || fail "Unexpected runtime registry identity: $service"
      resolved="$STATE/runtime-index.json"
      oras manifest fetch --plain-http "$reported" > "$resolved"
      [[ "sha256:$(sha "$resolved")" == "${reported##*@}" ]] || fail 'Runtime index checksum mismatch'
      jq -e --argjson allowed "$allowed" '[.manifests[]?|select(.platform.os!="unknown" and .platform.os!=null)|.digest]|length>0 and all(.[]; . as $digest|$allowed|index($digest)!=null)' "$resolved" >/dev/null || fail "Runtime image content mismatch: $service"
    done < <(jq -r --arg subject "$subject" '.items[]|select(.metadata.deletionTimestamp==null)|. as $pod|.spec.containers[]|select(.image==$subject)|. as $container|$pod.status.containerStatuses[]|select(.name==$container.name)|.imageID' "$pods")
  done < <(selected_releases)
  jq -e 'all(.items[]|select(.status.phase=="Running")|.spec.containers[]|select(.name!="daprd"); all(.volumeMounts[]?; .mountPath!="/var/run/secrets/kubernetes.io/serviceaccount"))' "$pods" >/dev/null || fail 'Application container exposes API credentials'
  note 'All seven application image identities, readiness and API-token isolation verified.'
}
cache_demo() {
  [[ "$SERVICE" != all && "$OFFLINE" == false ]] || fail 'Choose one service for the online measured cache demo'
  CACHE=registry; build; builder_reset; build
  # Unreachable local-only cache endpoint exercises cache failure without breaking
  # the application registry. Tests, scan and attestation gates still run.
  LOCAL_DEMO_CACHE_FAULT=127.0.0.1:1/cache/unavailable:fixture; build; unset LOCAL_DEMO_CACHE_FAULT
  note 'Three timing sets recorded: warm-up, fresh builder with registry cache, unavailable cache fallback. Inspect actual CACHED lines; no speedup is assumed.'
}
cache_purge() {
  [[ "$CONFIRM" == "$REGISTRY_NAME-cache" && "$SERVICE" != all ]] || fail "Choose --service and --confirm $REGISTRY_NAME-cache"
  doctor
  local repo="$REGISTRY/$(jq -r .cache_repository "$STATE/proposed.json")/$SERVICE" digest
  digest="$(oras resolve --plain-http "$repo:linux-$ARCH")"
  oras manifest delete --plain-http --force "$repo@$digest"
  note 'Selected cache manifest deleted. To reclaim unreferenced blobs, use the documented offline registry GC procedure.'
}
sign_fixture() {
  doctor; local old="$VERIFY_MODE" service directory subject config="$STATE/fixture/notation"
  VERIFY_MODE=off
  while IFS= read -r service; do validate_release "$service"; done < <(selected_releases)
  mkdir -p "$config"
  if [[ ! -f "$config/localkeys/fastfood.local.fixture.key" ]]; then NOTATION_CONFIG="$config" notation cert generate-test fastfood.local.fixture >/dev/null; fi
  cp "$config/localkeys/fastfood.local.fixture.crt" "$STATE/fixture/certificate.crt"
  : > "$STATE/fixture/scopes.txt"
  while IFS= read -r service; do
    directory="$(release_path "$service")"; subject="$(jq -r .subject "$directory/release.json")"
    NOTATION_CONFIG="$config" notation sign --insecure-registry --key fastfood.local.fixture "$subject" >/dev/null
    printf '%s\n' "${subject%@*}" >> "$STATE/fixture/scopes.txt"
    json_edit "$directory/release.json" --arg subject "$subject" '.state="approved" | .signature={subject:$subject,identity:"x509.subject: CN=fastfood.local.fixture,O=Notary,L=Seattle,ST=WA,C=US",policy:"strict"}'
  done < <(selected_releases)
  jq -Rn '[inputs]|{registryScopes:.,certificate:"certificate.crt",identity:"x509.subject: CN=fastfood.local.fixture,O=Notary,L=Seattle,ST=WA,C=US"}' < "$STATE/fixture/scopes.txt" > "$STATE/fixture/trust.json"
  VERIFY_MODE=required; verify_signatures; VERIFY_MODE="$old"
  note 'Isolated local fixture signed and strictly verified. Azure signing/trust is separate and untouched.'
}
