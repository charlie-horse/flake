"""kubelet-cert: request this node's certs from cert-manager and install them."""

import argparse
import os
import re
import sys
import tempfile
from dataclasses import dataclass
from datetime import UTC, datetime

from . import certs, kube, store
from .spec import CertEntry, Spec, SpecError, load_spec

TOKEN_RE = re.compile(r"^[a-z0-9]{6}\.[a-z0-9]{16}$")
DOCS = "docs/pki.md#kubelet-bootstrap"


class CertError(RuntimeError):
    pass


@dataclass(frozen=True)
class Auth:
    """How to log in: a bootstrap token, or the kubelet (cert path, key path)."""

    token: str | None = None
    cert: tuple[str, str] | None = None


def log(msg: str) -> None:
    print(f"kubelet-cert: {msg}", file=sys.stderr, flush=True)


def read_token(path: str) -> str | None:
    """The token in `path`, or None if the file is missing; CertError if malformed."""
    try:
        with open(path) as f:
            token = f.read().strip()
    except FileNotFoundError:
        return None
    if not TOKEN_RE.match(token):
        raise CertError(f"{path} does not hold a bootstrap token (<6 chars>.<16 chars>)")
    return token


def choose_auth(spec: Spec, entry: CertEntry, now: datetime) -> Auth:
    kubelet = store.paths(spec.dir, "kubelet")
    if certs.usable_pair(*kubelet, now):
        return Auth(cert=kubelet)
    if entry.auth == "kubelet":
        raise CertError(f"{entry.name} needs a valid kubelet cert in {spec.dir}; issue the kubelet cert first")
    token = read_token(spec.token_file)
    if token is None:
        raise CertError(
            f"no valid kubelet cert and no bootstrap token in {spec.token_file}; "
            f"create one with kubelet-bootstrap-token (see {DOCS})"
        )
    return Auth(token=token)


def issue(spec: Spec, entry: CertEntry, auth: Auth, run: kube.Runner) -> None:
    """Request a new cert for `entry` and install it with its new key."""
    key = certs.new_key(spec.key_size)
    manifest = kube.certificate_request(spec, entry, certs.make_csr(key, entry))
    tmp_parent = os.environ.get("RUNTIME_DIRECTORY") or spec.dir
    with tempfile.TemporaryDirectory(dir=tmp_parent) as tmp:
        path = os.path.join(tmp, "kubeconfig")
        kube.write_kubeconfig(path, kube.kubeconfig(spec.server, spec.ca_file, token=auth.token, cert=auth.cert))
        name = kube.create_request(run, path, manifest)
        log(f"{entry.name}: created CertificateRequest {spec.namespace}/{name}, waiting for it to be issued")
        pem = kube.wait_for_cert(run, path, spec.namespace, name, spec.timeout_seconds)
    try:
        leaf = certs.check_issued(pem, key, entry)
    except ValueError as e:
        raise CertError(f"{entry.name}: {e}") from None
    store.install(spec.dir, entry.name, certs.key_pem(key), pem)
    log(f"{entry.name}: installed {leaf.subject.rfc4514_string()}, valid until {leaf.not_valid_after_utc:%Y-%m-%dT%H:%M:%SZ}, request {name}")


def ensure(spec: Spec, entry: CertEntry, run: kube.Runner, now: datetime) -> None:
    """Issue a new cert for `entry` if it needs one."""
    cert_path, key_path = store.paths(spec.dir, entry.name)
    reason = certs.renewal_reason(cert_path, key_path, entry, now, spec.renew_fraction)
    if reason is None:
        cert, _ = certs.load_pair(cert_path, key_path)
        log(f"{entry.name}: ok, valid until {cert.not_valid_after_utc:%Y-%m-%dT%H:%M:%SZ}")
        return
    log(f"{entry.name}: {reason}; requesting a new cert")
    auth = choose_auth(spec, entry, now)
    issue(spec, entry, auth, run)
    if auth.token is not None and entry.name == "kubelet":
        os.remove(spec.token_file)
        log(f"removed the used bootstrap token {spec.token_file}")


def run(spec: Spec, run_kubectl: kube.Runner = kube.run_kubectl) -> None:
    store.ensure_dir(spec.dir)
    for entry in spec.certs:
        ensure(spec, entry, run_kubectl, datetime.now(UTC))


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(prog="kubelet-cert", description="Request and install this node's certs.")
    ap.add_argument("--spec", required=True, help="path to the spec JSON")
    args = ap.parse_args(argv)
    try:
        run(load_spec(args.spec))
    except (OSError, SpecError, CertError, kube.KubeError) as e:
        log(f"error: {e}")
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
