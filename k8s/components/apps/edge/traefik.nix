# Traefik from its Helm chart (charts.traefik): a DaemonSet on the edge
# nodes only (label + toleration of their taint), with hostNetwork, so the
# entrypoints listen on the node's own ports (cluster.edge.ports) and see
# the client's real IP. Only the Gateway API provider is on; the chart's
# Service, IngressClass, dashboard, metrics and traefik.io CRDs are off.
#
# Each pod serves only its own node's Gateway (edge-<node name>):
# `$(NODE_NAME)` in the args is expanded by the kubelet from the env var.
# Ports below 1024 on the host network need NET_BIND_SERVICE in effect,
# which a non-root process doesn't get: the container runs as uid 0 with
# every other capability dropped and a read-only root.
{
  pkgs,
  catenix,
  charts,
  cluster,
  kubeVersion,
  ...
}:
let
  settings = import ./settings.nix { inherit cluster; };
  inherit (settings) namespace release taint;
  ports = cluster.edge.ports;

  # A plain TCP entrypoint (Gateway TCP listeners).
  tcpPort = port: {
    inherit port;
    protocol = "TCP";
    expose.default = false;
  };
in
{
  imports = [
    (catenix.importChart {
      inherit pkgs kubeVersion release;
      chart = charts.traefik;
      includeCrds = false;
      values = {
        deployment = {
          kind = "DaemonSet";
          terminationGracePeriodSeconds = 30;
        };
        # hostNetwork binds each port once per node: replace in place.
        updateStrategy = {
          type = "RollingUpdate";
          rollingUpdate = {
            maxUnavailable = 1;
            maxSurge = 0;
          };
        };
        hostNetwork = true;
        nodeSelector = settings.nodeLabel;
        tolerations = [ (taint // { operator = "Equal"; }) ];

        service.enabled = false;
        ingressClass.enabled = false;
        api.dashboard = false;
        metrics.prometheus = null;
        global.checkNewVersion = false;

        providers = {
          kubernetesCRD.enabled = false;
          kubernetesIngress.enabled = false;
          kubernetesGateway = {
            enabled = true;
            gateways = [
              {
                name = settings.gatewayName "$(NODE_NAME)";
                inherit namespace;
              }
            ];
            statusAddress.service.enabled = false;
          };
        };
        gatewayClass = {
          enabled = true;
          name = settings.gatewayClass;
        };
        gateway.enabled = false;

        env = [
          {
            name = "NODE_NAME";
            valueFrom.fieldRef.fieldPath = "spec.nodeName";
          }
        ];

        ports = {
          metrics.enabled = false;
          web = {
            port = ports.http;
            expose.default = false;
          };
          websecure = {
            port = ports.https;
            expose.default = false;
            # TLS comes from the Gateway listener, not the entrypoint.
            http.tls.enabled = false;
            # No limit on reading a request: large registry pushes, long
            # streams and websockets.
            transport.respondingTimeouts.readTimeout = 0;
          };
          ssh = tcpPort ports.ssh;
          minecraft = tcpPort ports.minecraft;
        };

        podSecurityContext = {
          runAsNonRoot = false;
          runAsUser = 0;
          runAsGroup = 0;
          seccompProfile.type = "RuntimeDefault";
        };
        securityContext = {
          allowPrivilegeEscalation = false;
          readOnlyRootFilesystem = true;
          capabilities = {
            drop = [ "ALL" ];
            add = [ "NET_BIND_SERVICE" ];
          };
        };

        # The edge nodes are small.
        resources = {
          requests = {
            cpu = "50m";
            memory = "64Mi";
          };
          limits.memory = "256Mi";
        };
      };
      noHooks = true;
    })
  ];
}
