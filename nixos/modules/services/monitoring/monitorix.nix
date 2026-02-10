{
  config,
  pkgs,
  lib,
  ...
}:
let
  cfg = config.services.monitorix;
  mergedConfig = lib.foldl' lib.recursiveUpdate { } [
    (import "${cfg.package}/etc/monitorix/monitorix.nix")
    {
      base_dir = "/var/lib/monitorix/www/"; # monitorix generates the index.html and 'monitorix.conf.path' on startup for monitorix.cgi to use. This directory must be writable.
      base_lib = "/var/lib/monitorix/"; # monitorix writes .rrd files to this directory, so it must be writable.
      httpd_builtin.user = "${cfg.user}";
      httpd_builtin.group = "${cfg.group}";
      # leave the log files blank to log through the systemd service
      log_file = "";
      httpd_builtin.log_file = "";
      include_dir = "";
    }
    cfg.config
  ];
  # converts an attribute-set into a formatted perl Config::General string. See also https://metacpan.org/pod/Config::General#CONFIG-FILE-FORMAT
  genPerlConfigGeneral =
    attrs: indentStr:
    builtins.concatStringsSep "" (
      lib.mapAttrsToList (
        k: v:
        # note: the '=' between keys/values is significant. Without it, empty strings are read as uninitialized values.
        if builtins.isAttrs v then
          indentStr + "<${k}>\n" + (genPerlConfigGeneral v (indentStr + "  ")) + indentStr + "</${k}>\n"
        else if builtins.isList v then
          indentStr + k + " = " + (builtins.concatStringsSep ", " (builtins.map builtins.toString v)) + "\n"
        else
          indentStr + k + " = " + (builtins.toString v) + "\n"
      ) attrs
    );
  mergedConfigFile = pkgs.writeText "monitorix.conf" (genPerlConfigGeneral mergedConfig "");
  # set up the www directory on service start, if the default directory is used.
  initWwwSh =
    if (mergedConfig.base_dir == "/var/lib/monitorix/www/") then
      [
        "${pkgs.coreutils}/bin/mkdir -p /var/lib/monitorix/www/"
        "${pkgs.rsync}/bin/rsync -a --delete ${cfg.package}/var-default/www/ /var/lib/monitorix/www/"
      ]
    else
      [ ];
in
{
  options.services.monitorix = {
    enable = lib.mkEnableOption "Monitorix server";

    package = lib.mkPackageOption pkgs "Monitorix" { default = "monitorix"; };

    user = lib.mkOption {
      type = lib.types.str;
      default = "monitorix";
      description = "User account under which monitorix runs.";
    };

    group = lib.mkOption {
      type = lib.types.str;
      default = "monitorix";
      description = "Group under which monitorix runs.";
    };

    openFirewall = lib.mkEnableOption "open the config.httpd_builtin.port (default 8080) over TCP in the firewall";

    config = lib.mkOption {
      default = { };
      example = {
        title = "Example monitorix config";
        httpd_builtin = {
          port = 8081;
        };
        graph_enable.disk = "y";
        disk.list."0" = "/dev/sda, /dev/sdb";
        fs.list."0" = "/, swap, /mnt/example";
      };
      description = ''
        An attributeset that is merged with the default [monitorix.conf](https://github.com/mikaku/Monitorix/blob/master/monitorix.conf).
        Refer to the [Monitorix manpage](https://www.monitorix.org/manpage.html) for an explanation of each option.
      '';
      type = lib.types.attrs;
    };
  };
  config = lib.mkIf cfg.enable {
    systemd.tmpfiles.settings.monitorix = {
      "${mergedConfig.base_lib}"."d" = {
        mode = "755";
        inherit (cfg) user group;
      };
    };

    systemd.services.monitorix = {
      description = "Monitorix";
      documentation = [ "man:monitorix(8)" ];
      after = [ "network-online.target" ];
      requires = [ "network-online.target" ];
      restartTriggers = [
        mergedConfigFile
        cfg.package
      ];
      path = with pkgs; [
        iptables
        iproute2
        procps
        gawk
        coreutils
        smartmontools
        hddtemp
      ];
      serviceConfig = {
        Type = "forking";
        ExecStartPre = initWwwSh;
        ExecStart = "${cfg.package}/bin/monitorix -c ${mergedConfigFile} -p /run/monitorix.pid";
        PIDFile = "/run/monitorix.pid";
      };
      wantedBy = [ "multi-user.target" ];
    };

    users.users = lib.mkIf (cfg.user == "monitorix") {
      monitorix = {
        inherit (cfg) group;
        isSystemUser = true;
      };
    };
    users.groups = lib.mkIf (cfg.group == "monitorix") {
      monitorix = { };
    };

    networking.firewall.allowedTCPPorts = lib.mkIf cfg.openFirewall (
      lib.optionals (mergedConfig.httpd_builtin.enabled == "y") [ mergedConfig.httpd_builtin.port ]
    );
  };
  meta.maintainers = with lib.maintainers; [ BlazingTwist ];
}
