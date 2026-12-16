"""Keys, CSRs, and checks on certificates against a spec entry."""

import ipaddress
from datetime import datetime

from cryptography import x509
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import rsa
from cryptography.x509.oid import NameOID

from .spec import CertEntry


def new_key(size: int) -> rsa.RSAPrivateKey:
    return rsa.generate_private_key(public_exponent=65537, key_size=size)


def key_pem(key: rsa.RSAPrivateKey) -> bytes:
    """The key as a PKCS#1 ("BEGIN RSA PRIVATE KEY") PEM."""
    return key.private_bytes(
        serialization.Encoding.PEM, serialization.PrivateFormat.TraditionalOpenSSL, serialization.NoEncryption()
    )


def make_csr(key: rsa.RSAPrivateKey, entry: CertEntry) -> bytes:
    """A PEM CSR with the entry's CN, O and SANs (no SAN extension when there are none)."""
    subject = x509.Name(
        [x509.NameAttribute(NameOID.ORGANIZATION_NAME, o) for o in entry.organizations]
        + [x509.NameAttribute(NameOID.COMMON_NAME, entry.common_name)]
    )
    b = x509.CertificateSigningRequestBuilder().subject_name(subject)
    sans = [x509.DNSName(d) for d in entry.dns_names] + [
        x509.IPAddress(ipaddress.ip_address(i)) for i in entry.ip_addresses
    ]
    if sans:
        b = b.add_extension(x509.SubjectAlternativeName(sans), critical=False)
    return b.sign(key, hashes.SHA256()).public_bytes(serialization.Encoding.PEM)


def _identity(subject: x509.Name, san: x509.SubjectAlternativeName | None) -> tuple:
    cn = [str(a.value) for a in subject.get_attributes_for_oid(NameOID.COMMON_NAME)]
    orgs = [str(a.value) for a in subject.get_attributes_for_oid(NameOID.ORGANIZATION_NAME)]
    dns = san.get_values_for_type(x509.DNSName) if san else []
    ips = [str(i) for i in san.get_values_for_type(x509.IPAddress)] if san else []
    return (cn, sorted(set(orgs)), sorted(set(dns)), sorted(set(ips)))


def entry_identity(entry: CertEntry) -> tuple:
    ips = {str(ipaddress.ip_address(i)) for i in entry.ip_addresses}
    return ([entry.common_name], sorted(set(entry.organizations)), sorted(set(entry.dns_names)), sorted(ips))


def cert_identity(cert: x509.Certificate) -> tuple:
    try:
        san = cert.extensions.get_extension_for_class(x509.SubjectAlternativeName).value
    except x509.ExtensionNotFound:
        san = None
    return _identity(cert.subject, san)


def same_key(cert: x509.Certificate, key) -> bool:
    fmt = (serialization.Encoding.DER, serialization.PublicFormat.SubjectPublicKeyInfo)
    return cert.public_key().public_bytes(*fmt) == key.public_key().public_bytes(*fmt)


def load_pair(cert_path: str, key_path: str) -> tuple[x509.Certificate, object] | None:
    """The leaf cert and key from the two files, or None if either is missing or unreadable."""
    try:
        with open(cert_path, "rb") as f:
            cert = x509.load_pem_x509_certificates(f.read())[0]
        with open(key_path, "rb") as f:
            key = serialization.load_pem_private_key(f.read(), password=None)
    except (OSError, ValueError, IndexError):
        return None
    return cert, key


def renewal_reason(cert_path: str, key_path: str, entry: CertEntry, now: datetime, renew_fraction: float) -> str | None:
    """Why the files need a new cert, or None if they are still good."""
    pair = load_pair(cert_path, key_path)
    if pair is None:
        return "cert or key missing or unreadable"
    cert, key = pair
    if not same_key(cert, key):
        return "key does not match cert"
    start, end = cert.not_valid_before_utc, cert.not_valid_after_utc
    if now >= end:
        return "cert expired"
    if end - now < (end - start) * renew_fraction:
        return "cert is due for renewal"
    if cert_identity(cert) != entry_identity(entry):
        return "cert subject or SANs differ from the spec"
    return None


def needs_new(cert_path: str, key_path: str, entry: CertEntry, now: datetime, renew_fraction: float) -> bool:
    return renewal_reason(cert_path, key_path, entry, now, renew_fraction) is not None


def usable_pair(cert_path: str, key_path: str, now: datetime) -> bool:
    """True if the files hold a matching cert and key and the cert is within its validity."""
    pair = load_pair(cert_path, key_path)
    if pair is None:
        return False
    cert, key = pair
    return same_key(cert, key) and cert.not_valid_before_utc <= now < cert.not_valid_after_utc


def check_issued(pem: bytes, key, entry: CertEntry) -> x509.Certificate:
    """The leaf of an issued chain; raise ValueError if it doesn't fit the key or entry."""
    chain = x509.load_pem_x509_certificates(pem)
    leaf = chain[0]
    if not same_key(leaf, key):
        raise ValueError("issued cert does not match the new key")
    if cert_identity(leaf) != entry_identity(entry):
        raise ValueError(f"issued cert identity {cert_identity(leaf)} differs from the spec")
    return leaf
