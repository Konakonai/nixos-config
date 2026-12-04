{ hostProfile, pkgs, ... }:

let
  touhouGrubTheme = pkgs.lilya.touhou-grub-theme;
  touhouPlymouthTheme = pkgs.lilya.touhou-plymouth-theme;
in
{
  boot = {
    kernelPackages = pkgs.linuxPackages_latest;
    kernelModules = [ "tun" ];
    blacklistedKernelModules = hostProfile.kernel.blacklistedModules or [ ];

    consoleLogLevel = 0;

    plymouth = {
      enable = true;
      theme = "touhou_logo";
      themePackages = [ touhouPlymouthTheme ];
    };

    kernelParams = [
      "quiet"
      "udev.log_level=3"
      "rd.systemd.show_status=false"
      "systemd.show_status=false"
      "plymouth.use-simpledrm"
      "fbcon=vc:2-6"
      "vt.global_cursor_default=0"
    ];

    loader = {
      systemd-boot.enable = false;
      efi.canTouchEfiVariables = true;

      grub = {
        enable = true;
        efiSupport = true;
        configurationLimit = 30;
        theme = touhouGrubTheme;
        splashImage = ../../assets/boot-background.png;

        mirroredBoots = [
          {
            path = "/boot-grub";
            efiSysMountPoint = "/boot";
            efiBootloaderId = "NixOS-boot";
            devices = [ "nodev" ];
          }
        ];
        copyKernels = false;

        extraInstallCommands = ''
          grubBootId="$(
            ${pkgs.efibootmgr}/bin/efibootmgr \
              | ${pkgs.gawk}/bin/awk '/NixOS-boot|NixOS Boot Manager/ { id = $1; sub(/^Boot/, "", id); sub(/\*.*/, "", id); print id; exit }'
          )"

          if [ -n "$grubBootId" ]; then
            currentOrder="$(${pkgs.efibootmgr}/bin/efibootmgr | ${pkgs.gnused}/bin/sed -n 's/^BootOrder: //p')"
            restOrder="$(
              printf '%s\n' "$currentOrder" \
                | ${pkgs.gnused}/bin/sed \
                    -e "s/^$grubBootId,//" \
                    -e "s/,$grubBootId,/,/" \
                    -e "s/,$grubBootId$//" \
                    -e "s/^$grubBootId$//"
            )"

            if [ -n "$restOrder" ]; then
              desiredOrder="$grubBootId,$restOrder"
            else
              desiredOrder="$grubBootId"
            fi

            if [ -n "$currentOrder" ] && [ "$currentOrder" != "$desiredOrder" ]; then
              ${pkgs.efibootmgr}/bin/efibootmgr -o "$desiredOrder"
            fi
          fi

          ${pkgs.coreutils}/bin/install -Dm755 \
            /boot/EFI/NixOS-boot/grubx64.efi \
            /boot/EFI/BOOT/BOOTX64.EFI
        '';
      };
    };
  };

  environment.systemPackages = [ pkgs.efibootmgr ];
}
