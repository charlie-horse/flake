import json
import re
from datetime import timedelta

import pytest

from conftest import NOW
from kubelet_cert import token
from kubelet_cert.cli import TOKEN_RE


def test_bootstrap_token_secret():
    s = token.bootstrap_token_secret("nether", "abc123", "0123456789abcdef", NOW, timedelta(hours=1))
    assert s == {
        "apiVersion": "v1",
        "kind": "Secret",
        "type": "bootstrap.kubernetes.io/token",
        "metadata": {"name": "bootstrap-token-abc123", "namespace": "kube-system", "labels": {"pki.neurosis/node": "nether"}},
        "stringData": {
            "token-id": "abc123",
            "token-secret": "0123456789abcdef",
            "expiration": "2026-12-16T13:00:00Z",
            "usage-bootstrap-authentication": "true",
            "auth-extra-groups": "system:bootstrappers:neurosis:nether",
            "description": "kubelet-cert bootstrap for nether",
        },
    }


def test_bootstrap_token_secret_prefix():
    s = token.bootstrap_token_secret("n1", "abc123", "0123456789abcdef", NOW, timedelta(minutes=30), "system:bootstrappers:x")
    assert s["stringData"]["auth-extra-groups"] == "system:bootstrappers:x:n1"
    assert s["stringData"]["expiration"] == "2026-12-16T12:30:00Z"


def test_main_prints_only_token(capsys):
    seen = []

    def run(args, stdin):
        seen.append((args, json.loads(stdin)))
        return b"secret/bootstrap-token-xxxxxx created\n"

    assert token.main(["nether", "--ttl", "2h30m"], run=run) == 0
    out = capsys.readouterr().out
    assert TOKEN_RE.match(out.strip()) and out.count("\n") == 1
    args, secret = seen[0]
    assert args[:3] == ["create", "-f", "-"]
    tid, tsecret = out.strip().split(".")
    assert secret["metadata"]["name"] == f"bootstrap-token-{tid}"
    assert secret["stringData"]["token-secret"] == tsecret


@pytest.mark.parametrize("argv", [["Nether"], ["a_b"], ["nether", "--ttl", "1d"]])
def test_main_rejects(argv):
    with pytest.raises(SystemExit):
        token.main(argv, run=lambda a, s: pytest.fail("kubectl called"))


def test_random_id_alphabet():
    assert re.fullmatch(r"[a-z0-9]{16}", token.random_id(16))
