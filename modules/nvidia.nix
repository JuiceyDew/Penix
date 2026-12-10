# NVIDIA driver plus container toolkit, for the laptops.
{ ... }:
{
  hardware.graphics.enable = true;
  services.xserver.videoDrivers = [ "nvidia" ];
  hardware.nvidia.open = true;

  hardware.nvidia-container-toolkit = {
    enable = true;
    mount-nvidia-executables = true;
  };
}
