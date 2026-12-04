{ pkgs, ... }:

{
  networking.hostName = "nixos";
  networking.networkmanager.enable = true;

  services.udev.packages = [
    (pkgs.writeTextDir "lib/udev/rules.d/68-lte-modem.rules" ''
      ACTION=="add", SUBSYSTEM=="usbmisc", KERNEL=="cdc-wdm*", TAG+="systemd", ENV{SYSTEMD_WANTS}+="ModemManager.service"
      ACTION=="add|bind", SUBSYSTEM=="usb", ENV{DEVTYPE}=="usb_device", ATTR{idVendor}=="17ef", ATTR{idProduct}=="7240", ENV{MTP_NO_PROBE}="1"
    '')
  ];

  systemd.services.polkit.restartIfChanged = false;

  environment.etc =
    let
      webrtcPolicy = builtins.toJSON {
        WebRtcIPHandlingPolicy = "default_public_interface_only";
      };
    in
    {
      "chromium/policies/managed/webrtc.json".text = webrtcPolicy;
      "brave/policies/managed/webrtc.json".text = webrtcPolicy;
    };

  boot.kernel.sysctl."net.ipv4.conf.mihomo.forwarding" = 1;

  networking.firewall = {
    enable = true;
    trustedInterfaces = [ "mihomo" ];
    checkReversePath = false;

    interfaces.tailscale0.allowedTCPPorts = [ 8096 ];

    interfaces.wlp0s20f3 = {
      allowedTCPPorts = [
        53
        5244
        7890
        8080
        8096
        53317
      ];
      allowedUDPPorts = [
        53
        67
        7890
        53317
      ];
    };
  };

  services.tailscale = {
    enable = true;
    openFirewall = true;
    extraSetFlags = [ "--accept-dns=false" ];
  };

  systemd.services.tailscaled = {
    after = [ "mihomo.service" ];
    environment.HTTPS_PROXY = "http://127.0.0.1:7890";
  };
}
