#!/bin/bash
# rejeu : l'acquisition FB/SB rejouee sur le DSP seul, deux fois, et comparee a elle-meme
MOD_CHAINE=0; MOD_OPTIONNEL=1; MOD_TIMEOUT=300
mod_titre() { echo "rejeu deterministe FB/SB sur la ROM (c54x_exe --rejouer, sans QEMU ni radio), deux passes comparees"; }
# [2026-12-28] POURQUOI CE BARREAU. Le banc complet (QEMU + mobile) n'est pas deterministe :
# l'ARM avance a la vitesse de l'hote entre deux IT de trame, la trame ou il poste la tache FB
# change d'un run a l'autre. « c54x_exe --rejouer » (src/rejouer.c) rejoue la couche 1 du
# firmware en C, calee sur le compteur de trames, sans lire l'horloge de l'hote : meme entree,
# meme sortie. C'est ce que ce barreau verifie, sur la ROM que le banc fait tourner :
#   1. la ROM acquiert la cellule injectee : « VERDICT: SB DECODED », BSIC injecte retrouve ;
#   2. deux passes donnent les memes lignes FB / SB / bilan (sinon le rejeu n'est pas un rejeu).
# Il ne depend ni de la radio ni du coeur : il tourne meme pile arretee, et ne touche pas a la
# memoire partagee du banc (API RAM privee, port voix coupe : CALYPSO_VSP_SHM=0).
#   REJEU_C54X=/chemin/c54x_exe   REJEU_ROM_DIR=/dossier/des/calypso_dsp.*.bin
#   REJEU_TRAMES=4000   REJEU_BSIC=7   REJEU_PASSES=2   REJEU_INSNS=130000
# [2026-12-28] LE BUDGET D'INSTRUCTIONS PAR TRAME. Sans --insns, --rejouer donne 32 000
# instructions par trame (src/main.c) : assez pour la ROM de TI, pas pour la ROM libre, dont
# l'egaliseur et le Viterbi du SB prennent jusqu'a 116 000 cycles (rom-libre/CONTRAT-RX.md). Le
# calcul debordait sur la trame suivante : 13 SB au bon BSIC mais a une trame pres, tous rejetes,
# « NO SB » (run de 22:56). Mesure sur le banc : ROM libre KO de 32 000 a 50 000, OK de 60 000 a
# 480 000 ; ROM TI OK a 32 000. 130 000 est le plancher de run.sh. C'est un plafond, pas un cout :
# le DSP s'arrete des qu'il est a l'IDLE.
# Le rejeu d'une capture TCH (tools/rejeu_banc) reste dans le barreau « emulateur ».

rejeu_trouver() {   # -> REJEU_BIN, REJEU_ROM, REJEU_ENV, REJEU_D_OU
    local pid a prec=""
    REJEU_BIN="${REJEU_C54X:-}"; REJEU_ROM="${REJEU_ROM_DIR:-}"; REJEU_ENV=(); REJEU_D_OU=""
    pid="$(pgrep -f 'c54x_exe[^ ]* --arm' | head -1)"
    if [ -n "$pid" ]; then
        # le DSP du banc : son binaire, sa ROM et ses drapeaux d'emulation, pour juger ce qui tourne
        [ -n "$REJEU_BIN" ] || REJEU_BIN="$(readlink -f "/proc/$pid/exe" 2>/dev/null)"
        if [ -z "$REJEU_ROM" ]; then
            while IFS= read -r -d '' a; do
                [ "$prec" = --rom-dir ] && REJEU_ROM="$a"
                prec="$a"
            done < "/proc/$pid/cmdline" 2>/dev/null
        fi
        while IFS= read -r a; do REJEU_ENV+=("$a"); done < <({ tr '\0' '\n' < "/proc/$pid/environ"; } 2>/dev/null \
            | grep -E '^(CALYPSO_|MONTANT_)' | grep -v -E '^CALYPSO_(VSP_SHM|REJEU_ENREG)=')
        REJEU_D_OU="DSP du banc (pid $pid)"
    fi
    if [ -z "$REJEU_BIN" ] || [ ! -x "$REJEU_BIN" ]; then
        for a in "$(command -v c54x_exe 2>/dev/null)" /opt/GSM/c54x_exe/c54x_exe /usr/local/bin/c54x_exe; do
            [ -n "$a" ] && [ -x "$a" ] && { REJEU_BIN="$a"; break; }
        done
    fi
    # [2026-12-28] SANS DSP EN MARCHE, IL FAUT TROUVER LA ROM. c54x_exe la cherche dans /opt/GSM, ou un
    # banc installe par paquets n'a rien : « ROM missing: /opt/GSM/calypso_dsp.PROM0.bin », et il
    # tourne quand meme, a vide, jusqu'a « NO SB » (runs du 28/12 a 22:31 et 22:51). On cherche donc
    # la ou dspcon range la ROM de TI (~/.cache/dspcon/rom) et ou le paquet pose la ROM libre.
    if [ -z "$REJEU_ROM" ]; then
        local ti=("${DSPCON_ROM_TI:-}" "${HOME:-/root}/.cache/dspcon/rom" /root/.cache/dspcon/rom "${GSM_ROOT:-/opt/GSM}" /opt/GSM/c54x_exe/rom)
        local libre=(/opt/GSM/c54x_exe/rom-libre/images /usr/share/c54x_exe/rom-libre/images /usr/local/share/c54x_exe/rom-libre/images)
        local cands=()
        case "${BANC_ROM:-}" in
            ti)    cands=("${ti[@]}") ;;
            libre) cands=("${libre[@]}") ;;
            *)     cands=("${ti[@]}" "${libre[@]}") ;;
        esac
        for a in "${cands[@]}"; do
            [ -n "$a" ] && [ -s "$a/calypso_dsp.PROM0.bin" ] && { REJEU_ROM="$a"; break; }
        done
    fi
    [ -n "$REJEU_D_OU" ] || REJEU_D_OU="pas de DSP en marche : binaire installe, ROM cherchee sur le disque"
    [ -n "$REJEU_BIN" ] && [ -x "$REJEU_BIN" ]
}

