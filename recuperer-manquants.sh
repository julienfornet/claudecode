#!/bin/bash
# Récupère les MP3 que macOS voit sur la clé mais ne sait pas ouvrir (noms accentués).
#
#   bash recuperer-manquants.sh
#
# La clé est seulement lue, jamais modifiée. N'écrase rien sur le Mac.
# 1er essai : copie normale, avec les différentes écritures des accents.
# 2e essai  : lecture directe de la clé (FAT32) ; macOS demande alors ton mot de passe.

set -u
export LC_ALL=C
VOLUMES="${VOLUMES_DIR:-/Volumes}"      # ces deux variables ne servent qu'aux tests
DISQUE="${DISQUE_TEST:-}"
DEST="$HOME/Music/Set Nouvel An"
XML="$DEST/rekordbox-mac.xml"
stop() { printf '\n  ARRET   %s\n' "$1"; exit 1; }

[ -f "$XML" ] || stop "Fichier introuvable : $XML"
CLE=""
for v in "$VOLUMES"/*; do
  [ -L "$v" ] && continue
  if [ -f "$v/Musique/rekordbox.xml" ] && cmp -s "$v/Musique/rekordbox.xml" "$DEST/rekordbox.xml"; then CLE="$v"; break; fi
done
[ -n "$CLE" ] || stop "Clé introuvable. Branche-la puis relance."

TMP=$(mktemp -d "${TMPDIR:-/tmp}/rec.XXXXXX") || stop "Dossier temporaire impossible."
trap 'rm -rf "$TMP"' EXIT

cat > "$TMP/liste.pl" <<'PERL'
use strict; use warnings;
my ($xml, $dest) = @ARGV;
my %e = (amp => "&", lt => "<", gt => ">", quot => "\"", apos => "'");
open my $i, "<:raw", $xml or die $!; my $x = do { local $/; <$i> };
while ($x =~ /\sLocation\s*=\s*(?:"([^"]*)"|'([^']*)')/g) {
  my $p = defined $1 ? $1 : $2;
  $p =~ s{&(?:#x([0-9A-Fa-f]+)|#([0-9]+)|(amp|lt|gt|quot|apos));}{
    if (defined $3) { $e{$3} } else { my $c = chr(defined $1 ? hex $1 : $2); utf8::encode($c); $c } }ge;
  $p =~ s{^file://localhost}{}; $p =~ s/%([0-9A-Fa-f]{2})/chr hex $1/ge;
  next if index($p, "$dest/") != 0 || -f $p;
  print substr($p, length($dest) + 1), "\n";
}
PERL

cat > "$TMP/simple.pl" <<'PERL'
use strict; use warnings; use Unicode::Normalize qw(NFC NFD); use Encode qw(decode encode);
my ($base, $rel) = @ARGV;
my $u = decode("UTF-8", $rel);
my @noms = (encode("UTF-8", NFC($u)), encode("UTF-8", NFD($u)));
my ($d) = $rel =~ m{^(.*)/}; $d = defined $d ? "$d/" : "";
if (opendir my $h, "$base/$d") {
  for my $n (readdir $h) { my $v = eval { decode("UTF-8", "$d$n", 1) }; push @noms, "$d$n" if defined $v && NFC($v) eq NFC($u) }
}
for my $n (@noms) {
  open my $f, "<:raw", "$base/$n" or next;
  my ($t, $lu, $b) = (-s $f, 0); binmode STDOUT;
  while (my $r = read $f, $b, 1 << 20) { print $b or exit 3; $lu += $r }
  exit($lu && $lu == $t ? 0 : 3);
}
exit 1;
PERL

cat > "$TMP/fat32.pl" <<'PERL'
# Lecture seule d'un fichier sur une partition FAT32.
use strict; use warnings; use Unicode::Normalize qw(NFC NFD); use Encode qw(decode);
my ($dev, $rel) = @ARGV;
sysopen my $D, $dev, 0 or do { print STDERR "          lecture de la clé refusée : $!\n"; exit 4 };
binmode $D;
my $lire = sub {                         # positions et longueurs alignées sur 4096
  my ($pos, $len) = @_;
  my $a = $pos - $pos % 4096; my $n = $pos + $len - $a; $n += (4096 - $n % 4096) % 4096;
  my $buf = ""; defined sysseek($D, $a, 0) or die "seek: $!\n";
  while (length $buf < $n) { my $r = sysread $D, $buf, $n - length $buf, length $buf; die "lecture: $!\n" unless defined $r; last unless $r }
  length $buf >= $pos - $a + $len or die "fin du disque\n";
  return substr($buf, $pos - $a, $len);
};
my $boot = $lire->(0, 512);
my ($bps, $spc, $res, $nf) = unpack "x11 v C v C", $boot;
my $f16 = unpack "x22 v", $boot; my ($f32, $racine) = (unpack("x36 V", $boot), unpack("x44 V", $boot));
unless (substr($boot, 510, 2) eq "\x55\xAA" && $bps && $spc && !$f16 && $f32) { print STDERR "          la clé n'est pas en FAT32\n"; exit 5 }
my ($clu, $fat, $data) = ($bps * $spc, $res * $bps, ($res + $nf * $f32) * $bps);
my %c;
my $suivant = sub { my $o = $_[0] * 4; my $k = int($o / 65536);
  $c{$k} //= do { my $l = $f32 * $bps - $k * 65536; $lire->($fat + $k * 65536, $l < 65536 ? $l : 65536) };
  return unpack("V", substr($c{$k}, $o % 65536, 4)) & 0x0FFFFFFF };
my $chaine = sub { my ($n, $max) = @_; my @l; my %vu;
  while ($n >= 2 && $n < 0x0FFFFFF7) { die "chaîne en boucle\n" if $vu{$n}++; push @l, $n; last if defined $max && @l >= $max; $n = $suivant->($n) } return @l };
my $dossier = sub {
  my $raw = join "", map { $lire->($data + ($_ - 2) * $clu, $clu) } $chaine->($_[0]);
  my (@r, %l, $som);
  for (my $o = 0; $o + 32 <= length $raw; $o += 32) {
    my $e = substr $raw, $o, 32; my $p = ord $e; last if !$p;
    if ($p == 0xE5) { %l = (); next }
    my $at = ord substr $e, 11, 1;
    if ($at == 0x0F) { %l = () if $p & 0x40; $l{$p & 0x3F} = substr($e, 1, 10) . substr($e, 14, 12) . substr($e, 28, 4); $som = ord substr $e, 13, 1; next }
    if ($at & 0x08) { %l = (); next }
    my $s = 0; $s = ((($s & 1) << 7) + ($s >> 1) + ord) & 0xFF for split //, substr $e, 0, 11;
    my $nom;
    if (%l && $s == $som) { $nom = decode("UTF-16LE", join "", map { $l{$_} } sort { $a <=> $b } keys %l); $nom =~ s/\x{0}.*//s }
    else { my ($x, $y) = unpack "A8 A3", $e; $nom = decode("cp437", length $y ? "$x.$y" : $x) }
    %l = ();
    push @r, { nom => $nom, dir => $at & 0x10, clu => (unpack("v", substr $e, 20, 2) << 16) | unpack("v", substr $e, 26, 2), taille => unpack "V", substr $e, 28, 4 };
  }
  return @r };
