# Gives apps storage on server's ZFS pool (StorageClass "nfs").
# Each app with  storage = "...";  gets its own folder in /tank/k8s on server.
{ lib, ... }:
{
  applications.nfs-provisioner = {
    namespace = "nfs-provisioner";
    createNamespace = true;
    helm.releases.nfs-provisioner = {
      chart = lib.helm.downloadHelmChart {
        repo = "https://kubernetes-sigs.github.io/nfs-subdir-external-provisioner/";
        chart = "nfs-subdir-external-provisioner";
        version = "4.0.18";
        chartHash = "sha256-STkDh6TzNnouJvHYmwmm42dSN7vDfguxhOz01aOa3Dc=";
      };
      values = {
        nfs = { server = "192.168.1.10"; path = "/tank/k8s"; };
        storageClass = {
          name = "nfs";
          archiveOnDelete = true;   # deleting an app renames its folder (archived-...), never deletes data
        };
      };
    };
  };
}
