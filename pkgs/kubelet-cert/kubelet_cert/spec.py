"""Load and check the spec JSON that tells kubelet-cert what to issue."""

import ipaddress
import json
import re
from dataclasses import dataclass

AUTHS = ("bootstrap", "kubelet")
NAME_RE = re.compile(r"^[a-z0-9]([-a-z0-9]{0,61}[a-z0-9])?$")
DURATION_RE = re.compile(r"^(?:(\d+)h)?(?:(\d+)m)?(?:(\d+)s)?$")


class SpecError(ValueError):
    pass


@dataclass(frozen=True)
class CertEntry:
    name: str
    auth: str
    common_name: str
    organizations: tuple[str, ...]
    dns_names: tuple[str, ...]
    ip_addresses: tuple[str, ...]
    usages: tuple[str, ...]


@dataclass(frozen=True)
class Spec:
    node: str
    server: str
    ca_file: str
    dir: str
    token_file: str
    namespace: str
    issuer: str
    key_size: int
    duration: str
    renew_fraction: float
    timeout_seconds: int
    certs: tuple[CertEntry, ...]


def parse_duration(text: str) -> int:
    """Seconds in a duration such as "30m", "1h" or "2h30m" (units h, m, s only)."""
    m = DURATION_RE.match(text or "")
    if not text or not m:
        raise SpecError(f"bad duration {text!r}: use h, m and s units, e.g. 1h30m")
    h, mi, s = (int(g or 0) for g in m.groups())
    total = h * 3600 + mi * 60 + s
    if total <= 0:
        raise SpecError(f"duration {text!r} must be positive")
    return total


def _get(d: dict, key: str, kind, where: str):
    if key not in d:
        raise SpecError(f"{where}: missing {key!r}")
    value = d[key]
    if not isinstance(value, kind) or isinstance(value, bool):
        raise SpecError(f"{where}: {key!r} has the wrong type")
    return value


def _strs(d: dict, key: str, where: str) -> tuple[str, ...]:
    value = _get(d, key, list, where)
    if not all(isinstance(v, str) and v for v in value):
        raise SpecError(f"{where}: {key!r} must be a list of non-empty strings")
    return tuple(value)


def _entry(d: dict, i: int) -> CertEntry:
    where = f"certs[{i}]"
    if not isinstance(d, dict):
        raise SpecError(f"{where}: must be an object")
    e = CertEntry(
        name=_get(d, "name", str, where),
        auth=_get(d, "auth", str, where),
        common_name=_get(d, "commonName", str, where),
        organizations=_strs(d, "organizations", where),
        dns_names=_strs(d, "dnsNames", where),
        ip_addresses=_strs(d, "ipAddresses", where),
        usages=_strs(d, "usages", where),
    )
    if not NAME_RE.match(e.name):
        raise SpecError(f"{where}: name {e.name!r} is not a DNS-1123 label")
    if e.auth not in AUTHS:
        raise SpecError(f"{where}: auth must be one of {', '.join(AUTHS)}")
    if not e.common_name or not e.usages:
        raise SpecError(f"{where}: commonName and usages must not be empty")
    for ip in e.ip_addresses:
        try:
            ipaddress.ip_address(ip)
        except ValueError:
            raise SpecError(f"{where}: {ip!r} is not an IP address") from None
    return e


def parse_spec(d: dict) -> Spec:
    """Build a Spec from decoded JSON; raise SpecError on any bad field."""
    if not isinstance(d, dict):
        raise SpecError("spec: must be a JSON object")
    where = "spec"
    certs = _get(d, "certs", list, where)
    spec = Spec(
        node=_get(d, "node", str, where),
        server=_get(d, "server", str, where),
        ca_file=_get(d, "caFile", str, where),
        dir=_get(d, "dir", str, where),
        token_file=_get(d, "tokenFile", str, where),
        namespace=_get(d, "namespace", str, where),
        issuer=_get(d, "issuer", str, where),
        key_size=_get(d, "keySize", int, where),
        duration=_get(d, "duration", str, where),
        renew_fraction=float(_get(d, "renewFraction", (int, float), where)),
        timeout_seconds=_get(d, "timeoutSeconds", int, where),
        certs=tuple(_entry(c, i) for i, c in enumerate(certs)),
    )
    if not NAME_RE.match(spec.node):
        raise SpecError(f"spec: node {spec.node!r} is not a DNS-1123 label")
    if not spec.server.startswith("https://"):
        raise SpecError("spec: server must be an https:// URL")
    if spec.key_size < 2048:
        raise SpecError("spec: keySize must be at least 2048")
    if not 0 < spec.renew_fraction < 1:
        raise SpecError("spec: renewFraction must be between 0 and 1")
    if spec.timeout_seconds <= 0:
        raise SpecError("spec: timeoutSeconds must be positive")
    parse_duration(spec.duration)
    names = [c.name for c in spec.certs]
    if not names or len(set(names)) != len(names):
        raise SpecError("spec: certs must be non-empty with unique names")
    return spec


def load_spec(path: str) -> Spec:
    with open(path) as f:
        try:
            return parse_spec(json.load(f))
        except json.JSONDecodeError as e:
            raise SpecError(f"{path}: not valid JSON: {e}") from None
