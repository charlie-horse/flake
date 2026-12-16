# Uptime Kuma's monitors, as AutoKuma static monitors: one JSON file per
# monitor, named <id>.json, in three groups (public, cluster, hosts).
# Built from cluster/definition.nix and the components' own settings, so a
# new public host or fixed-IP service gets its monitors with no edit here.
# Fields: AutoKuma's ENTITY_TYPES.md. A plain function, used by default.nix.
{ lib, cluster }:
let
  routes = (import ../cloudflared/files.nix { inherit lib cluster; }).routes;
  atcr = import ../atproto/atcr/settings.nix;
  authentik = import ../authentik/settings.nix;
  pds = import ../atproto/tranquil-pds/settings.nix;
  c4130 = cluster.nodes.c4130.lanIP;
  r440 = cluster.nodes.r440.lanIP;

  # Up = answered with any status below 500: a login wall (401/403) or a
  # path the proxy doesn't serve (404) still shows the service is there.
  reachable = [ "200-499" ];
  common = {
    interval = 60;
    retry_interval = 30;
    max_retries = 2;
  };

  group = name: {
    type = "group";
    inherit name;
  };
  http =
    parent: name: url:
    common
    // {
      type = "http";
      parent_name = parent;
      inherit name url;
      accepted_statuscodes = reachable;
    };
  port =
    parent: name: hostname: port:
    common
    // {
      type = "port";
      parent_name = parent;
      inherit name hostname port;
    };

  # Services with a fixed ClusterIP and a public host (cluster/definition.nix).
  fixedServices = lib.filterAttrs (_: v: lib.isAttrs v && v ? serviceIP && v ? host) cluster;

  svc = name: namespace: "${name}.${namespace}.svc.${cluster.clusterDomain}";
in
{
  public = group "Public (Cloudflare tunnel)";
  cluster = group "Cluster";
  hosts = group "Hosts";
}
// lib.mapAttrs' (
  host: _: lib.nameValuePair "public-${host}" (http "public" host "https://${host}/")
) routes
// lib.mapAttrs' (
  n: v: lib.nameValuePair "svc-${n}" (http "cluster" "${n} (${v.serviceIP})" "http://${v.serviceIP}/")
) fixedServices
// {
  kube-api = port "cluster" "Kubernetes API" cluster.kubernetesServiceIP 443;
  coredns = common // {
    type = "dns";
    parent_name = "cluster";
    name = "CoreDNS";
    hostname = "kubernetes.default.svc.${cluster.clusterDomain}";
    dns_resolve_server = cluster.dnsServiceIP;
    dns_resolve_type = "A";
    port = 53;
  };
  tangled-knot-ssh = port "cluster" "tangledKnot SSH" cluster.tangledKnot.serviceIP 22;
  lldap-ldap = port "cluster" "LLDAP (LDAP)" (svc "lldap" "lldap") 3890;
  lldap-http = http "cluster" "LLDAP (web)" "http://${svc "lldap" "lldap"}:17170/health";
  authentik-postgresql =
    port "cluster" "authentik PostgreSQL" (svc authentik.db.name authentik.namespace)
      5432;
  tranquil-pds-postgresql =
    port "cluster" "Tranquil PDS PostgreSQL" (svc pds.db.name pds.namespace)
      5432;
  atcr-garage =
    port "cluster" "ATCR Garage (S3)" (svc atcr.garage.name atcr.namespace)
      atcr.garage.s3Port;
  cobblemon = port "cluster" "Minecraft cobblemon" (svc "cobblemon" "minecraft") 25565;
  minecraft-router = port "cluster" "Minecraft router (r440:25565)" r440 25565;
  atproto-edge = port "cluster" "ATProto TLS edge (r440:443)" r440 443;
}
// lib.mapAttrs' (
  n: v: lib.nameValuePair "kubelet-${n}" (port "hosts" "${n} kubelet" (v.lanIP or v.tailnetIP) 10250)
) cluster.nodes
// {
  vllm = http "hosts" "c4130 vLLM API" "http://${c4130}:8000/health";
  llama-cpp = http "hosts" "c4130 bge-m3 embeddings (llama.cpp)" "http://${c4130}:8001/health";
}
