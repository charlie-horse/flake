# phoenix: a KVM VPS (virtual private server) at Bluehost, and a worker-only
# edge node of the cluster (cluster/definition.nix) with no LAN: it reaches
# the other nodes over the tailnet. Tailscale SSH is the only way in.
# Built with lib mkServer (parts/hosts.nix), never mkHost.
# Install: docs/hosts/vps.md.
{ ... }:
{
  imports = [
    ./configuration.nix
    ./hardware-configuration.nix
  ];
}
