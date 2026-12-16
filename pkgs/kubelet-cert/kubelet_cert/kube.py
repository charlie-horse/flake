"""Kubeconfig files, CertificateRequest manifests and kubectl calls."""

import base64
import json
import os
import subprocess
import time
from collections.abc import Callable

from .spec import CertEntry, Spec

NODE_LABEL = "pki.neurosis/node"
CERT_LABEL = "pki.neurosis/bootstrap"
POLL_SECONDS = 2

# A runner takes kubectl arguments and stdin bytes and returns stdout bytes.
Runner = Callable[[list[str], bytes | None], bytes]


class KubeError(RuntimeError):
    pass


def run_kubectl(args: list[str], stdin: bytes | None = None) -> bytes:
    """Run kubectl; raise KubeError with its stderr when it fails."""
    p = subprocess.run(["kubectl", *args], input=stdin, capture_output=True)
    if p.returncode != 0:
        raise KubeError(f"kubectl failed: {p.stderr.decode().strip()}")
    return p.stdout


def kubeconfig(server: str, ca_file: str, *, token: str | None = None, cert: tuple[str, str] | None = None) -> dict:
    """A kubeconfig that logs in with a token or with a (cert path, key path) pair."""
    if (token is None) == (cert is None):
        raise ValueError("give exactly one of token or cert")
    user = {"token": token} if token is not None else {"client-certificate": cert[0], "client-key": cert[1]}
    return {
        "apiVersion": "v1",
        "kind": "Config",
        "clusters": [{"name": "k8s", "cluster": {"server": server, "certificate-authority": ca_file}}],
        "users": [{"name": "node", "user": user}],
        "contexts": [{"name": "node", "context": {"cluster": "k8s", "user": "node"}}],
        "current-context": "node",
    }


def write_kubeconfig(path: str, config: dict) -> None:
    fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
    with os.fdopen(fd, "w") as f:
        json.dump(config, f)


def certificate_request(spec: Spec, entry: CertEntry, csr_pem: bytes) -> dict:
    return {
        "apiVersion": "cert-manager.io/v1",
        "kind": "CertificateRequest",
        "metadata": {
            "generateName": f"{entry.name}-{spec.node}-",
            "namespace": spec.namespace,
            "labels": {NODE_LABEL: spec.node, CERT_LABEL: entry.name},
        },
        "spec": {
            "request": base64.b64encode(csr_pem).decode(),
            "issuerRef": {"group": "cert-manager.io", "kind": "Issuer", "name": spec.issuer},
            "duration": spec.duration,
            "usages": list(entry.usages),
            "isCA": False,
        },
    }


def create_request(run: Runner, kubeconfig_path: str, manifest: dict) -> str:
    """Create the CertificateRequest and return its generated name."""
    out = run(["--kubeconfig", kubeconfig_path, "create", "-f", "-", "-o", "json"], json.dumps(manifest).encode())
    return json.loads(out)["metadata"]["name"]


def request_result(obj: dict) -> bytes | None:
    """The issued PEM if the request is done, None if pending; KubeError if it failed."""
    status = obj.get("status") or {}
    conds = {c.get("type"): c for c in status.get("conditions") or []}
    for kind in ("Denied", "InvalidRequest"):
        c = conds.get(kind)
        if c and c.get("status") == "True":
            raise KubeError(f"request {kind.lower()}: {c.get('message', '')}")
    ready = conds.get("Ready")
    if ready and ready.get("status") == "False" and ready.get("reason") == "Failed":
        raise KubeError(f"request failed: {ready.get('message', '')}")
    if ready and ready.get("status") == "True" and status.get("certificate"):
        return base64.b64decode(status["certificate"])
    return None


def wait_for_cert(
    run: Runner,
    kubeconfig_path: str,
    namespace: str,
    name: str,
    timeout: float,
    clock: Callable[[], float] = time.monotonic,
    sleep: Callable[[float], None] = time.sleep,
) -> bytes:
    """Poll the request until it is issued; raise KubeError on failure or timeout."""
    deadline = clock() + timeout
    args = ["--kubeconfig", kubeconfig_path, "-n", namespace, "get", "certificaterequest", name, "-o", "json"]
    while True:
        pem = request_result(json.loads(run(args, None)))
        if pem is not None:
            return pem
        if clock() >= deadline:
            raise KubeError(
                f"request {name} not issued after {timeout:g}s; it was probably not approved"
                " (no approver-policy CertificateRequestPolicy allows it)"
            )
        sleep(POLL_SECONDS)
