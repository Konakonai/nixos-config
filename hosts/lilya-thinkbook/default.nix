let
  userName = "lilya";
  homeDirectory = "/home/${userName}";
  ageIdentityFile = "${homeDirectory}/.config/age/mihomo.txt";
in
{
  hardwareConfiguration = ../../hardware-configuration.nix;

  user = {
    inherit userName homeDirectory;
    group = "users";
    nixosConfigPath = "${homeDirectory}/nixos-config";
  };

  display = {
    internal = {
      make = "California Institute of Technology";
      model = "0x1626";
      serial = "0x00006002";
      scale = 1.75;
      link = {
        drmDevice = "0000:00:02.0";
        connector = "eDP-1";
        rate = 540000;
        lanes = 2;
        kwinMode = {
          cvt = {
            clock = 437070;
            hdisplay = 3200;
            hsyncStart = 3248;
            hsyncEnd = 3280;
            htotal = 3360;
            hskew = 0;
            vdisplay = 2000;
            vsyncStart = 2003;
            vsyncEnd = 2009;
            vtotal = 2168;
            vscan = 0;
            flags = 10;
          };
          flags = 1;
        };
      };
      position = {
        x = -1829;
        y = 149;
      };
    };

    external = {
      make = "Philips Consumer Electronics Company";
      model = "PHL 27E2F7901";
      serial = "UHB2341003696";
      scale = 1.5;
      position = {
        x = 0;
        y = 0;
      };
    };
  };

  graphics.nvidia = {
    intelBusId = "PCI:0:2:0";
    pci = {
      bus = 1;
      device = 0;
      function = 0;
    };
  };

  usb.internalDevices = [
    {
      vendor = "04f2";
      product = "b7b5";
    }
    {
      vendor = "27c6";
      product = "659a";
    }
    {
      vendor = "8087";
      product = "0026";
    }
  ];

  kernel.blacklistedModules = [
    "lenovo_wmi_gamezone"
    "xe"
  ];

  services = {
    openlistDataDir = "${homeDirectory}/.config/openlist";
  };

  virtualization.externalWindows = {
    domainName = "external-windows-11";
    uuid = "f03897ba-9c7c-4500-b12d-5e3c95eb0c2b";
    diskById = "/dev/disk/by-id/usb-_aigo_U397_071C3711211EA213-0:0";
    diskSerial = "071C3711211EA213";
    memoryGiB = 16;
    vcpus = 8;
  };

  secrets.identityFile = ageIdentityFile;
}
