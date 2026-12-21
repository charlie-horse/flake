# The VPS hosts: each is a KVM VPS (virtual private server) at Bluehost,
# and a worker-only edge node of the cluster (cluster/definition.nix) with
# no LAN: it reaches the other nodes over the tailnet. Tailscale SSH is the
# only way in. Every VPS builds from this directory with lib mkServer
# (parts/hosts.nix), which passes the host's name; never mkHost.
# Install and per-host settings: docs/hosts/vps.md.
{ ... }:
{
  imports = [
    ./configuration.nix
    ./hardware-configuration.nix
  ];
}
