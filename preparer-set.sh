#!/bin/bash
# Prépare le set : copie Musique (clé USB) -> ~/Music/Set Nouvel An, vérifie,
# puis crée et contrôle rekordbox-mac.xml.
#
#   bash preparer-set.sh
#
# Ne modifie et ne supprime rien sur la clé. N'écrase rien sur le Mac.
# Ne touche pas à la base de données de rekordbox.
# Compatible avec le bash 3.2 et le perl fournis avec macOS.

set -u
export LC_ALL=C

VOLUMES="${VOLUMES_DIR:-/Volumes}"      # modifiable seulement pour les tests
NOM_DEST="Set Nouvel An"
DEST="$HOME/Music/$NOM_DEST"
XML_MAC="$DEST/rekordbox-mac.xml"
ATTENDU_MP3=808
ATTENDU_XML=804
MIN_LIBRE=6000000000                    # 6 Go
ANCIEN="file://localhost/H:/Musique/"

ALERTES=0
titre()  { printf '\n== %s\n' "$1"; }
ok()     { printf '  OK      %s\n' "$1"; }
info()   { printf '          %s\n' "$1"; }
alerte() { printf '  ALERTE  %s\n' "$1"; ALERTES=$((ALERTES + 1)); }
stop()   { printf '\n  ARRET   %s\n' "$1"; exit 1; }
go()     { awk -v o="$1" 'BEGIN { printf "%.2f Go", o / 1000000000 }'; }

for outil in perl xmllint find df cp cmp awk; do
  command -v "$outil" >/dev/null 2>&1 || stop "L'outil '$outil' est introuvable sur ce Mac."
done

