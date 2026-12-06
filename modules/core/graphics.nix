{
  config,
  hostProfile,
  pkgs,
  ...
}:

let
  inherit (hostProfile.graphics) nvidia;
  nvidiaBase = config.boot.kernelPackages.nvidiaPackages.stable;
  nvidiaPackage = nvidiaBase // {
    open = nvidiaBase.open.overrideAttrs (old: {
      patches = (old.patches or [ ]) ++ [ ../../patches/nvidia-open-linux-7.3-rtd3.patch ];
    });
  };
in
{
  boot.extraModprobeConfig = ''
    options nvidia NVreg_EnableS0ixPowerManagement=1
  '';

  hardware.graphics = {
    enable = true;
    enable32Bit = true;
    extraPackages = [ pkgs.intel-media-driver ];
  };

  environment.sessionVariables.LIBVA_DRIVER_NAME = "iHD";

  services.xserver.videoDrivers = [ "nvidia" ];
  hardware.nvidia = {
    modesetting.enable = true;
    open = true;
    nvidiaSettings = true;

    powerManagement = {
      enable = true;
      finegrained = true;
    };

    prime = {
      offload = {
        enable = true;
        enableOffloadCmd = true;
      };
      intelBusId = nvidia.intelBusId;
      nvidiaBusId = "PCI:${toString nvidia.pci.bus}:${toString nvidia.pci.device}:${toString nvidia.pci.function}";
    };

    package = nvidiaPackage;
  };

  environment.etc."nvidia/nvidia-application-profiles-rc.d/50-limit-free-buffer-pool-in-wayland-compositors.json".text =
    builtins.toJSON {
      rules = [
        {
          pattern = {
            feature = "procname";
            matches = "niri";
          };
          profile = "Limit Free Buffer Pool On Wayland Compositors";
        }
      ];
      profiles = [
        {
          name = "Limit Free Buffer Pool On Wayland Compositors";
          settings = [
            {
              key = "GLVidHeapReuseRatio";
              value = 0;
            }
          ];
        }
      ];
    };
}
