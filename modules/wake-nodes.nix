# server: after boot, send Wake-on-LAN magic packets to the laptops.
{ pkgs, ... }:
let
  macs = builtins.attrValues (import ./wake-macs.nix);   # worker1, worker2
in
{
  environment.systemPackages = [ pkgs.wakeonlan ];   # manual use: wakeonlan -i 192.168.1.255 <mac>

  systemd.services.wake-nodes = {
    description = "Wake the k3s worker laptops";
    wantedBy = [ "multi-user.target" ];
    wants = [ "network-online.target" ];
    after = [ "network-online.target" ];
    serviceConfig.Type = "oneshot";
    # send 3 times, 10 s apart, in case the first packet is too early
    script = ''
      for i in 1 2 3; do
        ${pkgs.wakeonlan}/bin/wakeonlan -i 192.168.1.255 ${toString macs}
        sleep 10
      done
    '';
  };
}
