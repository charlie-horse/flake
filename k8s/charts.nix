# Published Helm charts, pinned by version and NAR hash (catenix fetchChart:
# a fixed-output `helm pull --untar`). To bump one: change `version`, set
# `hash = lib.fakeHash`, build, and copy the hash Nix reports.
{ pkgs, catenix }:
let
  fetch = catenix.lib.fetchChart pkgs;
in
{
  # Flux (fluxcd-community chart).
  flux2 = fetch {
    repo = "https://fluxcd-community.github.io/helm-charts";
    name = "flux2";
    version = "2.19.1";
    hash = "sha256-UH6MJ0/F2WhmLgTjuLNFa76/QFaTHbk6fkLnN1EIznM=";
  };

  # CoreDNS.
  coredns = fetch {
    repo = "https://coredns.github.io/helm";
    name = "coredns";
    version = "1.48.2";
    hash = "sha256-YOwfhBPSDwVCELGaCeS1Gpc/8ATzlcCD7iLc9IYXMFs=";
  };

  flannel = fetch {
    repo = "https://flannel-io.github.io/flannel";
    name = "flannel";
    version = "v0.28.10";
    hash = "sha256-HUhDWqsW02/HyMbBbbKIIAtKw7M7LmrAiWVHeCb5I+w=";
  };

  nvidia-device-plugin = fetch {
    repo = "https://nvidia.github.io/k8s-device-plugin";
    name = "nvidia-device-plugin";
    version = "0.20.1";
    hash = "sha256-zahn8zSCHlPguERweETGkcrZ43q39zPGZEiJzYtHyVw=";
  };

  # authentik server and worker (the bundled postgresql subchart is off;
  # k8sLib.postgres in components/apps/authentik runs its own).
  authentik = fetch {
    repo = "https://charts.goauthentik.io";
    name = "authentik";
    version = "2026.8.5";
    hash = "sha256-AOWfrkxAKCFu1gxbWOTpUa5EJ+WzfSimHkRTyOjAqM8=";
  };

  # cert-manager: controller, webhook, cainjector and the CRDs
  # (components/infra/cert-manager/).
  cert-manager = fetch {
    repo = "https://charts.jetstack.io";
    name = "cert-manager";
    version = "v1.21.3";
    hash = "sha256-kjGAYWkePhiNrUUdpesTcGa9jlpFk1/gZs8sztLElRw=";
  };

  # cert-manager approver-policy (approves by CertificateRequestPolicy).
  cert-manager-approver-policy = fetch {
    repo = "https://charts.jetstack.io";
    name = "cert-manager-approver-policy";
    version = "v0.29.0";
    hash = "sha256-HxPA3jUQR4GekLuDv2lTXlPYhEkMte8StRiOdB3t+OY=";
  };

  # Headlamp, a Kubernetes web UI.
  headlamp = fetch {
    repo = "https://kubernetes-sigs.github.io/headlamp/";
    name = "headlamp";
    version = "0.46.0";
    hash = "sha256-Jw7KWHrHKnRnMXub2CGeEIYty9yZdwf+WbjDOZurtUM=";
  };

  # Traefik, the public edge proxy (components/apps/edge/).
  traefik = fetch {
    repo = "https://traefik.github.io/charts";
    name = "traefik";
    version = "43.3.0";
    hash = "sha256-kEc7p/mgZ9PrZYOrM20s+3TAlYg7Lmxn5akWqrKYzmg=";
  };
}
