# Helpers shared by the catenix components (k8s/components/*), passed to
# every component as the `k8sLib` module argument by k8s/render.nix.
{ lib, cluster }:
let
  # Every node but the edge nodes (cluster.edge.nodes).
  workloadNodes = removeAttrs cluster.nodes (cluster.edge.nodes or [ ]);

  # A node-local volume: a hostPath PersistentVolume pinned to `node` and
  # pre-bound (claimRef) to the claim of the same name in `namespace`, plus
  # that claim. StorageClass `local` (components/infra/local-storage.nix), reclaim
  # Retain: deleting the claim or the component never deletes the data.
  # Returns a module fragment; put it in `imports`.
  localVolume =
    {
      namespace,
      name,
      node,
      path,
      size,
    }:
    {
      resources.core.v1.PersistentVolume.${name}.spec = {
        capacity.storage = size;
        accessModes = [ "ReadWriteOnce" ];
        persistentVolumeReclaimPolicy = "Retain";
        storageClassName = "local";
        volumeMode = "Filesystem";
        hostPath = {
          inherit path;
          type = "DirectoryOrCreate";
        };
        claimRef = {
          inherit namespace name;
        };
        nodeAffinity.required.nodeSelectorTerms = [
          {
            matchExpressions = [
              {
                key = "kubernetes.io/hostname";
                operator = "In";
                values = [ node ];
              }
            ];
          }
        ];
      };
      resources.core.v1.PersistentVolumeClaim.${name} = {
        metadata = { inherit namespace; };
        spec = {
          accessModes = [ "ReadWriteOnce" ];
          storageClassName = "local";
          volumeName = name;
          resources.requests.storage = size;
        };
      };
    };
in
{
  inherit workloadNodes localVolume;

  # PostgreSQL StatefulSet, Service and volume (./postgres.nix).
  postgres = import ./postgres.nix { inherit localVolume; };

  # Tolerations for every taint of the workloadNodes (cluster/definition.nix,
  # nodes.<n>.taints), for workloads that must run on each of them (one
  # replica per node). The edge nodes' taint is not among them.
  nodeTolerations = lib.unique (
    lib.concatMap (
      n:
      lib.mapAttrsToList (_: t: {
        inherit (t) key value effect;
        operator = "Equal";
      }) (n.taints or { })
    ) (lib.attrValues workloadNodes)
  );

  # The first two addresses (.0 and .1) of every node's pod CIDR, as /31s:
  # one per possible node subnet of cluster.podCidr (the controller picks
  # each node's subnet). A hostNetwork pod reaches pods and ClusterIPs from
  # its node's flannel.1 (.0) or cni0 (.1) address; ordinary pods get .2
  # and up. For apps that trust X-Forwarded-* from the public proxies.
  nodePodNetworkAddresses =
    let
      pow2 = n: lib.foldl' (acc: _: acc * 2) 1 (lib.range 1 n);
      parts = lib.splitString "/" cluster.podCidr;
      octets = map lib.toInt (lib.splitString "." (lib.head parts));
      base = lib.foldl' (acc: o: acc * 256 + o) 0 octets;
      prefix = lib.toInt (lib.last parts);
      subnetSize = pow2 (32 - cluster.nodeCidrMaskSize);
      count = pow2 (cluster.nodeCidrMaskSize - prefix);
      toIP =
        n:
        lib.concatMapStringsSep "." (shift: toString (lib.mod (n / pow2 shift) 256)) [
          24
          16
          8
          0
        ];
    in
    lib.genList (i: "${toIP (base + i * subnetSize)}/31") count;

  # A chart `patch` (catenix.importChart) that pins the Service `service` to
  # a fixed ClusterIP. It also sets Flux's force annotation, so Flux
  # recreates the Service when the IP changes (ClusterIP is immutable).
  fixedServiceIP =
    { service, ip }:
    manifest:
    if manifest.kind == "Service" && manifest.metadata.name == service then
      lib.recursiveUpdate manifest {
        metadata.annotations."kustomize.toolkit.fluxcd.io/force" = "enabled";
        spec.clusterIP = ip;
      }
    else
      manifest;
}
