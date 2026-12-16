"""kubelet-bootstrap-token: create a short-lived bootstrap token for one node."""

import argparse
import json
import secrets
import string
import sys
from datetime import UTC, datetime, timedelta

from . import kube
from .spec import NAME_RE, SpecError, parse_duration

ALPHABET = string.ascii_lowercase + string.digits
DEFAULT_PREFIX = "system:bootstrappers:neurosis"


def random_id(length: int) -> str:
    return "".join(secrets.choice(ALPHABET) for _ in range(length))


def bootstrap_token_secret(
    node: str, token_id: str, token_secret: str, now: datetime, ttl: timedelta, prefix: str = DEFAULT_PREFIX
) -> dict:
    """The kube-system Secret that makes `<token_id>.<token_secret>` a bootstrap token for `node`."""
    expiration = (now + ttl).astimezone(UTC).replace(microsecond=0)
    return {
        "apiVersion": "v1",
        "kind": "Secret",
        "type": "bootstrap.kubernetes.io/token",
        "metadata": {
            "name": f"bootstrap-token-{token_id}",
            "namespace": "kube-system",
            "labels": {kube.NODE_LABEL: node},
        },
        "stringData": {
            "token-id": token_id,
            "token-secret": token_secret,
            "expiration": expiration.strftime("%Y-%m-%dT%H:%M:%SZ"),
            "usage-bootstrap-authentication": "true",
            "auth-extra-groups": f"{prefix}:{node}",
            "description": f"kubelet-cert bootstrap for {node}",
        },
    }


def main(argv: list[str] | None = None, run: kube.Runner = kube.run_kubectl) -> int:
    ap = argparse.ArgumentParser(
        prog="kubelet-bootstrap-token",
        description="Create a bootstrap token for NODE and print it. Uses kubectl with $KUBECONFIG.",
    )
    ap.add_argument("node")
    ap.add_argument("--ttl", default="1h", help="lifetime, e.g. 30m, 1h, 2h30m (default 1h)")
    ap.add_argument("--group-prefix", default=DEFAULT_PREFIX)
    args = ap.parse_args(argv)
    if not NAME_RE.match(args.node):
        ap.error(f"{args.node!r} is not a DNS-1123 label")
    try:
        ttl = timedelta(seconds=parse_duration(args.ttl))
    except SpecError as e:
        ap.error(str(e))
    token_id, token_secret = random_id(6), random_id(16)
    secret = bootstrap_token_secret(args.node, token_id, token_secret, datetime.now(UTC), ttl, args.group_prefix)
    try:
        run(["create", "-f", "-", "-o", "name"], json.dumps(secret).encode())
    except kube.KubeError as e:
        print(f"kubelet-bootstrap-token: error: {e}", file=sys.stderr)
        return 1
    print(f"{token_id}.{token_secret}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
