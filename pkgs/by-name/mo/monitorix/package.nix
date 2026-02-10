{
  stdenv,
  fetchFromGitHub,
  gitUpdater,
  lib,
  perl,
  rrdtool,
  writeText,
  makeWrapper,
}:
let
  # dependencies as per https://www.monitorix.org/installation.html
  perlEnv = perl.withPackages (p: [
    # p.libwwwperl # (causes a collision if uncommented)
    p.MailTools
    p.MIMELiteHTML
    p.DBI
    p.XMLSimple
    p.ConfigGeneral
    p.HTTPServerSimple
    p.IOSocketSSL
    rrdtool
  ]);
  # This reads the default monitorix.conf and converts it into an attribute-set.
  # The primary use-case for this is merging/reading defaults in the monitorix module.
  confToAttrs = writeText "confToAttrs.pl" ''
    use Config::General;
    use Scalar::Util qw(looks_like_number);

    sub write_conf {
        my ($data, $indent) = @_;
        $indent //= 0;

        my $pad = '  ' x $indent;
        my $out = "{\n";

        keys %$data;
        while(my($key, $val) = each %$data) {
            if (ref $val eq 'HASH') {
                $out .= sprintf(
                    "%s  \"%s\" = %s;\n", $pad, $key, write_conf($val, $indent + 1)
                );
            } else {
                $val =~ s/"/\\"/g;
                $out .= sprintf(
                    "%s  \"%s\" = \"%s\";\n", $pad, $key, $val
                );
            }
        }

        $out .= "$pad}";
        return $out;
    }

    my ($confFile, $attrsFile) = @ARGV;
    my $conf = Config::General->new($confFile);
    my %confHash = $conf->getall;
    my $fh;
    open($fh, '>', $attrsFile) or die $!;
    print $fh write_conf(\%confHash);
    close($fh);
  '';
in
stdenv.mkDerivation (finalAttrs: {
  pname = "monitorix";
  version = "3.16.0";

  src = fetchFromGitHub {
    owner = "mikaku";
    repo = "Monitorix";
    tag = "v${finalAttrs.version}";
    hash = "sha256-ESY5k0b65OR5Dg4h00uZNlA3EGmimIyG+wL6WNsko+I=";
  };

  buildInputs = [
    perlEnv
  ];
  nativeBuildInputs = [
    perlEnv
    makeWrapper
  ];

  dontBuild = true; # The makefile has no build step. Monitorix is installed as cgi scripts and perl source files.
  makeFlags = [
    "PREFIX=$(out)"
    "CONFDIR=$(out)/etc"
    "BASEDIR=$(out)/var-default"
    "LIBDIR=$(out)/lib/monitorix"
    "DBDIR=$(out)/var-db"
  ];
  installTargets = "install-bin install-man install-docs";
  postInstall = ''
    wrapProgram $out/bin/monitorix --prefix PERL5LIB : "$out/lib/monitorix"

    perl ${confToAttrs} $out/etc/monitorix/monitorix.conf $out/etc/monitorix/monitorix.nix
  '';

  passthru.updateScript = gitUpdater { rev-prefix = "v"; };

  meta = {
    description = "A lightweight system monitoring tool";
    homepage = "https://www.monitorix.org/";
    downloadPage = "https://www.monitorix.org/downloads.html";
    changelog = "https://github.com/mikaku/Monitorix/releases/tag/v${finalAttrs.version}";
    license = lib.licenses.gpl2Only;
    maintainers = with lib.maintainers; [ BlazingTwist ];
    mainProgram = "monitorix";
  };
})