# les lignes qui font le resultat : chaque FB, chaque SB, le bilan et le verdict
rejeu_fond() { grep -a -E '^  (FB[0-9]|SB[0-9]|SBcmd|SBresp)|^  (frames played|FB accepted|SB tried|DSP errors|CRC OK|VERDICT)|^  DSP instructions executed' "$1"; }

mod_run() {
    local n passes="${REJEU_PASSES:-2}" trames="${REJEU_TRAMES:-4000}" bsic="${REJEU_BSIC:-7}" insns="${REJEU_INSNS:-130000}" rc f v nom_rom diff1 t0 dt
    rejeu_trouver || { verdict rejeu SAUTE "c54x_exe introuvable (REJEU_C54X=/chemin/c54x_exe)"; return; }
    if [ -z "$REJEU_ROM" ] || [ ! -s "$REJEU_ROM/calypso_dsp.PROM0.bin" ]; then
        verdict rejeu SAUTE "aucune ROM${BANC_ROM:+ $BANC_ROM} trouvee${REJEU_ROM:+ dans $REJEU_ROM} (calypso_dsp.PROM0.bin) : REJEU_ROM_DIR=/dossier, ou lancer le banc"; return
    fi
    case "$passes" in ''|*[!0-9]*|0) passes=2 ;; esac
    nom_rom="${REJEU_ROM:-?}"
    say "rejeu : $REJEU_BIN --rejouer, ROM $nom_rom, $trames trames max, $insns insn/trame, BSIC $bsic ($REJEU_D_OU)"
    for n in $(seq 1 "$passes"); do
        f="$OUT/rejeu-$n.txt"; t0="$(date +%s)"
        env ${REJEU_ENV[@]+"${REJEU_ENV[@]}"} CALYPSO_VSP_SHM=0 CALYPSO_REJEU_ENREG=0 \
            timeout 120 nice -n 10 "$REJEU_BIN" --rejouer ${REJEU_ROM:+--rom-dir "$REJEU_ROM"} \
            --trames "$trames" --bsic "$bsic" --insns "$insns" > "$f" 2>&1
        rc=$?; dt=$(( $(date +%s) - t0 ))
        v="$(grep -a '^  VERDICT' "$f" | tail -1 | sed 's/^ *//')"
        say "passe $n : ${v:-aucune ligne VERDICT} (code $rc, ${dt}s)"
        if grep -a -q "ROM missing" "$f"; then
            verdict rejeu ECHEC "passe $n : $(grep -a -m1 'ROM missing' "$f" | cut -c1-100) -> rejeu-$n.txt"; return
        fi
        if [ "$rc" = 124 ]; then verdict rejeu ECHEC "passe $n : pas fini en 120 s -> rejeu-$n.txt"; return; fi
        if [ -z "$v" ]; then
            verdict rejeu ECHEC "passe $n : c54x_exe n'a pas rendu de verdict (code $rc) : $(tail -1 "$f" | cut -c1-90) -> rejeu-$n.txt"; return
        fi
        if [ "$rc" != 0 ] || ! printf '%s' "$v" | grep -q "SB DECODED  *BSIC=$bsic "; then
            verdict rejeu ECHEC "passe $n : $v (BSIC injecte $bsic) -> rejeu-$n.txt"; return
        fi
    done
    for n in $(seq 2 "$passes"); do
        if ! diff -q <(rejeu_fond "$OUT/rejeu-1.txt") <(rejeu_fond "$OUT/rejeu-$n.txt") >/dev/null; then
            diff1="$(diff <(rejeu_fond "$OUT/rejeu-1.txt") <(rejeu_fond "$OUT/rejeu-$n.txt") | grep -m1 '^[<>]' | cut -c1-90)"
            verdict rejeu ECHEC "pas deterministe : passes 1 et $n differentes ($diff1) -> rejeu-1.txt, rejeu-$n.txt"; return
        fi
    done
    v="$(grep -a '^  VERDICT' "$OUT/rejeu-1.txt" | tail -1 | sed 's/^ *VERDICT: //')"
    f="$(grep -a '^  frames played' "$OUT/rejeu-1.txt" | grep -o '[0-9]*$')"
    n="$(rejeu_fond "$OUT/rejeu-1.txt" | wc -l)"
    local note=""
    [ "$passes" -gt 1 ] && ! cmp -s "$OUT/rejeu-1.txt" "$OUT/rejeu-2.txt" && note=" ; le reste de la sortie differe (traces hors resultat)"
    [ "$passes" = 1 ] && note=" ; une seule passe : determinisme non verifie"
    verdict rejeu OK "$v en ${f:-?} trames ; $passes passes, $n lignes FB/SB/bilan identiques$note ; ROM $nom_rom"
}