# ---------------------------------------------------------------- 1. La clé
titre "1. Recherche de la clé USB"
CLES=()
for v in "$VOLUMES"/*; do
  [ -L "$v" ] && continue
  [ -f "$v/Musique/rekordbox.xml" ] && CLES+=("$v")
done
if [ "${#CLES[@]}" -eq 0 ]; then
  info "Volumes visibles :"
  ls -1 "$VOLUMES" 2>/dev/null | sed 's/^/            - /'
  stop "Aucun volume ne contient Musique/rekordbox.xml. Vérifie que la clé est branchée, et que le Terminal a le droit de la lire (Réglages Système > Confidentialité et sécurité > Fichiers et dossiers > Terminal > Volumes amovibles)."
fi
CLE="${CLES[0]}"
if [ "${#CLES[@]}" -gt 1 ]; then
  info "Plusieurs volumes correspondent :"
  i=1
  for v in "${CLES[@]}"; do printf '            %d) %s\n' "$i" "$v"; i=$((i + 1)); done
  printf '  Lequel utiliser ? (numéro) '
  read -r n || n=""
  case "$n" in ''|*[!0-9]*) stop "Choix non valide." ;; esac
  { [ "$n" -ge 1 ] && [ "$n" -le "${#CLES[@]}" ]; } || stop "Choix non valide."
  CLE="${CLES[$((n - 1))]}"
fi
SRC="$CLE/Musique"
ok "Clé trouvée : $CLE"

# ------------------------------------------------------- 2. Espace et copie
titre "2. Espace libre et copie"
COPIER=1
TRAVAIL="$DEST"
if [ -e "$DEST" ] || [ -L "$DEST" ]; then
  info "Ce dossier existe déjà : $DEST"
  info "Il ne sera pas écrasé."
  printf '  Continuer avec ce dossier tel quel, sans rien recopier ? (o/N) '
  read -r rep || rep=""
  case "$rep" in o|O|oui|Oui|OUI) COPIER=0 ;; *) stop "Rien n'a été modifié." ;; esac
  [ -d "$DEST" ] || stop "$DEST n'est pas un dossier."
fi

if [ "$COPIER" -eq 1 ]; then
  mkdir -p "$HOME/Music" || stop "Impossible d'accéder à $HOME/Music."
  LIBRE=$(df -Pk "$HOME/Music" | awk 'NR == 2 { printf "%.0f", $4 * 1024 }')
  TAILLE=$(du -sk "$SRC" 2>/dev/null | awk '{ printf "%.0f", $1 * 1024 }')
  [ -n "$LIBRE" ] || stop "Impossible de lire l'espace libre."
  info "Libre sur le Mac : $(go "$LIBRE") ; dossier à copier : $(go "${TAILLE:-0}")"
  [ "$LIBRE" -ge "$MIN_LIBRE" ] || stop "Il faut au moins 6 Go libres. Rien n'a été copié."
  [ "$LIBRE" -gt "${TAILLE:-0}" ] || stop "Le dossier est plus gros que l'espace libre. Rien n'a été copié."
  ok "Assez d'espace"

  # Copie sous un nom provisoire : le nom final n'apparaît que si tout est vérifié.
  TRAVAIL="$HOME/Music/$NOM_DEST (copie en cours $$)"
  [ -e "$TRAVAIL" ] && stop "$TRAVAIL existe déjà."
  info "Copie en cours, laisse la clé branchée..."
  if cp -R "$SRC" "$TRAVAIL"; then ok "Copie terminée"
  else alerte "cp a signalé une erreur (voir ci-dessus) ; la vérification va dire si un MP3 manque"; fi
fi

# ------------------------------------------------------- 3. Vérification MP3
titre "3. Vérification des MP3 (nombre et tailles)"
perl -MFile::Find -e '
  use strict; use warnings;
  my ($src, $dst, $attendu) = @ARGV;
  my $liste = sub {
    my $base = shift; my %f;
    find({ no_chdir => 1, wanted => sub {
      my $p = $File::Find::name;
      return if $p =~ m{/\._[^/]*\z} || $p !~ /\.mp3\z/i || !-f $p;
      $f{substr($p, length($base) + 1)} = -s $p;
    } }, $base);
    return \%f;
  };
  my ($s, $d) = ($liste->($src), $liste->($dst));
  my ($ns, $nd, $ko) = (scalar keys %$s, scalar keys %$d, 0);
  printf "          Clé : %d MP3 ; Mac : %d MP3 ; attendu : %d\n", $ns, $nd, $attendu;
  for my $r (sort keys %$s) {
    my $t = -f "$dst/$r" ? -s "$dst/$r" : undef;
    if    (!defined $t)    { $ko++; print "  MANQUE  $r\n" }
    elsif ($t != $s->{$r}) { $ko++; print "  TAILLE  $r : clé $s->{$r}, Mac $t\n" }
  }
  exit(($ko || $ns != $nd) ? 1 : $ns != $attendu ? 2 : 0);
' "$SRC" "$TRAVAIL" "$ATTENDU_MP3"
case $? in
  0) ok "Les $ATTENDU_MP3 MP3 sont sur le Mac, avec les mêmes tailles" ;;
  2) alerte "La copie est identique à la clé, mais la clé ne contient pas $ATTENDU_MP3 MP3" ;;
  *) [ "$COPIER" -eq 1 ] && info "La copie incomplète est restée ici : $TRAVAIL"
     stop "La copie ne correspond pas à la clé. Je m'arrête avant l'étape du XML." ;;
esac
cmp -s "$SRC/rekordbox.xml" "$TRAVAIL/rekordbox.xml" \
  || stop "rekordbox.xml est différent entre la clé et le Mac (dossier : $TRAVAIL)."
ok "rekordbox.xml est identique à celui de la clé"

if [ "$COPIER" -eq 1 ]; then
  [ -e "$DEST" ] && stop "$DEST est apparu pendant la copie. La copie vérifiée est ici : $TRAVAIL"
  mv "$TRAVAIL" "$DEST" || stop "Impossible de renommer $TRAVAIL."
  ok "Dossier prêt : $DEST"
fi

# ------------------------------------------------------ 4. rekordbox-mac.xml
titre "4. Création de rekordbox-mac.xml"
NOUVEAU="file://localhost$(perl -e '
  my $p = $ARGV[0]; $p =~ s{([^A-Za-z0-9/._~-])}{sprintf "%%%02X", ord $1}ge; print $p' "$DEST")/"
info "$ANCIEN"
info "-> $NOUVEAU"

TMP=$(mktemp -d "${TMPDIR:-/tmp}/set.XXXXXX") || stop "Impossible de créer un dossier temporaire."
trap 'rm -rf "$TMP"' EXIT

# Seul le début des chemins change (attribut Location ; et Key, si une playlist
# désigne ses morceaux par leur chemin au lieu de leur numéro).
perl -e '
  use strict; use warnings;
  my ($in, $out, $a, $b) = @ARGV;
  open my $i, "<:raw", $in or die "$in: $!"; local $/; my $x = <$i>;
  my %n = (Location => 0, Key => 0);
  $x =~ s{(\s(Location|Key)\s*=\s*["\x27])\Q$a\E}{ $n{$2}++; $1 . $b }ge;
  open my $o, ">:raw", $out or die "$out: $!"; print $o $x; close $o or die $!;
  print "          Chemins remplacés : $n{Location}";
  print " (+ $n{Key} dans les playlists)" if $n{Key};
  print "\n";
  # Preuve : en remettant l ancien début, on doit retrouver le fichier d origine.
  open $i, "<:raw", $in or die $!; my $orig = <$i>;
  $x =~ s{(\s(?:Location|Key)\s*=\s*["\x27])\Q$b\E}{$1$a}g;
  exit($x eq $orig ? 0 : 1);
' "$DEST/rekordbox.xml" "$TMP/mac.xml" "$ANCIEN" "$NOUVEAU" \
  || stop "Le remplacement a changé autre chose que le début des chemins. Fichier non créé."
ok "Rien d'autre n'a changé dans le fichier"

if [ -e "$XML_MAC" ]; then
  if cmp -s "$TMP/mac.xml" "$XML_MAC"; then
    ok "rekordbox-mac.xml existait déjà, identique"
  else
    printf '  rekordbox-mac.xml existe déjà et il est différent. Le remplacer ? (o/N) '
    read -r rep || rep=""
    case "$rep" in
      o|O|oui|Oui|OUI) cp "$TMP/mac.xml" "$XML_MAC" || stop "Écriture impossible." ;;
      *) stop "rekordbox-mac.xml n'a pas été remplacé." ;;
    esac
  fi
else
  cp "$TMP/mac.xml" "$XML_MAC" || stop "Écriture impossible."
fi
ok "Fichier en place"

# -------------------------------------------------------------- 5. Contrôles
titre "5. Contrôle de rekordbox-mac.xml"
if xmllint --noout --huge "$XML_MAC"; then ok "XML valide (bien formé)"
else stop "Le XML n'est pas valide. Ne l'importe pas."; fi

perl -MFile::Find -e '
  use strict; use warnings;
  my ($xml, $dest, $attendu) = @ARGV;
  open my $i, "<:raw", $xml or die $!; my $x = do { local $/; <$i> };
  my %e = (amp => "&", lt => "<", gt => ">", quot => "\"", apos => "\x27");
  my $ent = sub {
    my $s = shift; return "" unless defined $s;
    $s =~ s{&(?:#x([0-9A-Fa-f]+)|#([0-9]+)|(amp|lt|gt|quot|apos));}{
      if (defined $3) { $e{$3} }
      else { my $c = chr(defined $1 ? hex $1 : $2); utf8::encode($c); $c } }ge;
    return $s;
  };
  my (%t, @ordre, $cour, @pile, @pl, $ko, %vu); $ko = 0;
  $x =~ s/<!--.*?-->//gs;
  while ($x =~ m{<(/?)(NODE|TRACK|POSITION_MARK)\b((?:\s+[\w:.-]+\s*=\s*(?:"[^"]*"|\x27[^\x27]*\x27))*)\s*(/?)>}g) {
    my ($fin, $tag, $brut, $vide) = ($1, $2, $3, $4);
    my %a; while ($brut =~ /([\w:.-]+)\s*=\s*(?:"([^"]*)"|\x27([^\x27]*)\x27)/g) { $a{$1} = $ent->(defined $2 ? $2 : $3) }
    if ($tag eq "NODE") {
      if ($fin) { pop @pile; next }
      my $n = { nom => $a{Name}, type => $a{Type}, prof => scalar @pile, cles => [] };
      push @pl, $n; push @pile, $n unless $vide;
    } elsif ($tag eq "TRACK" && !$fin) {
      if (defined $a{Location}) { $cour = { %a, hot => [] }; push @ordre, $cour; $t{$a{TrackID}} = $t{$a{Location}} = $cour }
      elsif (defined $a{Key} && @pile) { push @{ $pile[-1]{cles} }, $a{Key} }
    } elsif ($tag eq "POSITION_MARK" && !$fin && $cour && defined $a{Num} && $a{Num} >= 0) {
      push @{ $cour->{hot} }, \%a;
    }
  }
  my $ok = 0;
  for my $m (@ordre) {
    my $p = $m->{Location};
    my $local = $p =~ s{^file://localhost(?=/)}{};
    $p =~ s/%([0-9A-Fa-f]{2})/chr hex $1/ge;
    if ($local && index($p, "$dest/") == 0 && -f $p) { $ok++; my @s = stat _; $vu{"$s[0]:$s[1]"} = 1 }
    else { $ko++; print "  ABSENT  $p\n" }
  }
  my $n = @ordre;
  print "          Chemins qui mènent à un fichier : $ok sur $n (attendu : $attendu)\n";
  $ko++ if $n != $attendu;

  my @hors;
  find({ no_chdir => 1, wanted => sub {
    my $p = $File::Find::name;
    return if $p =~ m{/\._[^/]*\z} || $p !~ /\.mp3\z/i || !-f $p;
    my @s = stat _; push @hors, substr($p, length($dest) + 1) unless $vu{"$s[0]:$s[1]"};
  } }, $dest);
  if (@hors) {
    print "          MP3 copiés mais absents du XML (à ajouter à la main si tu les veux) : " . @hors . "\n";
    my $k = 0; for (sort @hors) { last if ++$k > 20; print "            - $_\n" }
  }

  my @listes = grep { defined $_->{type} && $_->{type} eq "1" } @pl;
  print "\n          Playlists : " . @listes . "\n";
  for my $p (@pl) {
    next if ($p->{nom} // "") eq "ROOT" && $p->{prof} == 0;
    my $perdus = grep { !$t{$_} } @{ $p->{cles} };
    $ko++ if $perdus;
    print "            " . ("  " x $p->{prof}) . ($p->{nom} // "?")
      . (($p->{type} // "") eq "1" ? " (" . @{ $p->{cles} } . ")" : " /")
      . ($perdus ? "  <- $perdus morceau(x) introuvable(s) dans la collection" : "") . "\n";
  }
  my ($sg) = grep { lc($_->{nom} // "") eq "speed garage" } @listes;
  if ($sg) {
    print "\n          Pour le test, playlist \"$sg->{nom}\" :\n";
    for my $m (map { $t{$_} // () } @{ $sg->{cles} }) {
      print "            - " . join(" - ", grep { length } map { $_ // "" } @$m{qw(Artist Name)})
        . " | BPM " . ($m->{AverageBpm} // "?") . " | " . ($m->{Tonality} // "?") . "\n";
      my @h = sort { $a->{Num} <=> $b->{Num} } @{ $m->{hot} };
      print "              hot cues : " . (@h ? join("  ", map {
        my $s = $_->{Start} // 0; sprintf "%s=%d:%06.3f", chr(65 + $_->{Num}), int($s / 60), $s - 60 * int($s / 60) } @h) : "aucun") . "\n";
    }
  } else { print "\n          Pas de playlist \"Speed Garage\" dans le XML.\n"; $ko++ }
  exit($ko ? 1 : 0);
' "$XML_MAC" "$DEST" "$ATTENDU_XML"
if [ $? -eq 0 ]; then ok "Tous les chemins et toutes les playlists sont bons"
else alerte "Au moins un contrôle a échoué (détail ci-dessus)"; fi

# ------------------------------------------------------------------- Bilan
titre "Bilan"
for app in /Applications/rekordbox*.app /Applications/rekordbox*/rekordbox*.app; do
  [ -f "$app/Contents/Info.plist" ] || continue
  ver=$(defaults read "$app/Contents/Info" CFBundleShortVersionString 2>/dev/null)
  info "rekordbox installé : ${ver:-version inconnue} ($app)"
done
info "Fichier à donner à rekordbox :"
printf '\n%s\n\n' "$XML_MAC"
if [ "$ALERTES" -eq 0 ]; then echo "  TOUT EST BON. Tu peux passer à rekordbox."
else echo "  $ALERTES ALERTE(S). Lis-les avant d'importer."; exit 2; fi
