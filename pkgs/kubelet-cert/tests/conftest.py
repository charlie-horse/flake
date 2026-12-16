import base64
import ipaddress
from datetime import UTC, datetime, timedelta

import pytest
from cryptography import x509
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import ec, rsa
from cryptography.x509.oid import NameOID

from kubelet_cert.spec import parse_spec

NOW = datetime(2026, 12, 16, 12, 0, tzinfo=UTC)


def spec_dict(tmp_path) -> dict:
    return {
        "node": "nether",
        "server": "https://kube-api.example.ts.net:6443",
        "caFile": "/run/secrets/pki/ca.pem",
        "dir": str(tmp_path),
        "tokenFile": str(tmp_path / "bootstrap-token"),
        "namespace": "cluster-pki",
        "issuer": "k8s-ca",
        "keySize": 2048,
        "duration": "720h",
        "renewFraction": 0.34,
        "timeoutSeconds": 300,
        "certs": [
            {
                "name": "kubelet",
                "auth": "bootstrap",
                "commonName": "system:node:nether",
                "organizations": ["system:nodes"],
                "dnsNames": ["localhost", "nether", "nether.x.ts.net"],
                "ipAddresses": ["100.1.2.3", "127.0.0.1"],
                "usages": ["digital signature", "key encipherment", "server auth", "client auth"],
            },
            {
                "name": "kube-proxy",
                "auth": "kubelet",
                "commonName": "system:kube-proxy",
                "organizations": ["system:node-proxier"],
                "dnsNames": [],
                "ipAddresses": [],
                "usages": ["digital signature", "key encipherment", "client auth"],
            },
        ],
    }


class CA:
    """A throwaway CA that signs leaf certs for tests."""

    def __init__(self):
        self.key = ec.generate_private_key(ec.SECP256R1())
        self.name = x509.Name([x509.NameAttribute(NameOID.COMMON_NAME, "test CA")])

    def sign(self, key, cn, orgs=(), dns=(), ips=(), start=NOW - timedelta(days=1), days=30) -> x509.Certificate:
        subject = x509.Name(
            [x509.NameAttribute(NameOID.ORGANIZATION_NAME, o) for o in orgs]
            + [x509.NameAttribute(NameOID.COMMON_NAME, cn)]
        )
        b = (
            x509.CertificateBuilder()
            .subject_name(subject)
            .issuer_name(self.name)
            .public_key(key.public_key())
            .serial_number(x509.random_serial_number())
            .not_valid_before(start)
            .not_valid_after(start + timedelta(days=days))
        )
        sans = [x509.DNSName(d) for d in dns] + [x509.IPAddress(ipaddress.ip_address(i)) for i in ips]
        if sans:
            b = b.add_extension(x509.SubjectAlternativeName(sans), False)
        return b.sign(self.key, hashes.SHA256())

    def sign_entry(self, key, entry, **kw) -> x509.Certificate:
        kw = {"orgs": entry.organizations, "dns": entry.dns_names, "ips": entry.ip_addresses, **kw}
        return self.sign(key, kw.pop("cn", entry.common_name), **kw)

    def sign_csr(self, csr_pem: bytes) -> bytes:
        """Sign a CSR like cert-manager's CA issuer: return leaf + CA PEM."""
        csr = x509.load_pem_x509_csr(csr_pem)
        b = (
            x509.CertificateBuilder()
            .subject_name(csr.subject)
            .issuer_name(self.name)
            .public_key(csr.public_key())
            .serial_number(x509.random_serial_number())
            .not_valid_before(NOW - timedelta(minutes=1))
            .not_valid_after(NOW + timedelta(days=30))
        )
        for ext in csr.extensions:
            b = b.add_extension(ext.value, ext.critical)
        return pem(b.sign(self.key, hashes.SHA256()))


def pem(cert: x509.Certificate) -> bytes:
    return cert.public_bytes(serialization.Encoding.PEM)


def rsa_key():
    return rsa.generate_private_key(65537, 2048)


def write_pair(directory, name, cert, key):
    (directory / f"{name}.pem").write_bytes(pem(cert))
    (directory / f"{name}-key.pem").write_bytes(
        key.private_bytes(
            serialization.Encoding.PEM, serialization.PrivateFormat.TraditionalOpenSSL, serialization.NoEncryption()
        )
    )


def b64(data: bytes) -> str:
    return base64.b64encode(data).decode()


@pytest.fixture(scope="session")
def ca() -> CA:
    return CA()


@pytest.fixture(scope="session")
def key():
    return rsa_key()


@pytest.fixture
def spec(tmp_path):
    return parse_spec(spec_dict(tmp_path))
