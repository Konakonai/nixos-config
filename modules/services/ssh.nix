{ hostProfile, ... }:

let
  inherit (hostProfile.user) userName;
in
{
  services.openssh = {
    enable = true;
    openFirewall = false;
    settings = {
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
      PermitRootLogin = "no";
      AllowUsers = [ userName ];
    };
  };

  networking.firewall.interfaces.tailscale0.allowedTCPPorts = [ 22 ];

  users.users.${userName}.openssh.authorizedKeys.keys = [
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIJa5sDBFnLm2PmO0iVLfZY6u46RtDN9+uJXZlfp+piN2 u0_a201@nonom"
  ];
}
