#!/usr/bin/env bash
# Isolated fixture keys are disposable and NEVER installed into production trust.
set -euo pipefail
root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)"
work="$(mktemp -d)"; name="ff-signature-$(date +%s)-$RANDOM"
cleanup() { docker rm -f "$name" >/dev/null 2>&1 || true; rm -rf -- "$work"; }
trap cleanup EXIT
python3 "$root/pipelines/scripts/install-tools.py" "$work/bin" notation oras
export PATH="$work/bin:$PATH" NOTATION_CONFIG="$work/notation" NOTATION_LIBEXEC="$work/libexec"
docker run -d --name "$name" -p 127.0.0.1::5000 registry:2.8.3 >/dev/null
port="$(docker port "$name" 5000/tcp | awk -F: '{print $NF}')"
registry="127.0.0.1:$port"
for attempt in {1..30}; do curl -fsS "http://$registry/v2/" >/dev/null 2>&1 && break; sleep 1; done
printf 'FastFood isolated unsigned fixture\n' > "$work/payload.txt"
(cd "$work" && oras push --plain-http "$registry/fixture:unsigned" payload.txt >/dev/null)
digest="$(oras resolve --plain-http "$registry/fixture:unsigned")"
subject="$registry/fixture@$digest"
notation cert generate-test trusted.fixture >/dev/null
notation cert generate-test wrong.fixture >/dev/null
notation cert add --type ca --store fixture "$NOTATION_CONFIG/localkeys/trusted.fixture.crt" >/dev/null
notation cert add --type ca --store fixture "$NOTATION_CONFIG/localkeys/wrong.fixture.crt" >/dev/null
python3 - "$registry/fixture" "$work/policy.json" <<'PY'
import json,sys
policy={'version':'1.0','trustPolicies':[{'name':'fixture','registryScopes':[sys.argv[1]],'signatureVerification':{'level':'strict'},'trustStores':['ca:fixture'],'trustedIdentities':['x509.subject: CN=trusted.fixture,O=Notary,L=Seattle,ST=WA,C=US']}]}
open(sys.argv[2],'w').write(json.dumps(policy))
PY
notation policy import "$work/policy.json" >/dev/null
reject() {
  if notation verify --insecure-registry "$subject" > "$work/verification.log" 2>&1; then
    echo "ERROR: accepted $1" >&2; exit 1
  fi
  echo "PASS: rejected $1"
}
reject unsigned
notation sign --insecure-registry --key wrong.fixture "$subject" >/dev/null
reject wrong-signer
notation sign --insecure-registry --key trusted.fixture "$subject" >/dev/null
notation verify --insecure-registry "$subject"
echo 'PASS: strict trusted signature accepted for the exact digest'

# Exercise the same isolated verification wrapper used by CD.
printf '%s\n' "$subject" > "$work/subjects.txt"
cp "$NOTATION_CONFIG/localkeys/trusted.fixture.crt" "$work/trust.crt"
python3 - "$registry/fixture" "$work/trust.json" <<'PYFIXTURE'
import json,sys
open(sys.argv[2],'w').write(json.dumps({'identity':'x509.subject: CN=trusted.fixture,O=Notary,L=Seattle,ST=WA,C=US','certificate':'trust.crt','registryScopes':[sys.argv[1]]}))
PYFIXTURE
FASTFOOD_FIXTURE_REGISTRY="$registry" bash "$root/pipelines/scripts/notation.sh" verify "$work/subjects.txt" "$work/trust.json" "$work/receipt.json"
python3 - "$work/receipt.json" "$subject" <<'PYFIXTURE'
import json,sys
assert json.load(open(sys.argv[1]))['verifiedSubjects']==[sys.argv[2]]
print('PASS: shared CD wrapper verifies the exact subject and writes its receipt')
PYFIXTURE
