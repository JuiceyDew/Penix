# server: ZFS mirror "tank" on the two HDDs, shared to the cluster over NFS.
# The pool itself was created once by hand (see k8s/HOW-TO-DEPLOY.txt, STORAGE).
{ pkgs, ... }:
{
  boot.supportedFilesystems = [ "zfs" ];
  networking.hostId = "00000000";                         # required by ZFS, from /etc/machine-id
  boot.zfs.extraPools = [ "tank" ];                       # import the pool at boot
  boot.kernelParams = [ "zfs.zfs_arc_max=2147483648" ];   # ZFS cache max 2 GB (server has 7.5 GB RAM)

  services.zfs.autoScrub.enable = true;                   # monthly check of all data against checksums

  services.smartd.enable = true;                          # watch disk health (the old Barracuda)
  environment.systemPackages = [ pkgs.smartmontools ];

  # Share /tank/k8s with the LAN for pod storage
  services.nfs.server = {
    enable = true;
    exports = ''
      /tank/k8s 192.168.1.0/24(rw,sync,no_subtree_check,no_root_squash)
    '';
  };
  systemd.services.nfs-server.after = [ "zfs-mount.service" ];
  networking.firewall.allowedTCPPorts = [ 2049 ];         # NFSv4
}
