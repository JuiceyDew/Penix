# server: what the cluster dashboard (dashboard/, k8s/apps/dashboard.nix) needs
# from the machine itself.
{ config, dashboard, ... }:
{
  # Load the dashboard's container image straight into k3s (no registry).
  services.k3s.images = [ dashboard.image ];

  # http://server and http://192.168.1.10 (k3s's built-in Traefik)
  networking.firewall.allowedTCPPorts = [ 80 ];

  # The pod can't run zpool itself: every minute, server writes the pool's
  # status to a file the pod reads (read-only mount).
  systemd.tmpfiles.rules = [ "d /run/cluster-dashboard 0755 root root -" ];
  systemd.services.cluster-dashboard-zfs = {
    description = "Write ZFS pool status for the cluster dashboard";
    path = [ config.boot.zfs.package ];
    serviceConfig.Type = "oneshot";
    script = ''
      status=$(zpool status -j -p tank)
      list=$(zfs list -j -p -o name,used,avail tank)
      printf '{"time":%s,"status":%s,"list":%s}\n' "$(date +%s)" "$status" "$list" > /run/cluster-dashboard/zfs.json.tmp
      mv /run/cluster-dashboard/zfs.json.tmp /run/cluster-dashboard/zfs.json
    '';
  };
  systemd.timers.cluster-dashboard-zfs = {
    wantedBy = [ "timers.target" ];
    timerConfig = { OnBootSec = "30s"; OnUnitActiveSec = "1min"; };
  };
}
