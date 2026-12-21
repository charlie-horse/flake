# Leaves a node with certs = "bootstrap" requests itself: it sends a
# CertificateRequest to the Issuer, and approver-policy approves it when the
# leaf's own policy allows it and the requester may use that policy. Only
# the node (user system:node:<node>) and its bootstrap token (group
# <bootstrapGroupPrefix>:<node>) may use its policies.
# Procedure: docs/pki.md#kubelet-bootstrap.
{ lib, cluster, ... }:
let
  inherit (import ./settings.nix) namespace bootstrapDuration bootstrapGroupPrefix;
  inherit (import ./policy.nix { inherit lib; }) policy;

  leaves = import ../../../../cluster/pki-leaves.nix {
    inherit lib cluster;
    bootstrapped = true;
  };

  name = l: "node-bootstrap-${l.name}";
  requester = "node-bootstrap-requester";

  # The node's own identity, and its bootstrap token for the kubelet leaf.
  subjects =
    l:
    [
      {
        apiGroup = "rbac.authorization.k8s.io";
        kind = "User";
        name = "system:node:${l.node}";
      }
    ]
    ++ lib.optional (l.component == "kubelet") {
      apiGroup = "rbac.authorization.k8s.io";
      kind = "Group";
      name = "${bootstrapGroupPrefix}:${l.node}";
    };

  roleRef = n: {
    apiGroup = "rbac.authorization.k8s.io";
    kind = "Role";
    name = n;
  };

  byName = f: lib.listToAttrs (map (l: lib.nameValuePair (name l) (f l)) leaves);
in
assert lib.assertMsg (
  !lib.any (
    l: lib.any (lib.hasInfix "*") ([ l.commonName ] ++ l.organizations ++ l.dnsNames ++ l.ipAddresses)
  ) leaves
) "cluster-pki bootstrap: a leaf value contains '*' (a wildcard in CertificateRequestPolicy)";
{
  config = lib.mkIf (leaves != [ ]) {
    resources."policy.cert-manager.io".v1alpha1.CertificateRequestPolicy = byName (
      policy namespace bootstrapDuration
    );

    resources."rbac.authorization.k8s.io".v1 = {
      Role =
        byName (l: {
          metadata.namespace = namespace;
          rules = [
            {
              apiGroups = [ "policy.cert-manager.io" ];
              resources = [ "certificaterequestpolicies" ];
              verbs = [ "use" ];
              resourceNames = [ (name l) ];
            }
          ];
        })
        // {
          # Send a CertificateRequest and read its result. Nothing else in the
          # namespace: no Secrets, no Certificates.
          ${requester} = {
            metadata.namespace = namespace;
            rules = [
              {
                apiGroups = [ "cert-manager.io" ];
                resources = [ "certificaterequests" ];
                verbs = [
                  "create"
                  "get"
                ];
              }
            ];
          };
        };

      RoleBinding =
        byName (l: {
          metadata.namespace = namespace;
          roleRef = roleRef (name l);
          subjects = subjects l;
        })
        // {
          ${requester} = {
            metadata.namespace = namespace;
            roleRef = roleRef requester;
            subjects = lib.unique (lib.concatMap subjects (lib.filter (l: l.component == "kubelet") leaves));
          };
        };
    };
  };
}
