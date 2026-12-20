{ config, pkgs, lib, ... }:
let
  cuda = pkgs.cudaPackages_12_8;
  # Keep the runtime libraries in the service closure, independent of nix-shell.
  cudaLibraries = lib.makeLibraryPath [ cuda.cuda_cudart cuda.libcublas ];
  driver = config.boot.kernelPackages.nvidiaPackages.production;
in {
  services.qemuGuest.enable = true;
  services.xserver.videoDrivers = [ "nvidia" ];
  hardware.graphics.enable = true;
  hardware.nvidia = {
    package = driver;
    open = false;
    gsp.enable = false;
    nvidiaSettings = false;
    modesetting.enable = false;
  };
  assertions = [{
    assertion = lib.versions.major driver.version == "580";
    message = "Review Pascal support before changing the AI guest NVIDIA driver branch.";
  }];
  boot.blacklistedKernelModules = [ "nouveau" ];
  boot.kernelModules = [ "nvidia" ];
  environment.systemPackages = [ pkgs.pciutils driver.bin ];
  systemd.services.github-runner-ai-lab.serviceConfig.PrivateDevices = true;
  systemd.services.llm-lab-broker = {
    after = [ "systemd-modules-load.service" ];
    path = [ driver.bin ];
    environment.LD_LIBRARY_PATH = "/run/opengl-driver/lib:${cudaLibraries}";
    serviceConfig = {
      # Keep the private /dev and allow only compute nodes, without display or raw disks.
      BindPaths = [ "-/dev/nvidia0" "-/dev/nvidiactl" "-/dev/nvidia-uvm" ];
      DeviceAllow = [ "/dev/nvidia0 rw" "/dev/nvidiactl rw" "/dev/nvidia-uvm rw" ];
    };
  };
}
