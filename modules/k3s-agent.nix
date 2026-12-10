# Worker. Node IP and interface are set in the host file.
{ ... }:
{
  services.k3s = {
    enable = true;
    role = "agent";
    serverAddr = "https://192.168.1.10:6443";   # server
    tokenFile = "/var/lib/k3s-token";
  };
}
