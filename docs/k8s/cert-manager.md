# cert-manager

Terms (cert-manager, Issuer, Certificate, ACME DNS-01): [apps/README.md](apps/README.md).

Workloads get TLS from the ClusterIssuer `cluster-ca` (the workload
intermediate under the YubiKey root, Secret `cert-manager/cluster-ca` from
sops). The cluster's own certificates come from the `cluster-pki` Issuers
instead ([../pki.md](../pki.md)).

## Requesting a certificate

```yaml
apiVersion: cert-manager.io/v1
kind: Certificate
metadata:
  name: myapp-tls
  namespace: myapp
spec:
  secretName: myapp-tls           # gets tls.crt, tls.key and ca.crt (the root)
  dnsNames:
    - myapp.myapp.svc
    - myapp.myapp.svc.cluster.local
  privateKey: { algorithm: ECDSA, size: 256 }
  issuerRef: { group: cert-manager.io, kind: ClusterIssuer, name: cluster-ca }
```

Rules:

- As a catenix component it is
  `resources."cert-manager.io".v1.Certificate.<name>`, which needs the
  cert-manager CRDs imported (as `components/infra/cert-manager/issuers.nix`
  does), and the component must be **deferred**
  ([README.md](README.md#deferred-components)).
- Keep durations under the intermediate's remaining life.
- Use `cluster-ca` for in-cluster TLS only. Public hostnames go through the
  [public edge](apps/edge.md), which serves a
  [Let's Encrypt](#public-certificates-lets-encrypt) certificate. Clients
  trust `ca.crt` from any issued Secret, or `cluster/pki/root-ca.pem`.
- Anyone who may create a Certificate may get any non-CA name signed by
  `cluster-ca`.

## Public certificates (Let's Encrypt)

The ClusterIssuers `letsencrypt-staging` and `letsencrypt-production`
(`components/infra/cert-manager/acme.nix`) solve ACME DNS-01 through
Cloudflare with the token in the Secret `cert-manager/cloudflare-api-token`.
Request as [above](#requesting-a-certificate), with
`issuerRef: { group: cert-manager.io, kind: ClusterIssuer, name: letsencrypt-staging }`
until the certificate is Ready, then `letsencrypt-production`.

Rules:

- `dnsNames` only, each `neuros.is` or under it (wildcards such as
  `*.at.neuros.is` included); no `commonName`, IPs, URIs, subject or
  usages beyond `digital signature`, `key encipherment`, `server auth`.
  approver-policy denies anything else and the request stays unapproved.
- Use these certificates only for DNS-only Cloudflare records that point
  at something serving TLS with the Secret. Clients of a proxied
  (orange-cloud) record see Cloudflare's edge certificate instead.
- Let's Encrypt rate-limits production (duplicate certificates, failed
  validations): debug against staging.

Status: `kubectl get clusterissuer`, `kubectl -n <ns> describe certificate <name>`,
then `kubectl -n <ns> get challenges` while a DNS-01 challenge is pending.

### The Cloudflare API token

The Secret `cert-manager/cloudflare-api-token` (key `api-token`), read by
the issuers. Without it the issuers are Ready (account registration needs
no token) but every challenge fails. To create or replace it:

1. Cloudflare dashboard, My Profile → API Tokens → Create Token → Custom
   token. Permissions: Zone / DNS / Edit and Zone / Zone / Read. Zone
   Resources: Include / Specific zone / `neuros.is`. Set an expiry and
   note it.
2. On a machine with an admin sops identity
   ([sops-secrets.md](sops-secrets.md#changing-a-value-rotation)), on a branch, paste
   the token at the prompt:

   ```sh
   nix shell nixpkgs#sops nixpkgs#yq-go
   f=k8s/secrets/cert-manager/cloudflare-api-token.sops.yaml
   read -rs t && t=$(printf %s "$t" | base64 -w0) yq -n \
     '.apiVersion = "v1" | .data["api-token"] = strenv(t) | .kind = "Secret" | .metadata.name = "cloudflare-api-token" | .metadata.namespace = "cert-manager" | .type = "Opaque" | sort_keys(..)' \
     | sops encrypt --filename-override "$f" --input-type yaml --output-type yaml /dev/stdin > "$f"; unset t
   ```

   The same lines replace it.
3. PR, merge. cert-manager reads the Secret when it uses it; no restart. Revoke the old token in Cloudflare after a
   replacement is applied.

## Renewing the intermediate

Nothing renews `cert-manager/cluster-ca`. Before it expires
(`sops decrypt --extract '["data"]["tls.crt"]' k8s/secrets/cert-manager/cluster-ca.sops.yaml | base64 -d | openssl x509 -noout -enddate`):
get a new signature from the root ([../pki.md](../pki.md)), then edit the
sops file, PR, merge. Without the Secret only `cluster-ca` (and the
Kustomization `cert-manager-issuers`) is NotReady.

Removing `infra/cert-manager` removes its CRDs and with them every
Certificate and Issuer in the cluster, the `cluster-pki` Issuers included.
