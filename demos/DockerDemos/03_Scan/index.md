# Scan Finance with Trivy

From the repository root, build the local Finance demo image and scan it.

```bash
bash demos/DockerDemos/03_Scan/run.sh
```

The script prints the local image ID and writes `vulnerabilities.json` and
`sbom.spdx.json` under the timestamped report directory it prints. Trivy
inventories the image once. The SPDX bill of materials and the HIGH/CRITICAL
vulnerability check use that same report. An unfixed finding at either severity
also fails the check. After the image passes, the script checks the lab
Dockerfile for HIGH/CRITICAL misconfigurations.

To apply the same vulnerability check to the image you exercised in the
hardening walkthrough, run these commands from the repository root.

```bash
bash demos/DockerDemos/run.sh runtime
bash demos/DockerDemos/run.sh scan
```

FastFood CI scans each platform of an immutable registry digest. The release
workflow verifies the attached SBOM and provenance and, for trusted releases,
signs and verifies that digest. CI records any approved exception against the
specific digest, package and vulnerability. See the
[release workflow](../../../docs/delivery/pipelines.md).

Docker Scout offers an optional second opinion on the standalone scan image.
With an authenticated Docker account, run:

```bash
bash demos/DockerDemos/03_Scan/run-dockerscout.sh
```
