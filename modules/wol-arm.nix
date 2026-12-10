# Laptops: the Realtek NIC drops the WOL setting, so re-enable it once eno1 is up.
{ pkgs, ... }:
{
  systemd.services.wol-arm = {
    description = "Enable Wake-on-LAN on eno1";
    wantedBy = [ "multi-user.target" ];
    wants = [ "network-online.target" ];
    after = [ "network-online.target" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStart = "${pkgs.ethtool}/bin/ethtool -s eno1 wol g";
      ExecStop  = "${pkgs.ethtool}/bin/ethtool -s eno1 wol g";   # re-arm at shutdown
    };
  };
}
