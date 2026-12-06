#!/usr/bin/env python3
"""Create an opt-in self-signed DSH TLS certificate; never change trust or settings."""
import argparse
import ipaddress
import os
from pathlib import Path
import secrets
import stat
import subprocess
import tempfile


OPENSSL = "/usr/bin/openssl"
PRIVATE_NETWORKS = tuple(ipaddress.ip_network(cidr) for cidr in ("10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16"))


def private_ipv4(value):
    try:
        address = ipaddress.IPv4Address(value)
    except ipaddress.AddressValueError:
        raise argparse.ArgumentTypeError("expected a literal private IPv4 address") from None
    if not any(address in network for network in PRIVATE_NETWORKS):
        raise argparse.ArgumentTypeError("expected an RFC 1918 address")
    return str(address)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("address", type=private_ipv4, nargs="+", help="private IPv4 addresses clients will use")
    parser.add_argument("--home", type=Path, default=Path.home() / "Library/Application Support/Safarier/dsh",
                        help="existing Safarier DSH data directory")
    args = parser.parse_args()
    home = args.home
    metadata = home.lstat()
    if not stat.S_ISDIR(metadata.st_mode) or metadata.st_uid != os.getuid() or metadata.st_mode & 0o022:
        parser.error("DSH home must be a user-owned directory, not writable by group/others or a symlink")

    addresses = ["127.0.0.1", *dict.fromkeys(args.address)]
    sans = ", ".join(["DNS:localhost", *(f"IP:{address}" for address in addresses)])
    request_config = """[req]
prompt = no
distinguished_name = subject
[subject]
CN = Safarier DSH
"""
    ca_config = """[req]
prompt = no
distinguished_name = subject
x509_extensions = ca
[subject]
CN = Safarier DSH Local CA
[ca]
basicConstraints = critical,CA:TRUE,pathlen:0
keyUsage = critical,keyCertSign,cRLSign
subjectKeyIdentifier = hash
"""
    server_extensions = f"""
[server]
subjectAltName = {sans}
basicConstraints = critical,CA:FALSE
keyUsage = critical,digitalSignature,keyEncipherment
extendedKeyUsage = serverAuth
authorityKeyIdentifier = keyid,issuer
"""
    destination = home / "tls"
    try:
        destination.mkdir(mode=0o700)
    except FileExistsError:
        parser.error(f"{destination} already exists; move it to a private backup before rotating")
    certificate, key, ca = (destination / name for name in ("cert.pem", "key.pem", "ca.pem"))

    def openssl(arguments, config=None):
        subprocess.run([OPENSSL, *arguments], input=config, text=True, check=True,
                       stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)

    try:
        # This CA signs exactly one certificate. Its signing key is never installed.
        with tempfile.TemporaryDirectory(prefix=".signing-", dir=destination) as signing:
            ca_key = str(Path(signing) / "ca-key.pem")
            request = str(Path(signing) / "server.csr")
            openssl(["req", "-new", "-x509", "-newkey", "rsa:2048", "-sha256", "-nodes", "-days", "366",
                     "-config", "/dev/stdin", "-out", str(ca), "-keyout", ca_key], ca_config)
            openssl(["req", "-new", "-newkey", "rsa:2048", "-sha256", "-nodes",
                     "-config", "/dev/stdin", "-out", request, "-keyout", str(key)], request_config)
            openssl(["x509", "-req", "-in", request, "-CA", str(ca), "-CAkey", ca_key,
                     "-set_serial", f"0x{secrets.token_hex(16)}", "-sha256", "-days", "365",
                     "-extfile", "/dev/stdin", "-extensions", "server", "-out", str(certificate)], server_extensions)
            openssl(["verify", "-purpose", "sslserver", "-CAfile", str(ca), str(certificate)])
        key.chmod(0o600)
        certificate.chmod(0o644)
        ca.chmod(0o644)
    except (OSError, subprocess.CalledProcessError):
        for path in (certificate, key, ca):
            path.unlink(missing_ok=True)
        destination.rmdir()
        parser.exit(1, "Could not generate the certificate with system OpenSSL. No trust settings were changed.\n")
    print("Public CA to trust:", ca, flush=True)
    subprocess.run([OPENSSL, "x509", "-in", str(ca), "-noout", "-sha256", "-fingerprint"], check=True)


if __name__ == "__main__":
    main()
