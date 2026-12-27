{
  config,
  lib,
  lilyaTheme,
  pkgs,
  ...
}:

let
  qtFont = family: size: "${family},${toString size},-1,5,50,0,0,0,0,0";
  kwriteconfig = "${pkgs.kdePackages.kconfig}/bin/kwriteconfig6";
  configHome = config.xdg.configHome;
in
{
  xdg.configFile."menus/applications.menu".text = ''
    <!DOCTYPE Menu PUBLIC "-//freedesktop//DTD Menu 1.0//EN"
      "http://www.freedesktop.org/standards/menu-spec/1.0/menu.dtd">
    <Menu>
      <Name>Applications</Name>
      <DefaultAppDirs/>
      <DefaultDirectoryDirs/>
      <DefaultMergeDirs/>
      <Include>
        <All/>
      </Include>
    </Menu>
  '';

  xdg.dataFile."konsole/Lilya.profile".text = ''
    [General]
    Name=Lilya
    Parent=FALLBACK/

    [Appearance]
    Font=${qtFont lilyaTheme.fonts.mono lilyaTheme.fonts.terminalSize}
  '';

  home.activation.configureDolphinKde = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    mkdir -p ${lib.escapeShellArg configHome}

    ${kwriteconfig} --file ${lib.escapeShellArg "${configHome}/dolphinrc"} --group General --key GlobalViewProps --type bool true
    ${kwriteconfig} --file ${lib.escapeShellArg "${configHome}/dolphinrc"} --group IconsMode --key IconSize 48
    ${kwriteconfig} --file ${lib.escapeShellArg "${configHome}/dolphinrc"} --group IconsMode --key PreviewSize 64
    ${kwriteconfig} --file ${lib.escapeShellArg "${configHome}/dolphinrc"} --group IconsMode --key UseSystemFont --type bool false
    ${kwriteconfig} --file ${lib.escapeShellArg "${configHome}/dolphinrc"} --group IconsMode --key ViewFont ${
      lib.escapeShellArg (qtFont lilyaTheme.fonts.sans (lilyaTheme.fonts.size - 1))
    }
    ${kwriteconfig} --file ${lib.escapeShellArg "${configHome}/dolphinrc"} --group IconsMode --key TextWidthIndex 1
    ${kwriteconfig} --file ${lib.escapeShellArg "${configHome}/dolphinrc"} --group IconsMode --key MaximumTextLines 2

    ${kwriteconfig} --file ${lib.escapeShellArg "${configHome}/konsolerc"} --group "Desktop Entry" --key DefaultProfile Lilya.profile

    ${kwriteconfig} --file ${lib.escapeShellArg "${configHome}/kdeglobals"} --group General --key TerminalApplication ${lib.escapeShellArg (lib.getExe pkgs.kitty)}
    ${kwriteconfig} --file ${lib.escapeShellArg "${configHome}/kdeglobals"} --group General --key TerminalService ""
    ${kwriteconfig} --file ${lib.escapeShellArg "${configHome}/kdeglobals"} --group KDE --key widgetStyle ${lib.escapeShellArg lilyaTheme.theme.qtStyle}
    ${kwriteconfig} --file ${lib.escapeShellArg "${configHome}/kdeglobals"} --group Sounds --key Theme ${lib.escapeShellArg lilyaTheme.theme.sound}
  '';

  home.activation.refreshKServiceCache = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    ${pkgs.kdePackages.kservice}/bin/kbuildsycoca6 --noincremental >/dev/null
  '';
}
