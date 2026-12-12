{
  config,
  lib,
  lilyaTheme,
  pkgs,
  ...
}:

let
  zenBin = lib.getExe config.programs.zen-browser.package;
  zen = pkgs.writeShellScript "zen-beta-igpu" ''
    if [ -z "''${__NV_PRIME_RENDER_OFFLOAD:-}" ] && [ -r /run/opengl-driver/share/glvnd/egl_vendor.d/50_mesa.json ]; then
      export __EGL_VENDOR_LIBRARY_FILENAMES=/run/opengl-driver/share/glvnd/egl_vendor.d/50_mesa.json
    fi
    exec ${zenBin} "$@"
  '';
in
{
  programs.zen-browser = {
    enable = true;
    setAsDefaultBrowser = true;

    profiles.default = {
      id = 0;
      name = "Default Profile";
      path = "i41yvfec.Default Profile";
      isDefault = true;

      settings = {
        "toolkit.legacyUserProfileCustomizations.stylesheets" = true;
        "browser.tabs.allow_transparent_browser" = false;
        "widget.wayland.opaque-region.enabled" = true;
        "zen.widget.linux.transparency" = false;

        "font.default.zh-CN" = "sans-serif";
        "font.name.sans-serif.zh-CN" = lilyaTheme.fonts.cjkSans;
        "font.name.serif.zh-CN" = lilyaTheme.fonts.cjkSerif;
        "font.name.monospace.zh-CN" = lilyaTheme.fonts.mono;
        "font.name.sans-serif.x-western" = lilyaTheme.fonts.sans;
        "font.name.serif.x-western" = lilyaTheme.fonts.serif;
        "font.name.monospace.x-western" = lilyaTheme.fonts.mono;

        "layout.spellcheckDefault" = 0;

        "browser.startup.page" = 1;
        "browser.sessionstore.resume_from_crash" = false;
        "browser.sessionstore.resume_session_once" = false;

        "network.dns.disableIPv6" = true;
        "media.peerconnection.ice.default_address_only" = true;
        "media.peerconnection.ice.no_host" = true;
      };
    };
  };

  xdg.desktopEntries."zen-beta" = lib.mkForce {
    name = "Zen Browser (Beta)";
    genericName = "Web Browser";
    comment = "Browse the Web";
    exec = "${zen} %U";
    icon = "zen-browser";
    terminal = false;
    type = "Application";
    categories = [
      "Network"
      "WebBrowser"
    ];
    mimeType = [
      "text/html"
      "text/xml"
      "application/xhtml+xml"
      "application/xml"
      "application/pdf"
      "x-scheme-handler/http"
      "x-scheme-handler/https"
      "x-scheme-handler/chrome"
    ];
    settings = {
      StartupNotify = "true";
      StartupWMClass = "zen-beta";
    };
    actions = {
      "new-private-window" = {
        name = "New Private Window";
        exec = "${zen} --private-window %U";
      };
      "new-window" = {
        name = "New Window";
        exec = "${zen} --new-window %U";
      };
      "profile-manager-window" = {
        name = "Profile Manager";
        exec = "${zen} --ProfileManager";
      };
    };
  };

  home.activation.removeZenUserappDesktop = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    rm -f "$HOME"/.local/share/applications/userapp-Zen-*.desktop
  '';
}
