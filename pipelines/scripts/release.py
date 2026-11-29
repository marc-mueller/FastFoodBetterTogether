#!/usr/bin/env python3
"""Small FastFood release contract. No dependency on an external pipeline repository."""
import argparse
import datetime as dt
import hashlib
import json
import os
import re
import subprocess
from pathlib import Path

DIGEST = re.compile(r"sha256:[a-f0-9]{64}\Z")

def require(condition, message):
    if not condition:
        raise ValueError(message)

def read(path):
    return json.loads(Path(path).read_text())

def write(path, value):
    Path(path).write_text(json.dumps(value, indent=2) + "\n")

def digest(value):
    require(isinstance(value, str) and DIGEST.fullmatch(value), "Invalid immutable digest")
    return value

def sha(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()

def run(*args):
    return subprocess.check_output(args, text=True)

def scan_gate(report, subject, exceptions, today=None):
    today = today or dt.date.today()
    require(report.get("SchemaVersion") == 2 and report.get("ArtifactName") == subject, "Missing scan or wrong scanned subject")
    require(report.get("ArtifactType") == "container_image" and isinstance(report.get("Metadata"), dict), "Malformed image scan")
    digest(report["Metadata"].get("ImageID"))
    require(isinstance(report.get("Results"), list) and len(report["Results"]) > 0, "Missing scanner results")
    allowed = set()
    for item in exceptions:
        start, end = dt.date.fromisoformat(item["reviewed"]), dt.date.fromisoformat(item["expires"])
        require(item.get("owner") and item.get("reason") and start <= today <= end and (end-start).days <= 30, "Expired, unowned or overlong scan exception")
        # Exceptions are exact-subject + vulnerability + package, never global ignore-unfixed.
        allowed.add((item["subject"], item["id"], item["package"]))
    for result in report["Results"]:
        require(isinstance(result, dict) and result.get("Target") and result.get("Class") in ("os-pkgs", "lang-pkgs") and result.get("Type"), "Malformed scanner result")
        for vuln in result.get("Vulnerabilities", []) or []:
            require(all(k in vuln for k in ("VulnerabilityID", "PkgName", "Severity")), "Malformed vulnerability")
            if vuln["Severity"] in ("HIGH", "CRITICAL"):
                require((subject, vuln["VulnerabilityID"], vuln["PkgName"]) in allowed, f"Blocked {vuln['VulnerabilityID']} ({vuln['PkgName']})")

def registry_run(subject, *args):
    fixture = os.environ.get("FASTFOOD_FIXTURE_REGISTRY", "")
    if fixture:
        require(re.fullmatch(r"127\.0\.0\.1:[0-9]+", fixture) and subject.startswith(fixture + "/"), "HTTP fixture exception must target its exact loopback registry")
        args = (*args, "--plain-http")
    return run(*args)

def attestations(subject, out):
    # Read the immutable index, then every attestation manifest/blob. Validate the in-toto
    # subject against its platform manifest, not against the containing index digest.
    repository, index_digest = subject.split("@")
    raw = run("docker", "buildx", "imagetools", "inspect", subject, "--raw")
    require("sha256:" + hashlib.sha256(raw.encode().rstrip(b'\n')).hexdigest() == index_digest or
            "sha256:" + hashlib.sha256(raw.encode()).hexdigest() == index_digest, "Registry index digest mismatch")
    index = json.loads(raw)
    manifests = index.get("manifests", [])
    platforms = [m for m in manifests if m.get("platform", {}).get("os") not in (None, "unknown")]
    require(platforms, "Candidate is missing platform manifests/attestations")
    found = []
    for platform in platforms:
        target = digest(platform["digest"])
        refs = [m for m in manifests if m.get("annotations", {}).get("vnd.docker.reference.digest") == target and
                m.get("annotations", {}).get("vnd.docker.reference.type") == "attestation-manifest"]
        require(refs, f"Missing attestations for {target}")
        predicates = set()
        for ref in refs:
            manifest = json.loads(run("docker", "buildx", "imagetools", "inspect", repository + "@" + digest(ref["digest"]), "--raw"))
            for layer in manifest.get("layers", []):
                # oras fetches registry blobs through Docker's existing credential store.
                blob = registry_run(subject, "oras", "blob", "fetch", "--output", "-", repository + "@" + digest(layer["digest"]))
                require("sha256:" + hashlib.sha256(blob.encode()).hexdigest() == layer["digest"], "Attestation blob digest mismatch")
                statement = json.loads(blob)
                require(statement.get("_type") in ("https://in-toto.io/Statement/v0.1", "https://in-toto.io/Statement/v1"), "Invalid attestation statement")
                require(any(s.get("digest", {}).get("sha256") == target[7:] for s in statement.get("subject", [])), "Attestation subject mismatch")
                kind = statement.get("predicateType", "")
                predicate = statement.get("predicate", {})
                if kind == "https://spdx.dev/Document":
                    require(predicate.get("spdxVersion") and predicate.get("SPDXID") and predicate.get("packages"), "Empty SBOM")
                    predicates.add("sbom")
                if kind.startswith("https://slsa.dev/provenance/"):
                    require(predicate.get("buildType") or predicate.get("buildDefinition", {}).get("buildType"), "Empty provenance")
                    predicates.add("provenance")
                file = out / (layer["digest"][7:] + ".json")
                file.write_text(blob)
                found.append({"platformDigest": target, "manifest": ref["digest"], "blob": layer["digest"], "predicateType": kind, "file": file.name})
        require(predicates == {"sbom", "provenance"}, f"Incomplete SBOM/provenance for {target}")
    write(out / "index.json", index)
    return found, [{"digest": m["digest"], "platform": m["platform"]} for m in platforms]

def candidate(args):
    out = Path(args.output)
    out.mkdir(parents=True, exist_ok=True)
    build = read(args.metadata)
    image_digest = digest(build.get("containerimage.digest"))
    require(re.fullmatch(r"[a-f0-9]{40,64}", args.commit), "Invalid source commit")
    require(args.run.isdecimal() and args.pipeline.isdecimal(), "Producer pipeline/run must be explicit")
    subject = args.repository + "@" + image_digest
    refs, platforms = attestations(subject, out)
    catalog = read(Path(__file__).resolve().parents[2] / "src/build/images.json")
    expected = {suite["id"] for suite in catalog[args.repository.split("/")[-1]]["suites"]}
    test_evidence = {"policy": "build-only migration; no independent test suite"}
    if expected:
        receipts = read(args.tests)
        matching = {name: value for name, value in receipts.items() if expected <= {p.split("/")[0] for p in value["files"]}}
        require(len(matching) == 1 and all(v["run"].startswith(args.run + "-") for v in matching.values()), "Missing/stale expected suite evidence")
        test_evidence = matching
    write(out / "release.json", {"schemaVersion": 1, "state": "candidate", "repository": args.repository,
        "digest": image_digest, "subject": subject, "sourceCommit": args.commit,
        "producer": {"pipeline": args.pipeline, "run": args.run}, "platforms": platforms,
        "attestations": refs, "testEvidence": test_evidence, "buildMetadataSha256": sha(args.metadata)})

def scan(args):
    path = Path(args.release)
    manifest = read(path)
    require(manifest["state"] == "candidate", "Only candidates can enter the scan gate")
    reports, failures = [], []
    for platform in manifest["platforms"]:
        definition = platform["platform"]
        name = "/".join(definition[k] for k in ("os", "architecture", "variant") if definition.get(k))
        report = path.parent / ("scan-" + name.replace("/", "-") + ".json")
        result = subprocess.run(["trivy", "image", "--platform", name, "--scanners", "vuln", "--ignore-unfixed=false",
            "--format", "json", "--exit-code", "0", "--output", str(report), manifest["subject"]], check=False)
        try:
            require(result.returncode == 0, f"Scanner error on {name}: {result.returncode}")
            scan_gate(read(report), manifest["subject"], read(args.exceptions))
            reports.append({"platform": name, "file": report.name, "sha256": sha(report)})
        except (ValueError, KeyError, OSError) as error:
            failures.append(str(error))
    require(reports and not failures, "; ".join(failures) or "Missing scan platforms")
    manifest["scan"] = {"reports": reports, "policy": "HIGH,CRITICAL; exceptions <=30 days; includes unfixed"}
    manifest["state"] = "scanned"
    write(path, manifest)

def validate_manifest(manifest, run_id, pipeline, commit, required):
    require(manifest.get("schemaVersion") == 1 and manifest.get("state") in ("scanned", "approved"), "Unapproved release evidence")
    require(manifest.get("producer") == {"run": run_id, "pipeline": pipeline} and manifest.get("sourceCommit") == commit, "Wrong producer/run/source")
    require(manifest.get("subject") == manifest.get("repository", "") + "@" + digest(manifest.get("digest")), "Release subject mismatch")
    require(manifest.get("scan") and manifest.get("attestations") and manifest.get("testEvidence"), "Missing release gates")
    if required:
        require(manifest["state"] == "approved" and manifest.get("signature", {}).get("subject") == manifest["subject"], "Missing verified signature receipt")
    return manifest

def verify_release_files(directory, manifest):
    for report in manifest["scan"]["reports"]:
        require(Path(report["file"]).name == report["file"], "Invalid scan evidence path")
        require(sha(directory / report["file"]) == report["sha256"], "Scan evidence checksum mismatch")
        data = read(directory / report["file"])
        require(data.get("ArtifactName") == manifest["subject"], "Scan evidence subject mismatch")
    require(len(manifest["scan"]["reports"]) == len(manifest["platforms"]), "Missing platform scan reports")
    for attestation in manifest["attestations"]:
        require(Path(attestation["file"]).name == attestation["file"], "Invalid attestation evidence path")
        require("sha256:" + sha(directory / attestation["file"]) == attestation["blob"], "Attestation evidence checksum mismatch")
    for artifact, receipt in manifest["testEvidence"].items():
        if not isinstance(receipt, dict): continue # Explicit build-only migration policy
        require(Path(artifact).name == artifact, "Invalid test artifact name")
        for filename, expected_hash in receipt["files"].items():
            require(not Path(filename).is_absolute() and ".." not in Path(filename).parts, "Invalid test evidence path")
            require(sha(directory.parent.parent / (artifact + "-raw") / filename) == expected_hash, "Test evidence checksum mismatch")

def resolve(args):
    root = Path(args.directory)
    names = [(args.service, "imageDigest")]
    if args.service == "orderservice": names.append(("orderservice-actors", "actorsImageDigest"))
    if args.service == "financeservice": names.append(("financeservice-dbdeployment", "dbDeployImageDigest"))
    for name, variable in names:
        manifest = validate_manifest(read(root / name / "release.json"), args.run, args.pipeline, args.commit, args.mode == "required")
        verify_release_files(root / name, manifest)
        print(f"##vso[task.setvariable variable={variable}]{manifest['digest']}")

def images(documents):
    result = set()
    def walk(node):
        if isinstance(node, dict):
            for key, value in node.items():
                if key in ("containers", "initContainers", "ephemeralContainers"):
                    for container in value:
                        result.add(container["image"])
                else: walk(value)
        elif isinstance(node, list):
            for item in node: walk(item)
    for document in documents: walk(document)
    return result

def subjects(args):
    import yaml
    rendered = images(yaml.safe_load_all(Path(args.rendered).read_text()))
    require(rendered, "No rendered workload images")
    manifests = [read(path) for path in Path(args.directory).glob("*/release.json")]
    approved = {m["subject"] for m in manifests}
    # Third-party infrastructure images require their own reviewed exact-digest allowlist.
    external = set(read(args.external))
    for image in sorted(rendered):
        require("@" in image and DIGEST.fullmatch(image.rsplit("@", 1)[1]), f"Deployment requires a digest: {image}")
        require(image in approved or image in external, f"Rendered subject has no release evidence: {image}")
    Path(args.output).write_text("".join(i + "\n" for i in sorted(rendered)))
    write(str(args.output) + ".all.json", sorted(rendered))
    external_platforms = {}
    for image in sorted(rendered & external):
        raw = run("docker", "buildx", "imagetools", "inspect", image, "--raw")
        expected_digest = image.split("@")[1]
        require(expected_digest in ("sha256:" + hashlib.sha256(raw.encode()).hexdigest(),
            "sha256:" + hashlib.sha256(raw.encode().rstrip(b"\n")).hexdigest()), "External image digest mismatch")
        index = json.loads(raw)
        external_platforms[image] = [expected_digest] + [digest(m["digest"]) for m in index.get("manifests", [])
            if m.get("platform", {}).get("os") not in (None, "unknown")]
    write(str(args.output) + ".external.json", external_platforms)

def deployed(args):
    expected = set(read(args.expected))
    pods = read(args.pods)["items"]
    seen = set()
    manifests = [read(path) for path in Path(args.directory).glob("*/release.json")]
    allowed = {m["subject"]: {m["digest"], *(p["digest"] for p in m["platforms"])} for m in manifests}
    external_file = Path(str(args.expected).replace(".all.json", ".external.json"))
    if external_file.exists():
        allowed.update({subject: set(values) for subject, values in read(external_file).items()})
    for pod in pods:
        spec = pod["spec"]
        statuses = {s["name"]: s for key in ("containerStatuses", "initContainerStatuses") for s in pod.get("status", {}).get(key, [])}
        for container in spec.get("containers", []) + spec.get("initContainers", []):
            image = container["image"]
            if image not in expected:
                if container["name"] == "daprd": continue # injected by Dapr, outside chart subjects
                if pod.get("status", {}).get("phase") == "Succeeded": continue # retained historical migration Job
                raise ValueError(f"Unexpected deployed workload image: {image}")
            seen.add(image)
            status = statuses.get(container["name"], {})
            match = re.search(r"sha256:[a-f0-9]{64}$", status.get("imageID", ""))
            identity = match.group() if match else ""
            require(identity in allowed.get(image, {image.split("@")[-1]}), f"Runtime digest mismatch/unavailable for {image}: {identity}")
    require(expected <= seen, f"Missing deployed subjects: {expected-seen}")

def main():
    parser = argparse.ArgumentParser()
    sub = parser.add_subparsers(dest="command", required=True)
    for name, options in {
        "candidate": "metadata repository commit run pipeline output tests",
        "scan": "release exceptions",
        "resolve": "directory service run pipeline commit mode",
        "subjects": "rendered directory external output",
        "deployed": "pods expected directory",
    }.items():
        command = sub.add_parser(name)
        for option in options.split(): command.add_argument("--" + option, required=True)
    args = parser.parse_args()
    try: globals()[args.command](args)
    except (ValueError, KeyError, OSError, subprocess.CalledProcessError) as error:
        parser.exit(1, f"Release rejected: {error}\n")

if __name__ == "__main__": main()
