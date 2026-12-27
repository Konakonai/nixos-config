{ pkgs, ... }:

{
  networking.hostName = "nixos";
  networking.networkmanager = {
    enable = true;
    wifi.powersave = false;
  };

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

  boot.kernelModules = [ "tcp_bbr" ];

  boot.kernel.sysctl = {
    "net.ipv4.conf.mihomo.forwarding" = 1;
    "net.core.default_qdisc" = "fq";
    "net.ipv4.tcp_congestion_control" = "bbr";
    "net.core.rmem_max" = 16777216;
    "net.core.wmem_max" = 16777216;
    "net.ipv4.tcp_mtu_probing" = 1;
    "net.ipv4.tcp_slow_start_after_idle" = 0;
    "net.ipv4.conf.all.accept_redirects" = 0;
    "net.ipv4.conf.default.accept_redirects" = 0;
    "net.ipv4.conf.all.send_redirects" = 0;
    "net.ipv4.conf.default.send_redirects" = 0;
    "net.ipv6.conf.all.accept_redirects" = 0;
    "net.ipv6.conf.default.accept_redirects" = 0;
    "fs.suid_dumpable" = 0;
    "kernel.kexec_load_disabled" = 1;
    "kernel.kptr_restrict" = 2;
  };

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
