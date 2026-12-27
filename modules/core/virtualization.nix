{
  hostProfile,
  lib,
  pkgs,
  ...
}:

let
  cfg = hostProfile.virtualization.externalWindows;
  domainName = cfg.domainName;
  memoryKiB = cfg.memoryGiB * 1024 * 1024;
  ovmf = pkgs.OVMFFull.fd;

  guestToolsIso =
    pkgs.runCommand "external-windows-guest-tools.iso"
      {
        nativeBuildInputs = [ pkgs.xorriso ];
      }
      ''
        iso_root="$TMPDIR/iso-root"
        mkdir -p "$iso_root/amd64"
        cp -R ${pkgs.win-spice}/amd64/qxl "$iso_root/amd64/"
        cp -R ${pkgs.win-spice}/amd64/vdagent "$iso_root/amd64/"
        cp -R ${pkgs.win-spice}/amd64/vioserial "$iso_root/amd64/"
        cp ${../../assets/virtualization/Install-Guest-Tools.ps1} "$iso_root/Install-Guest-Tools.ps1"
        cp ${../../assets/virtualization/Install-Guest-Tools.cmd} "$iso_root/Install-Guest-Tools.cmd"
        cp ${../../assets/virtualization/README.txt} "$iso_root/README.txt"

        xorriso -as mkisofs \
          -iso-level 3 \
          -J \
          -joliet-long \
          -R \
          -V SPICE_TOOLS \
          -o "$out" \
          "$iso_root"
      '';

  domainXml = pkgs.writeText "${domainName}.xml" (
    import ./external-windows-domain-xml.nix {
      inherit domainName memoryKiB guestToolsIso;
      uuid = cfg.uuid;
      vcpus = cfg.vcpus;
      diskById = cfg.diskById;
      ovmfCode = "${ovmf}/FV/OVMF_CODE.fd";
      ovmfVars = "${ovmf}/FV/OVMF_VARS.ms.fd";
    }
  );

  launcher = pkgs.writeShellApplication {
    name = "external-windows";
    runtimeInputs = with pkgs; [
      coreutils
      gnugrep
      jq
      libnotify
      libvirt
      util-linux
      udisks
      virt-viewer
      zenity
    ];
    text = ''
      export EXTERNAL_WINDOWS_DOMAIN=${lib.escapeShellArg domainName}
      export EXTERNAL_WINDOWS_DISK=${lib.escapeShellArg cfg.diskById}
      export EXTERNAL_WINDOWS_CONNECTION=qemu:///system
    ''
    + builtins.readFile ../../scripts/external-windows.sh;
  };

  desktopItem = pkgs.makeDesktopItem {
    name = "external-windows-11";
    desktopName = "External Windows 11";
    genericName = "Virtual Machine";
    comment = "Safely unmount and start the aigo U397 Windows installation";
    exec = "${lib.getExe launcher}";
    icon = "computer";
    categories = [
      "System"
      "Emulator"
    ];
    terminal = false;
    startupNotify = true;
  };
in
{
  virtualisation.containers = {
    enable = true;
    registries.settings = {
      unqualified-search-registries = [ "docker.io" ];
    };
  };

  virtualisation.podman = {
    enable = true;
    dockerCompat = true;
    defaultNetwork.settings.dns_enabled = true;
  };

  virtualisation.libvirtd = {
    enable = true;
    onBoot = "ignore";
    qemu = {
      package = pkgs.qemu_kvm;
      runAsRoot = false;
      swtpm.enable = true;
    };
  };

  virtualisation.spiceUSBRedirection.enable = true;
  programs.virt-manager.enable = true;
  security.polkit.enable = true;

  users.users.${hostProfile.user.userName}.extraGroups = [ "libvirtd" ];

  services.udev.extraRules = ''
    ACTION=="add|change", SUBSYSTEM=="block", ENV{ID_SERIAL_SHORT}=="${cfg.diskSerial}", GROUP="qemu-libvirtd", MODE="0660", ENV{UDISKS_AUTO}="0"
  '';

  environment.systemPackages = [
    desktopItem
    launcher
    pkgs.podman-compose
    pkgs.virt-viewer
  ];

  systemd.services.libvirtd.wantedBy = lib.mkForce [ ];

  systemd.services.external-windows-libvirt-domain = {
    description = "Define the external Windows 11 libvirt domain";
    wantedBy = [ "libvirtd.service" ];
    partOf = [ "libvirtd.service" ];
    requires = [
      "external-windows-device-permissions.service"
      "libvirtd.service"
    ];
    after = [
      "external-windows-device-permissions.service"
      "libvirtd.service"
    ];
    restartTriggers = [ domainXml ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };
    script = ''
      ${pkgs.libvirt}/bin/virsh --connect qemu:///system define ${domainXml}
    '';
  };

  systemd.services.external-windows-device-permissions = {
    description = "Apply permissions for the external Windows disk";
    wantedBy = [ "multi-user.target" ];
    after = [ "systemd-udevd.service" ];
    before = [ "external-windows-libvirt-domain.service" ];
    serviceConfig.Type = "oneshot";
    script = ''
      ${pkgs.systemd}/bin/udevadm trigger \
        --action=change \
        --subsystem-match=block \
        --property-match=ID_SERIAL_SHORT=${lib.escapeShellArg cfg.diskSerial} \
        --settle
    '';
  };
}
