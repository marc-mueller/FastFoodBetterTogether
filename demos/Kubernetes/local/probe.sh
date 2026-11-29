#!/usr/bin/env bash
set -euo pipefail
request() { local url="$1"; shift; curl --fail --silent --show-error --connect-timeout 3 --max-time 15 "$url" "$@"; }
post() { request "$1" -H 'Content-Type: application/json' -d "$2"; }
wait_json() {
  local label="$1" url="$2" filter="$3" attempt value
  for attempt in {1..60}; do
    if value="$(request "$url" 2>/dev/null)" && jq -e "$filter" <<< "$value" >/dev/null 2>&1; then printf '%s\n' "$value"; return; fi
    sleep 2
  done
  echo "Timed out: $label" >&2; return 1
}
new_uuid() { cat /proc/sys/kernel/random/uuid; }
request http://frontendselfservicepos.fastfood:8080/api/products | jq -e 'length>0 and .[0].price>0' >/dev/null
for kind in orderstate orderactor orderworkflow; do
  order="$(new_uuid)"; item="$(new_uuid)"; product="$(new_uuid)"
  prefix="http://orderservice.fastfood:8080/api/$kind"
  [[ "$kind" != orderstate ]] || prefix=http://frontendselfservicepos.fastfood:8080/api/order
  post "$prefix/createOrder" "$(jq -n --arg id "$order" '{id:$id,type:0}')" >/dev/null
  wait_json "$kind creation" "$prefix/$order" ".id==\"$order\"" >/dev/null
  post "$prefix/addItem/$order" "$(jq -n --arg id "$item" --arg product "$product" '{id:$id,productId:$product,quantity:1,itemPrice:6.99,productDescription:"Local kind rehearsal burger"}')" >/dev/null
  wait_json "$kind item" "$prefix/$order" "any(.items[]; .id==\"$item\")" >/dev/null
  post "$prefix/confirmOrder/$order" '{}' >/dev/null
  wait_json "$kind confirmation" "$prefix/$order" '.state==1 or .state=="Confirmed"' >/dev/null
  post "$prefix/confirmpayment/$order" '{}' >/dev/null
  kitchen=http://frontendkitchenmonitor.fastfood:8080/api/kitchenwork
  wait_json "$kind kitchen pubsub" "$kitchen/pendingitems" "any(.[]; .orderId==\"$order\")" >/dev/null
  post "$kitchen/itemfinished/$item" '{}' >/dev/null
  wait_json "$kind prepared" "$prefix/$order" '.state==4 or .state=="Prepared"' >/dev/null
  wait_json "$kind finance pubsub" "http://financeservice.fastfood:8080/api/orderfinance/$order" ".id==\"$order\" or .orderId==\"$order\"" >/dev/null
  if [[ "$kind" == orderstate ]]; then wait_json 'status frontend' "http://frontendcustomerorderstatus.fastfood:8080/api/order/$order" ".id==\"$order\"" >/dev/null; fi
  post "http://orderservice.fastfood:8080/api/$kind/setOrderServed/$order" '{}' >/dev/null
  wait_json "$kind served" "$prefix/$order" '.state==6 or .state=="Closed"' >/dev/null
  printf 'PASS %s: order, kitchen, finance, prepared, served: %s\n' "$kind" "$order"
done
trace="$(new_uuid | tr -d '-')"; span="${trace:0:16}"; now="$(date +%s)000000000"
payload="$(jq -n --arg trace "$trace" --arg span "$span" --arg now "$now" '{resourceSpans:[{resource:{attributes:[{key:"service.name",value:{stringValue:"FastFood.LocalProbe"}}]},scopeSpans:[{scope:{name:"local-demo"},spans:[{traceId:$trace,spanId:$span,name:"local-kind-acceptance",kind:2,startTimeUnixNano:$now,endTimeUnixNano:$now}]}]}]}')"
post http://otel-collector.observability:4318/v1/traces "$payload" >/dev/null
wait_json 'trace retrieval' "http://tempo.observability:3200/api/traces/$trace" 'tostring|contains("local-kind-acceptance")' >/dev/null
wait_json 'application metrics' 'http://prometheus.observability:9090/api/v1/query?query=http_server_request_duration_seconds_count' '.data.result|length>0' >/dev/null
wait_json 'application logs' 'http://loki.observability:3100/loki/api/v1/query_range?query=%7Bservice_name%3D~%22.%2B%22%7D&limit=10' '.data.result|length>0' >/dev/null
wait_json 'application traces' 'http://tempo.observability:3200/api/search?tags=service.name%3DOrderService' '.traces|length>0' >/dev/null
for source in prometheus-metrics loki-logs tempo-traces; do
  request "http://grafana.observability:3000/api/datasources/uid/$source" | jq -e --arg uid "$source" '.uid==$uid' >/dev/null
done
printf 'PASS application metrics/logs/traces and Grafana datasources; probe trace %s\n' "$trace"
