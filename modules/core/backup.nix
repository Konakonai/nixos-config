{
  config,
  hostProfile,
  lib,
  pkgs,
  ...
}:

let
  home = hostProfile.user.homeDirectory;
  openlistDir = hostProfile.services.openlistDataDir;
  noctaliaDir = "${home}/.local/state/noctalia";

  unlockStale = extraOptions: ''
    ${lib.getExe pkgs.restic}${lib.concatMapStrings (o: " -o ${o}") extraOptions} unlock
  '';

  common = {
    passwordFile = config.age.secrets.restic-password.path;
    initialize = true;
    paths = [
      (dirOf hostProfile.secrets.identityFile)
      "${home}/.ssh"
      "${home}/.gnupg"
      "${home}/.local/share/keyrings"
      noctaliaDir
      openlistDir
      "${home}/.config/rclone"
      "/var/lib/libvirt/qemu/nvram"
      "/var/lib/libvirt/swtpm"
    ];
    exclude = [
      "${noctaliaDir}/clipboard"
      "${noctaliaDir}/plugin-cache"
      "${noctaliaDir}/plugins"
      "${noctaliaDir}/screen_recorder"
      "${openlistDir}/log"
      "${openlistDir}/temp"
    ];
    pruneOpts = [
      "--keep-daily 7"
      "--keep-weekly 5"
      "--keep-monthly 12"
    ];
    timerConfig = {
      OnCalendar = "*-*-* 19:00:00";
      Persistent = true;
      RandomizedDelaySec = "1h";
    };
  };
in

{
  age.secrets = {
    restic-password.file = ../../secrets/restic-password.age;
    restic-seoul-repository.file = ../../secrets/restic-seoul-repository.age;
    restic-seoul-ssh-key.file = ../../secrets/restic-seoul-ssh-key.age;
  };

  programs.ssh.knownHosts.restic-seoul.publicKey =
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIBoca/CVtUY/eyHO741yi/G/ORbX96WpoT8TV/rpjkdb";

  services.restic.backups = {
    seoul = common // rec {
      backupPrepareCommand = unlockStale extraOptions;
      repositoryFile = config.age.secrets.restic-seoul-repository.path;
      extraOptions = [
        "sftp.args='-i ${config.age.secrets.restic-seoul-ssh-key.path} -o IdentitiesOnly=yes -o HostKeyAlias=restic-seoul -o BatchMode=yes'"
      ];
    };

    gdrive = common // {
      backupPrepareCommand = ''
        ${pkgs.coreutils}/bin/install -m 0600 ${lib.escapeShellArg "${home}/.config/rclone/rclone.conf"} /run/restic-backups-gdrive/rclone.conf
        ${unlockStale [ ]}
      '';
      repository = "rclone:gdrive:restic/thinkbook";
      rcloneConfigFile = "/run/restic-backups-gdrive/rclone.conf";
    };
  };

  systemd.services =
    let
      serviceOverrides = {
        unitConfig = {
          StartLimitIntervalSec = "6h";
          StartLimitBurst = 4;
        };
        serviceConfig = {
          ProtectHome = "read-only";
          Restart = "on-failure";
          RestartSec = "1h";
        };
      };
    in
    {
      restic-backups-seoul = serviceOverrides;
      restic-backups-gdrive = lib.recursiveUpdate serviceOverrides {
        path = [ pkgs.rclone ];
        serviceConfig.RuntimeDirectoryMode = "0700";
      };
    };
}
