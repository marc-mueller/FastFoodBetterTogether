#!/usr/bin/env bash
# Usage: notation.sh sign|verify subjects.txt trust.json receipt.json [versioned-key-id]
set -euo pipefail
mode="$1"; subjects="$2"; trust="$3"; receipt="$4"; key_id="${5:-}"
[[ "$mode" == sign || "$mode" == verify ]] || exit 2
fixture_registry="${FASTFOOD_FIXTURE_REGISTRY:-}"
if [[ -n "$fixture_registry" ]]; then
  [[ "$mode" == verify && "$fixture_registry" =~ ^127\.0\.0\.1:[0-9]+$ ]] || { echo 'HTTP is restricted to loopback verification fixtures.' >&2; exit 2; }
fi
scripts="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
work="$(mktemp -d)"
trap 'rm -rf -- "$work"' EXIT
export XDG_CONFIG_HOME="$work/config"
export NOTATION_CONFIG="$work/config/notation"
export NOTATION_LIBEXEC="$work/libexec"
export PATH="$work/bin:$PATH"
python3 "$scripts/install-tools.py" "$work/bin" notation
python3 - "$trust" "$subjects" "$work" <<'PY'
import json,os,pathlib,re,sys
trust_path, subjects_path, work = map(pathlib.Path,sys.argv[1:])
trust=json.loads(trust_path.read_text()); subjects=subjects_path.read_text().splitlines()
assert subjects and len(set(subjects)) == len(subjects), 'Missing/duplicate subjects'
assert trust['identity'].startswith('x509.subject: ') and '*' not in trust['identity'], 'Explicit signing identity required'
assert trust['registryScopes'] and all('*' not in s for s in trust['registryScopes']), 'Exact reviewed repository scopes required'
for subject in subjects:
    if os.environ.get('FASTFOOD_FIXTURE_REGISTRY'):
        assert subject.startswith(os.environ['FASTFOOD_FIXTURE_REGISTRY'] + '/'), 'Fixture cannot access non-loopback registry'
    assert re.fullmatch(r'[^\s@]+@sha256:[a-f0-9]{64}',subject), 'Immutable subject required'
    assert subject.split('@')[0] in trust['registryScopes'], 'Subject outside reviewed signing scope'
certificate=(trust_path.parent / trust['certificate']).resolve()
assert certificate.is_file(), 'Reviewed public signing certificate is not provisioned'
(work/'certificate.pem').write_bytes(certificate.read_bytes())
policy={'version':'1.0','trustPolicies':[{'name':'fastfood','registryScopes':trust['registryScopes'],
 'signatureVerification':{'level':'strict'},'trustStores':['ca:fastfood'], 'trustedIdentities':[trust['identity']]}]}
(work/'policy.json').write_text(json.dumps(policy))
PY
notation cert add --type ca --store fastfood "$work/certificate.pem"
notation policy import "$work/policy.json"
if [[ "$mode" == sign ]]; then
  [[ "$key_id" =~ ^https://[a-zA-Z0-9-]+\.vault\.azure\.net/keys/[a-zA-Z0-9-]+/[a-f0-9]{32}$ ]] || { echo 'A reviewed versioned Azure Key Vault key ID is required.' >&2; exit 2; }
  [[ "$(uname -s)-$(uname -m)" == Linux-x86_64 ]] || { echo 'Azure signing job requires Linux AMD64.' >&2; exit 2; }
  notation plugin install --url https://github.com/Azure/notation-azure-kv/releases/download/v1.2.1/notation-azure-kv_1.2.1_linux_amd64.tar.gz \
    --sha256sum 67c5ccaaf28dd44d2b6572684d84e344a02c2258af1d65ead3910b3156d3eaf5
fi
while IFS= read -r subject; do
  if [[ "$mode" == sign ]]; then
    notation sign --signature-format cose --id "$key_id" --plugin azure-kv \
      --plugin-config self_signed=true --plugin-config credential_type=azurecli "$subject"
  fi
  if [[ -n "$fixture_registry" ]]; then
    notation verify --insecure-registry "$subject"
  else
    notation verify "$subject" # strict policy: never retry with weaker trust
  fi
 done < "$subjects"
python3 - "$subjects" "$trust" "$receipt" <<'PY'
import datetime,hashlib,json,pathlib,sys
subjects,trust,receipt=map(pathlib.Path,sys.argv[1:]); t=json.loads(trust.read_text())
receipt.write_text(json.dumps({'verifiedSubjects':subjects.read_text().splitlines(),'identity':t['identity'],
 'policy':'strict','certificateSha256':hashlib.sha256((trust.parent/t['certificate']).read_bytes()).hexdigest(),
 'verifiedAt':datetime.datetime.now(datetime.timezone.utc).isoformat()},indent=2)+'\n')
PY
