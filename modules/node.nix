# Every cluster node: never sleep, k3s networking.
{ pkgs, ... }:
{
  services.logind.settings.Login = {
    HandleLidSwitch = "ignore";
    HandleLidSwitchExternalPower = "ignore";
    HandleLidSwitchDocked = "ignore";
  };

  systemd.targets.sleep.enable = false;
  systemd.targets.suspend.enable = false;
  systemd.targets.hibernate.enable = false;
  systemd.targets.hybrid-sleep.enable = false;

  networking.firewall = {
    allowedTCPPorts = [ 10250 ];          # kubelet
    allowedUDPPorts = [ 8472 ];           # flannel VXLAN between nodes
    trustedInterfaces = [ "cni0" "flannel.1" ];
  };

  # Pods can mount NFS storage from server (tank)
  boot.supportedFilesystems = [ "nfs" ];
  systemd.services.k3s.path = [ pkgs.nfs-utils ];   # so k3s can find mount.nfs
}
