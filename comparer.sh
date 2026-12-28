#!/bin/bash
# comparer.sh — le diff de deux runs du banc : ce qui est pareil, ce qui ne l'est pas.
#
#   comparer.sh <run A> <run B> [nom A] [nom B]
#   banc-max.sh --diff <run A> <run B>
#
# Un « run » est un dossier banc-max-<date> (ou le lien <mode> d'une campagne) : on y lit
# verdict.txt (l'echelle) et couverture.txt (qui fait quoi, d'apres les journaux).
#
# [2026-12-28] POURQUOI PAS UN DIFF D'OCTETS. Deux runs du banc complet ne sont jamais
# identiques a l'octet : horodatages, numeros de trame, et surtout l'ARM dans QEMU, qui
# avance a la vitesse de l'hote entre deux IT de trame (c54x_exe/src/rejouer.c le dit en
# tete). Ce qui doit se repeter, ce sont les VERDICTS :
#   1. l'echelle : chaque barreau rend le meme OK / ECHEC / SAUTE ;
#   2. la couverture : chaque fonction rend le meme GERE / DEGRADE / NON OBSERVE..., et le
#      meme chemin ROM / hote.
# Les compteurs (nombre de preuves, de symptomes, trames [a_dd]) sont montres a part : ils
# bougent d'un run a l'autre sans que ce soit une difference de comportement.
#
# Code de retour : 0 verdicts identiques, 1 au moins un verdict different, 2 run illisible.
A="${1:-}"; B="${2:-}"
[ -n "$A" ] && [ -n "$B" ] || { sed -n '2,6p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 2; }
NA="${3:-$(basename "$(readlink -f "$A")")}"; NB="${4:-$(basename "$(readlink -f "$B")")}"
[ "$NA" = "$NB" ] && { NA="A:$NA"; NB="B:$NB"; }
for d in "$A" "$B"; do
    [ -s "$d/verdict.txt" ] || { echo "comparer : $d/verdict.txt absent ou vide : ce n'est pas un run termine" >&2; exit 2; }
done
[ "$(readlink -f "$A")" = "$(readlink -f "$B")" ] && { echo "comparer : $A et $B sont le MEME dossier : il n'y a rien a comparer" >&2; exit 2; }

T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT

# echelle : « nom|verdict|detail »
echelle() { sed -n -E 's/^ *[0-9]+ ([a-z0-9-]+) +(OK|ECHEC|SAUTE|NON-TESTE) *(.*)$/\1|\2|\3/p' "$1/verdict.txt"; }
# couverture : « table/fonction|verdict|preuves|symptomes » ; la table (couverture, chemin) prefixe
# le nom, « vocodage » est dans les deux.
couverture() {
    [ -s "$1/couverture.txt" ] || return 0
    awk '
        /^chemin ROM/ { table = "chemin" }
        /^couverture couche 1/ { table = "couverture" }
        {
            if (match($0, /  +(GERE|DEGRADE|NON GERE|ATTENDU ABSENT|NON OBSERVE|ROM|HOTE|MIXTE) +[0-9]+ +[0-9]+( |$)/)) {
                nom = substr($0, 1, RSTART - 1); sub(/^ +/, "", nom)
                reste = substr($0, RSTART, RLENGTH); sub(/^ +/, "", reste)
                n = split(reste, c, / +/)
                # le verdict peut faire deux mots : les deux derniers champs non vides sont les compteurs
                k = n; while (k > 0 && c[k] == "") k--
                s = c[k]; p = c[k-1]; v = c[1]; for (i = 2; i < k - 1; i++) v = v " " c[i]
                if (nom != "" && nom != "FONCTION" && nom != "TRAITEMENT") print table "/" nom "|" v "|" p "|" s
            }
        }' "$1/couverture.txt"
}
echelle "$A" > "$T/ea"; echelle "$B" > "$T/eb"
couverture "$A" > "$T/ca"; couverture "$B" > "$T/cb"

# jointure par nom, dans l'ordre du run A puis ce que seul B a
joindre() {   # $1 fichier A, $2 fichier B -> « nom|vA|vB|resteA|resteB » ; vide = absent de ce run
    awk -F'|' '
        FNR == NR { a[$1] = $2; ra[$1] = $3 "|" $4; ordre[++n] = $1; next }
        { b[$1] = $2; rb[$1] = $3 "|" $4; if (!($1 in a)) ordre[++n] = $1 }
        END { for (i = 1; i <= n; i++) { k = ordre[i]; print k "|" a[k] "|" b[k] "|" ra[k] "|" rb[k] } }' "$1" "$2"
}
joindre "$T/ea" "$T/eb" > "$T/e"
joindre "$T/ca" "$T/cb" > "$T/c"

n_e="$(wc -l < "$T/e")"; d_e="$(awk -F'|' '$2 != $3' "$T/e" | wc -l)"
n_c="$(wc -l < "$T/c")"; d_c="$(awk -F'|' '$2 != $3' "$T/c" | wc -l)"
# memes verdicts, compteurs differents (champs 4,5 = preuves|symptomes de A ; 6,7 de B)
k_c="$(awk -F'|' '$2 == $3 && ($4 != $6 || $5 != $7)' "$T/c" | wc -l)"

echo "=== COMPARAISON DE DEUX RUNS ==="
echo "  A  $NA  ($(readlink -f "$A"))"
echo "  B  $NB  ($(readlink -f "$B"))"
echo
echo "echelle : $n_e barreaux, $d_e verdict(s) different(s)"
if [ "$d_e" -gt 0 ]; then
    printf '  %-16s %-10s %-10s\n' barreau A B
    awk -F'|' '$2 != $3 { printf "  %-16s %-10s %-10s\n", $1, ($2 == "" ? "(absent)" : $2), ($3 == "" ? "(absent)" : $3) }' "$T/e"
    echo "  details :"
    awk -F'|' '$2 != $3 { print $1 }' "$T/e" | while read -r nom; do
        printf '    A %-14s %s\n' "$nom" "$(grep -m1 "^$nom|" "$T/ea" | cut -d'|' -f3 | cut -c1-110)"
        printf '    B %-14s %s\n' "$nom" "$(grep -m1 "^$nom|" "$T/eb" | cut -d'|' -f3 | cut -c1-110)"
    done
fi
echo
if [ "$n_c" = 0 ]; then
    echo "couverture : aucun des deux runs n'a de couverture.txt (barreau couverture non joue)"
else
    echo "couverture : $n_c fonctions, $d_c verdict(s) different(s)"
    if [ "$d_c" -gt 0 ]; then
        printf '  %-52s %-15s %-15s %s\n' fonction A B "preuves/symptomes A -> B"
        awk -F'|' '$2 != $3 { printf "  %-52s %-15s %-15s %s/%s -> %s/%s\n", $1, ($2 == "" ? "(absent)" : $2), ($3 == "" ? "(absent)" : $3), $4, $5, $6, $7 }' "$T/c"
    fi
    echo
    echo "compteurs : $k_c fonction(s) au meme verdict mais aux compteurs differents (attendu d'un run a l'autre)"
    if [ "$k_c" -gt 0 ]; then
        printf '  %-52s %-15s %s\n' fonction verdict "preuves/symptomes A -> B"
        awk -F'|' '$2 == $3 && ($4 != $6 || $5 != $7) { printf "  %-52s %-15s %s/%s -> %s/%s\n", $1, $2, $4, $5, $6, $7 }' "$T/c"
    fi
    echo
    echo "trames de parole descendantes (derniere ligne [a_dd]) :"
    for x in A B; do
        d="$A"; [ "$x" = B ] && d="$B"
        l="$(grep -a '\[a_dd\]' "$d/couverture.txt" 2>/dev/null | tail -1 | sed 's/^ *dsp *//')"
        echo "  $x  ${l:-(pas de ligne [a_dd] : aucun appel, ou couverture non jouee)}"
    done
fi
echo
if [ "$d_e" = 0 ] && [ "$d_c" = 0 ]; then
    echo "VERDICT : IDENTIQUES — $n_e barreaux et $n_c fonctions rendent le meme verdict dans les deux runs"
    exit 0
fi
echo "VERDICT : DIFFERENTS — $d_e barreau(x) et $d_c fonction(s) ne rendent pas le meme verdict"
exit 1
