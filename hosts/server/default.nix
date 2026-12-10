# server (the mini PC, user "admin"): k3s server, future storage box.
{ ... }:
{
  imports = [ ./hardware-configuration.nix ];

  users.users.admin = {
    isNormalUser = true;
    description = "admin";
    extraGroups = [ "networkmanager" "wheel" ];
  };

  networking.networkmanager.unmanaged = [ "enp2s0" ];
  networking.interfaces.enp2s0.ipv4.addresses = [ { address = "192.168.1.10"; prefixLength = 24; } ];
  networking.interfaces.enp2s0.wakeOnLan.enable = true;

  networking.firewall.allowedTCPPorts = [ 30120 ];   # hermes dashboard

  services.k3s.extraFlags = [
    "--node-ip=192.168.1.10"
    "--flannel-iface=enp2s0"
    # Uncomment to keep workloads off server and only on the laptops:
    # "--node-taint=CriticalAddonsOnly=true:NoExecute"
  ];

  system.stateVersion = "26.11";
}
