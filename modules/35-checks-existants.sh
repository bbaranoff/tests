#!/bin/bash
# les tests deja ecrits, joues tels quels : checks/global_check.sh --quick (depot ss7), scripts/call-diag.sh, scripts/audio-diag.sh
MOD_CHAINE=0; MOD_OPTIONNEL=1
mod_titre() { echo "global_check, call-diag, audio-diag"; }
# On ne reimplemente rien : chaque verdict vient du script d'origine.
#   global_check.sh rend le NOMBRE d'echecs (--op=1 : sans lui il inventorie
#   aussi les op 2 et 3 de osmo-multi.conf, conteneurs eteints -> 12 DOWN) ; call-diag et audio-diag rendent
#   toujours 0, leur verdict est le nombre de lignes « ✗ » (format de leur fail()) sur la
#   sortie sans couleur — pas le caractere seul, que leurs listes de process
#   (pgrep -fa) peuvent recopier depuis n'importe quelle ligne de commande.
mod_run() {
    local ko="" n absents=""
    # [2026-12-29] global_check.sh is in the ss7 repository now (/opt/GSM/ss7/checks, SS7_REPO to
    # point elsewhere); the old place in $REPO is still read first. Run from $REPO as before.
    local chk="$REPO/checks"; [ -x "$chk/global_check.sh" ] || chk="${SS7_REPO:-/opt/GSM/ss7}/checks"
    if [ -x "$chk/global_check.sh" ]; then
        ( cd "$REPO" && NO_COLOR=1 timeout --foreground 300 "$chk/global_check.sh" --quick --native --op=1 ) > "$OUT/existant-global_check.txt" 2>&1
        n=$?; [ "$n" = 0 ] || ko="$ko global_check($n echecs)"
    else
        absents="$absents checks/global_check.sh"; echo "absent : $REPO/checks/global_check.sh, $chk/global_check.sh" > "$OUT/existant-global_check.txt"
    fi
    for s in call-diag audio-diag; do
        [ -f "$REPO/scripts/$s.sh" ] || { absents="$absents scripts/$s.sh"; continue; }
        ( cd "$REPO" && timeout --foreground 120 bash "scripts/$s.sh" ) 2>&1 | sed 's/\x1b\[[0-9;]*m//g' > "$OUT/existant-$s.txt"
        n="$(grep -c '^  ✗ ' "$OUT/existant-$s.txt")"
        [ "$n" = 0 ] || ko="$ko $s($n ✗)"
    done
    if [ -n "$ko" ]; then verdict checks-existants ECHEC "$ko (existant-*.txt)${absents:+ ; non joues, absents de $REPO :$absents}"
    elif [ -n "$absents" ]; then verdict checks-existants SAUTE "non joues, absents de $REPO :$absents ; les autres sans echec"
    else verdict checks-existants OK "global_check, call-diag, audio-diag sans echec"; fi
}