my $sans = sub { my $s = NFD(lc $_[0]); $s =~ s/[^\x20-\x7E]//g; $s };
my @m = split m{/}, decode("UTF-8", $rel); my $ici = $racine; my $t;
while (@m) {
  my $n = shift @m; my @e = grep { !!$_->{dir} == !!@m } $dossier->($ici);
  my @t = grep { NFC(lc $_->{nom}) eq NFC(lc $n) } @e;
  @t = grep { $sans->($_->{nom}) eq $sans->($n) } @e unless @t;
  @t == 1 or do { print STDERR "          pas trouvé sur la clé (" . @t . " candidats)\n"; exit 6 };
  $t = $t[0]; $ici = $t->{clu};
}
my $reste = $t->{taille}; $reste or do { print STDERR "          fichier vide sur la clé\n"; exit 7 };
my $nb = int(($reste + $clu - 1) / $clu); my @l = $chaine->($t->{clu}, $nb);
@l == $nb or do { print STDERR "          fichier incomplet sur la clé\n"; exit 7 };
binmode STDOUT;
for my $n (@l) { my $d = $lire->($data + ($n - 2) * $clu, $clu); my $k = $reste < $clu ? $reste : $clu; print substr($d, 0, $k) or exit 3; $reste -= $k }
close STDOUT or exit 3;
PERL

perl "$TMP/liste.pl" "$XML" "$DEST" > "$TMP/liste.txt" || stop "Lecture de rekordbox-mac.xml impossible."
N=$(awk 'END { print NR }' "$TMP/liste.txt")
printf '\n== Morceaux manquants : %s\n' "$N"
[ "$N" -eq 0 ] && { echo "  TOUT EST BON : il ne manque rien."; exit 0; }

est_mp3() { perl -e 'open my $f, "<:raw", $ARGV[0] or exit 1; read $f, my $b, 3; exit(($b eq "ID3" || $b =~ /^\xFF[\xE0-\xFF]/) ? 0 : 1)' "$1"; }
ranger() {   # $1 = chemin relatif ; range $TMP/f à sa place, sans rien écraser
  [ -s "$TMP/f" ] && est_mp3 "$TMP/f" || { echo "  ECHEC   $1 (contenu lu : pas un MP3)"; return 1; }
  [ -e "$DEST/$1" ] && return 1
  mkdir -p "$(dirname "$DEST/$1")" && cp "$TMP/f" "$DEST/$1" && cmp -s "$TMP/f" "$DEST/$1" || { echo "  ECHEC   $1 (écriture)"; return 1; }
  echo "  OK      $1"
}

: > "$TMP/reste.txt"
while IFS= read -r r <&3; do
  if perl "$TMP/simple.pl" "$CLE/Musique" "$r" > "$TMP/f" 2>/dev/null; then ranger "$r" || echo "$r" >> "$TMP/reste.txt"
  else echo "$r" >> "$TMP/reste.txt"; fi
done 3< "$TMP/liste.txt"

if [ -s "$TMP/reste.txt" ]; then
  if [ -z "$DISQUE" ]; then
    id=$(df -P "$CLE" | awk 'NR == 2' | grep -oE 'disk[0-9]+(s[0-9]+)?' | head -1)
    [ -n "$id" ] || stop "Disque de la clé non identifié."
    DISQUE="/dev/r$id"
  fi
  echo
  echo "  La copie normale ne suffit pas : je lis la clé directement ($DISQUE, lecture seule)."
  echo "  Tape le mot de passe de ton Mac puis Entrée. Rien ne s'affiche quand tu tapes, c'est normal."
  sudo -v || stop "Mot de passe refusé. Rien n'a été modifié."
  while IFS= read -r r <&3; do
    if sudo perl "$TMP/fat32.pl" "$DISQUE" "Musique/$r" > "$TMP/f"; then ranger "$r"
    else echo "  ECHEC   $r"; fi
  done 3< "$TMP/reste.txt"
fi

RESTE=$(perl "$TMP/liste.pl" "$XML" "$DEST" | awk 'END { print NR }')
echo
if [ "$RESTE" -eq 0 ]; then echo "  TOUT EST BON. Tous les morceaux du XML sont sur le Mac."
else echo "  Il manque encore $RESTE morceau(x) sur $N. Copie-moi ce texte."; exit 2; fi
