# Blueprint

A generic copy of a working 3-node NixOS + k3s home cluster, kept for documentation.
Everything tied to real machines was replaced with placeholders. To use it, change:

| What                  | Where                                              | Placeholder                    |
|-----------------------|----------------------------------------------------|--------------------------------|
| Host names            | `flake.nix`, `hosts/`, `common.nix`                | `server`, `worker1`, `worker2` |
| Static IPs / gateway  | `hosts/*/default.nix`, `common.nix`, `modules/`, `k8s/` | `192.168.1.10-12`, `192.168.1.1` |
| Network interface     | `hosts/*/default.nix`, `modules/wol-arm.nix`       | `enp2s0`, `eno1`               |
| User name             | `hosts/*/default.nix`, `modules/*.nix`             | `admin`                        |
| Wake-on-LAN MACs      | `modules/wake-macs.nix`                            | `aa:bb:cc:dd:ee:0x`            |
| ZFS hostId            | `modules/storage.nix`                              | `00000000`                     |
| ZFS disks             | `k8s/HOW-TO-DEPLOY.txt` (pool create command)      | `ata-DISK1_SERIAL`, `ata-DISK2_SERIAL` |
| Hardware config       | `hosts/*/hardware-configuration.nix`               | regenerate with `nixos-generate-config` |

Find any leftovers with:  grep -rnE '192\.168\.1\.|aa:bb:cc|admin|00000000|DISK[12]_SERIAL' .
