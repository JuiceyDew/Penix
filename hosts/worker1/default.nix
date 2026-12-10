# worker1 (laptop, user "admin"): k3s worker.
{ ... }:
{
  imports = [ ./hardware-configuration.nix ];

  users.users.admin = {
    isNormalUser = true;
    description = "admin";
    extraGroups = [ "networkmanager" "wheel" ];
  };

  networking.networkmanager.unmanaged = [ "eno1" ];
  networking.interfaces.eno1.ipv4.addresses = [ { address = "192.168.1.11"; prefixLength = 24; } ];
  networking.interfaces.eno1.wakeOnLan.enable = true;

  services.k3s.extraFlags = [
    "--node-ip=192.168.1.11"
    "--flannel-iface=eno1"
  ];

  system.stateVersion = "26.11";
}
