#!/bin/bash
# =============================================================================
#  /opt/GSM/tests/banc-max.sh — JUSQU'OU MONTE LE BANC ? L'ECHELLE DES ELEMENTS
# =============================================================================
#  Le banc empile une douzaine d'elements qui se conditionnent : sans coeur pas
#  de BTS, sans couche 1 pas de mobile, sans camp pas d'attache, sans attache
#  ni SMS ni appel. Quand « ca ne marche pas », la question utile est JUSQU'OU :
#  le dernier barreau atteint designe le premier element en faute.
#
#  Ce lanceur grimpe l'echelle barreau par barreau — un module par barreau,
#  dans modules/NN-nom.sh, joues dans l'ordre des numeros — et rend le plus
#  haut atteint, jusqu'aux SMS (MO, MT), a l'appel voix, et a l'inter-operateur.
#
#  DEUX COUCHES 1, QUI NE MONTENT PAS A LA MEME HAUTEUR :
#     --grgsm   gr-gsm dans qosmo : QEMU + osmocon + pont.py, mobile VTY 4247.
#               La pile complete, censee aller jusqu'a l'appel.
#     --dsp     c54x_exe (mask-ROM TI hors QEMU) + QEMU + osmocon, mobile VTY
#               4347. Le DSP detecte FB/SB, decode les BCCH, l'A5 y est
#               modelise, la parole montante est convertie TI -> FR ; d'apres
#               c54x_exe/README.md (bilan du 2026-09-23) il monte jusqu'a
#               l'appel, avec des points ouverts (B_BFI sur la parole, SACCH
#               en TCH, SDCCH/8, fenetre SB). Le barreau « couverture » dit
#               ce que le journal du run confirme ou non de tout cela.
#  Sans option : --dsp --restart --continue, vocodeur ROM (io-handler l1phy). Avec un
#  mode mais sans --restart, banc-max joue sur la pile en cours.
#
#  --campagne : les deux modes a la suite, chacun redemarre et pousse jusqu'a
#  l'appel (--restart --continue), puis un rapport compare les deux echelles
#  et les deux couvertures : /root/banc-max-campagne-<date>/rapport.txt.
#
#  TOUT SE FAIT EN « NO ATTACH » : la pile est lancee detachee
#  (CALYPSO_NO_ATTACH=1 / OSMO_NO_ATTACH=1), jamais dans un tmux interactif.
#
#  IL NE CORRIGE RIEN. Chaque verdict vient d'une lecture faite au moment du
#  test, les compteurs MSC en DELTA, jamais en cumul.
#
#  Usage :
#     banc-max.sh                       PAR DEFAUT : = --dsp --restart --continue, vocodeur
#                                       ROM (io-handler l1phy). La campagne : --campagne
#     banc-max.sh --grgsm|--dsp         un seul mode, sur la pile en cours
#     banc-max.sh --grgsm|--dsp         force la couche 1
#     banc-max.sh --dsp --restart       (re)demarre la pile dans ce mode
#     BANC_VOCODEUR=hote banc-max.sh --dsp   vocodeur gapk sur l hote ; DEFAUT en dsp :
#                                       vocodeur ROM, mobile en io-handler l1phy (+ CALYPSO_VSP=1)
#     banc-max.sh --multi               ajoute l'inter-operateur (start-multi)
#     banc-max.sh --ms2                 joue aussi le barreau ms2 (SMS + appel MS#1 -> MS#2)
#     banc-max.sh --data                joue aussi le barreau data (GPRS : attach, PDP, ping)
#     banc-max.sh --legacy              joue aussi l'ancienne suite pytest (qemu/tests)
#     banc-max.sh --campagne [--multi]  grgsm puis dsp, jusqu'a l'appel, + rapport
#     banc-max.sh --full                le banc au maximum = --grgsm --dsp --4g
#                                       --multi --restart (les deux couches 1,
#                                       4G et inter-operateur, jusqu'a la voix)
#     banc-max.sh --all                 ABSOLUMENT TOUT : campagne sur les CINQ
#                                       couches 1 (grgsm, dsp en ROM TI puis en ROM
#                                       libre, bts, bts-classique, ms-magnetite),
#                                       chacune jusqu'au bout, avec
#                                       --4g --multi --ms2 --data --legacy
#     banc-max.sh --2g --deux-fois      chaque mode de la campagne est joue DEUX fois (le
#                                       second s'appelle <mode>-bis), puis les deux runs sont
#                                       compares : verdicts de l'echelle et de la couverture.
#                                       Echec de la campagne s'ils different. Seul, --deux-fois
#                                       joue deux fois le mode demande (ou dsp).
#     banc-max.sh --diff <run A> <run B>  le diff de deux runs deja faits (comparer.sh)
#     banc-max.sh --2g                  LA 2G QUI DEMARRE PAR OSMO-ALL : le DSP joue DEUX
#                                       fois (ROM TI puis ROM libre), chacun redemarre et
#                                       pousse jusqu'au bout, avec --ms2 --data --legacy.
#                                       Ni 4G ni --multi. Les autres couches 1 attendent
#                                       leur portage sur osmo-all ; MODES_2G="..." pour
#                                       changer la liste
#     banc-max.sh --dsp --rom-ti        le DSP sur la mask-ROM TI   (osmo-all --rom-ti pbx)
#     banc-max.sh --dsp --rom-free      le DSP sur la ROM libre     (osmo-all --rom-free pbx)
#                                       Sans l'une des deux : la ROM par defaut d'osmo-all.
#                                       Mode dsp seulement, et avec --restart (la ROM se
#                                       choisit au lancement de la pile)
#     banc-max.sh --grgsm --a51 --restart  le reseau chiffre : A5/1, authentification exigee
#                                       (osmo-all ... a51). Sans elle : A5/0, les tests de
#                                       chiffrement sont sautes. Modes grgsm et dsp, avec
#                                       --restart (se choisit au lancement de la pile)
#     banc-max.sh --bts                 Magnetite par l'air : le Calypso de QEMU est le
#                                       TRX de la BTS#0, le C139 Magnetite (firmware TI)
#                                       est l'instance 2 (start-native --bts --ms-magnetite)
#     banc-max.sh --bts-classique       BTS classique (osmo-bts-trx <-> pont_dsp.py) et le
#                                       C139 Magnetite sur le pont (--bts-classic --ms-magnetite)
#     banc-max.sh --ms-magnetite        le C139 Magnetite seul, par le pont (--ms-magnetite)
#                                       Les trois : PAS de VTY mobile, le telephone est pilote
#                                       au CLAVIER (socket calypso_armio.c) et les preuves sont
#                                       lues au reseau (VLR, compteurs MSC). --gapk par defaut
#                                       (MAGNETITE_GAPK=0 : vocodeur ROM). Le SMS au clavier
#                                       demande la sequence BMI : MAGNETITE_SMS_MO_TOUCHES.
#     banc-max.sh --continue            ne s'arrete pas au premier echec
#     banc-max.sh --essais 3            rejoue un barreau en echec (defaut 2)
#     banc-max.sh --relances 1          relance la pile si mobile/camp echouent
#                                       (avec --restart ; defaut 1)
#     banc-max.sh --only=camp,attache   ne jouer que ces barreaux
#     banc-max.sh --only=pytest         ne jouer que les suites pytest
#     banc-max.sh --skip=ms2            tout sauf ceux-la
#     banc-max.sh --list                les barreaux, dans l'ordre
#     banc-max.sh --dest 600            numero appele (defaut 600, echo test)
#     banc-max.sh --boot-max 240        attente maximale du camp (s)
#     banc-max.sh --rebuild             avec --multi : reconstruit l'image docker
#                                       (Dockerfile.run) ; sinon jamais reconstruite
#     banc-max.sh --4g                  ajoute la 4G (Open5GS + srsENB + srsUE) ; avec --restart
#                                       elle relance osmo-lte
#     banc-max.sh --stop-after          arrete la pile a la fin
#     banc-max.sh --stop [--multi] [--4g]  ARRETE TOUT et sort : les deux montages (grgsm
#                                       et dsp), les instances c54x_exe, le pont ; avec
#                                       --multi les conteneurs op2/op3 et le hub ; avec
#                                       --4g la pile LTE (osmo-lte stop). Journal
#                                       /root/banc-max-stop-<date>/stop.log
#     QMD_WORKER=0 banc-max.sh ...      ne redeploie pas le dossier en ligne
#                                       (qmd-worker : sinon refait avec ce banc seul)
#
#  Sortie : tableau, un barreau par ligne, puis « ELEMENT MAX : N/M ». Tout ce
#  qui a ete lu (VTY, compteurs, sms.txt, journaux) est dans
#  /root/banc-max-<date>/ (ou sous BANC_OUT_ROOT). Ouvrir rapport.html
#  dès que le chemin s'affiche : il se rafraîchit pendant l'exécution.
#  A la fin : rstudio/rapport.qmd et sources-rstudio.zip.
#  Code de retour : nombre de barreaux en ECHEC ; 75 si un autre banc-max.sh tourne deja.
# -----------------------------------------------------------------------------
set -uo pipefail

# ── ROOT OBLIGATOIRE ─────────────────────────────────────────────────────────
# Tout le banc vit sous /root : journal /root/banc-max-<date>, conf mobile
# /root/.osmocom/bb, venv /root/.env. En utilisateur, le mkdir du journal echoue
# et chaque barreau ecrit ensuite dans un repertoire qui n'existe pas.
if [ "$(id -u)" -ne 0 ]; then
    echo "banc-max.sh doit tourner en root : sudo bash $0 $*" >&2
    exit 1
fi

TESTS="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$TESTS/modules/_lib.sh"

# ── Ctrl-C ARRETE, il ne passe pas au barreau suivant ────────────────────────
# Sans piege, le SIGINT ne tue que la commande en cours (nc, pytest, le mode
# lance par la campagne) et la boucle continue comme si le barreau avait rendu
# son verdict. Ici : on note l'interruption, on tue ce qui reste sous nous, on
# ecrit le tableau tel quel, et on sort en 130 — la campagne, qui nous appelle,
# a le meme piege et s'arrete aussi.
INTERROMPU=0
# Tout l'arbre, pas seulement les enfants directs : `timeout` et les sous-shells
# creent des petits-enfants (nc, pytest, global_check...) que « pkill -P $$ »
# ne voit pas. On descend l'arbre par pgrep -P avant de tuer, feuilles d'abord.
tuer_arbre() {
    local pid="$1" e
    for e in $(pgrep -P "$pid" 2>/dev/null); do tuer_arbre "$e"; done
    [ "$pid" != "$$" ] && kill -TERM "$pid" 2>/dev/null
}
_stop() {
    [ "$INTERROMPU" = 1 ] && { tuer_arbre $$; exit 130; }
    INTERROMPU=1
    printf '\n  %sinterrompu (Ctrl-C)%s\n' "${R:-}" "${Z:-}" >&2
    tuer_arbre $$
    if [ "${#NOMS[@]}" -gt 0 ] && [ -n "${OUT:-}" ]; then
        [ "$MODE" = campagne ] || lib_verdict >/dev/null 2>&1
        rapport_finaliser interrupted
    fi
    exit 130
}
trap _stop INT TERM

ONLY=""; SKIP=""; CAMPAGNE=0; ASK_GRGSM=0; ASK_DSP=0; FULL=0; ALL=0; DEUXG=0; DEUXFOIS=0; STOP=0; ARGS=("$@")
# Les modes que joue une campagne, dans l'ordre (--campagne, --full : grgsm puis dsp ; --all : les cinq).
MODES_CAMPAGNE="${MODES_CAMPAGNE:-grgsm dsp}"
while [ $# -gt 0 ]; do
    case "$1" in
        --campagne)   CAMPAGNE=1 ;;
        --grgsm)      MODE=grgsm; ASK_GRGSM=1 ;;
        --dsp)        MODE=dsp; ASK_DSP=1 ;;
        --full)       FULL=1 ;;
        --all)        ALL=1 ;;
        --2g)         DEUXG=1 ;;
        # [2026-12-28] chaque mode de la campagne joue deux fois, et le diff des deux runs (comparer.sh)
        --deux-fois|--2x) DEUXFOIS=1 ;;
        --diff)       exec bash "$TESTS/comparer.sh" "${2:?--diff <run A> <run B>}" "${3:?--diff <run A> <run B>}" ;;
        # [2026-12-28] la ROM du DSP : celle de TI ou la ROM libre (options d'osmo-all). Voir lib_init.
        --rom-ti)     BANC_ROM=ti ;;
        --rom-free|--rom-libre) BANC_ROM=libre ;;
        # [2026-12-30] reseau en A5/1 (option a51 d'osmo-all). Voir lib_init.
        --a51)        BANC_A51=1 ;;
        # [2026-10-26] les trois montages Magnetite (firmware TI, pilote au clavier) : voir _lib.sh lib_init
        --bts)        MODE=bts ;;
        --bts-classique|--bts-classic) MODE=bts-classique ;;
        --ms-magnetite) MODE=ms-magnetite ;;
        --restart)    RESTART=1 ;;
        --multi)      MULTI=1 ;;
        --ms2)        MS2=1 ;;
        --data)       DATA=1 ;;
        --legacy)     LEGACY=1 ;;
        --continue)   CONTINUE=1 ;;
        --stop-after) STOP_AFTER=1 ;;
        --stop)       STOP=1 ;;
        --rebuild)    REBUILD=1 ;;
        --4g)         LTE=1 ;;
        --only=*)     ONLY="${1#*=}" ;;
        --skip=*)     SKIP="${1#*=}" ;;
        --list)       for m in "$TESTS"/modules/[0-9]*.sh; do
                          printf '  %-12s %s\n' "$(mod_nom "$m")" "$(sed -n '2s/^# *//p' "$m")"
                      done; exit 0 ;;
        --essais)     ESSAIS="${2:?}"; shift ;;
        --relances)   RELANCES="${2:?}"; shift ;;
        --dest)       DEST="${2:?}"; shift ;;
        --boot-max)   BOOT_MAX="${2:?}"; shift ;;
        --call-s)     CALL_S="${2:?}"; shift ;;
        -h|--help)    sed -n "2,$(( $(grep -n '^# -----' "$0" | head -1 | cut -d: -f1) - 1 ))p" "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) echo "option inconnue : $1" >&2; exit 2 ;;
    esac
    shift
done

# ── --stop : ARRETER, RIEN D'AUTRE ───────────────────────────────────────────
# [2026-10-26] L'arret complet de 00-demarrage.sh (les deux montages grgsm et
# dsp, les instances c54x_exe, et avec --multi les conteneurs op2/op3 et le
# hub), sans lib_init : il n'y a ni mode a deviner ni VTY a trouver quand on
# eteint. Avec --4g, la pile LTE aussi (osmo-lte stop). Code de retour : 0 si
# plus rien de la chaine Calypso ne tourne, 1 sinon (les restes sont nommes).
if [ "$STOP" = 1 ]; then
    STAMP="$(date +%Y%m%d-%H%M%S)"; OUT="/root/banc-max-stop-$STAMP"
    mkdir -p "$OUT" || { echo "impossible de creer $OUT" >&2; exit 1; }
    . "$TESTS/modules/00-demarrage.sh"
    head_ "arret  $(mod_titre | sed 's/^pile [a-z-]*, no attach//; s/^ + //')"
    say "arret complet des deux montages (grgsm et dsp)$([ "$MULTI" = 1 ] && echo ', conteneurs op2/op3 et hub')"
    arret_complet
    if [ "$LTE" = 1 ]; then
        lte=/usr/local/bin/osmo-lte; [ -x "$lte" ] || lte="$REPO/tools/osmo-lte.sh"
        if [ -x "$lte" ]; then say "osmo-lte stop"; "$lte" stop >"$OUT/stop-lte.log" 2>&1 || say "osmo-lte stop : code $? (stop-lte.log)"
        else say "osmo-lte absent : 4G non touchee"; fi
    fi
    restes="$(pgrep -fa -- "$CHAINE_RE" | grep -v pgrep | awk '{print $2}' | xargs -n1 basename 2>/dev/null | sort -u | tr '\n' ' ')"
    if [ -z "$restes" ]; then say "pile arretee  (journal $OUT)"; exit 0; fi
    say "${R}ENCORE LA${Z} : $restes (journal $OUT)"; exit 1
fi

# ── UN SEUL BANC A LA FOIS ───────────────────────────────────────────────────
# [2026-12-30] Deux banc-max.sh en meme temps s'arretent mutuellement la pile et rendent de faux
# echecs. Le second refuse de demarrer (code 75) et dit qui tourne. --stop, --list, --help et
# --diff ne passent pas par ici. Le verrou est celui du noyau (flock) sur le descripteur 200 : il
# tombe avec le processus, meme tue. Ce qui lance la pile ferme ce descripteur (200>&-), sinon
# tmux et QEMU, qui survivent au run, garderaient le verrou. Les modes d'une campagne sont ses
# enfants directs : elle leur donne son PID (BANC_VERROU_PID), ils ne le reprennent pas.
VERROU="${BANC_VERROU:-/run/banc-max.lock}"
if [ "${BANC_VERROU_PID:-}" != "$PPID" ]; then
    exec 200>>"$VERROU" || { echo "banc-max.sh : verrou $VERROU impossible a ouvrir" >&2; exit 1; }
    if ! flock -n 200; then
        echo "banc-max.sh : un autre run tourne deja, rien n'est lance." >&2
        echo "  $(cat "$VERROU" 2>/dev/null)" >&2
        echo "  Attendre sa fin, ou l'interrompre dans son terminal (Ctrl-C)." >&2
        exit 75
    fi
    printf 'PID %s, depuis %s : banc-max.sh %s\n' "$$" "$(date '+%F %T')" "${ARGS[*]}" > "$VERROU"
fi
unset BANC_VERROU_PID

# ── --all : ABSOLUMENT TOUT ──────────────────────────────────────────────────
# [2026-10-26] --all = une campagne sur les CINQ couches 1 (grgsm, dsp, puis les trois
# montages Magnetite : bts, bts-classique, ms-magnetite), chacune redemarree et poussee
# jusqu'au bout (--restart --continue, comme la campagne), avec TOUT le reste : la 4G,
# l'inter-operateur et les trois barreaux optionnels (ms2, data, legacy). Ces options
# sont deposees dans ARGS parce que la campagne ne transmet a chaque mode que ce qui s'y
# trouve (sinon « SAUTE sans --4g/--multi/--ms2... »). Elle retire elle-meme --all et
# les noms de modes (voir _campagne.sh), sans quoi chaque fils relancerait une campagne.
if [ "$ALL" = 1 ]; then
    # Le DSP est joue deux fois, une par ROM : dsp-rom-ti et dsp-rom-free sont des noms de
    # campagne (colonne du rapport, lien du run), que _campagne.sh deplie en --dsp --rom-*.
    CAMPAGNE=1; MODES_CAMPAGNE="grgsm dsp-rom-ti dsp-rom-free bts bts-classique ms-magnetite"
    for o in --4g --multi --ms2 --data --legacy; do
        liste_contient "$(IFS=,; echo "${ARGS[*]}")" "$o" || ARGS+=("$o")
    done
fi

# ── --2g : LA 2G QUI DEMARRE ─────────────────────────────────────────────────
# [2026-12-28] Une campagne sur le DSP seul, une fois par ROM (TI puis libre), avec les
# barreaux optionnels 2G (ms2, data, legacy). Pourquoi pas les cinq couches 1 de --all :
# depuis le 2026-12-09 seul le mode dsp se lance par osmo-all ; grgsm, bts, bts-classique
# et ms-magnetite appellent encore start-native.sh, et --multi launch/start-multi.sh, qui
# n'existent plus dans /opt/GSM/operator. Le run du 28/12 a 20:01 le montre : grgsm rend
# « le MSC n'ecoute toujours pas apres 120 s », et --multi ferait echouer « demarrage »
# (hub absent) jusque dans les modes dsp. Quand ces lancements seront portes sur osmo-all
# (il a deja les modes grgsm et magnetite), MODES_2G les rajoute sans toucher ce fichier.
if [ "$DEUXG" = 1 ] && [ "$ALL" != 1 ]; then
    CAMPAGNE=1; MODES_CAMPAGNE="${MODES_2G:-dsp-rom-ti dsp-rom-free}"
    for o in --ms2 --data --legacy; do
        liste_contient "$(IFS=,; echo "${ARGS[*]}")" "$o" || ARGS+=("$o")
    done
fi

# ── --full : LE BANC AU MAXIMUM ──────────────────────────────────────────────
# Les deux couches 1 (grgsm ET dsp), la 4G, l'inter-operateur, redemarrage
# propre. Strictement equivalent a :
#     banc-max.sh --grgsm --dsp --4g --multi --restart
# Les deux couches 1 demandees ensemble (que ce soit par --full ou en ecrivant
# --grgsm --dsp a la main) ne s'ecrasent plus l'une l'autre : le banc les joue
# toutes les deux a la suite — c'est exactement la campagne, a laquelle --4g et
# --multi sont transmis mode par mode. --restart est implicite (la campagne
# redemarre chaque mode), et chaque mode pousse jusqu'a l'appel (--continue).
# --full depose --4g et --multi dans ARGS : la campagne ne transmet aux deux
# modes que les options presentes dans ARGS (elle retire --full, --grgsm, --dsp,
# --restart). Sans ce depot, « --full » lancerait les deux couches 1 mais SANS
# la 4G ni l'inter-operateur (barreaux 4g/multi « SAUTE sans --4g/--multi »).
if [ "$FULL" = 1 ]; then
    ASK_GRGSM=1; ASK_DSP=1; LTE=1; MULTI=1; RESTART=1
    liste_contient "$(IFS=,; echo "${ARGS[*]}")" --4g    || ARGS+=(--4g)
    liste_contient "$(IFS=,; echo "${ARGS[*]}")" --multi  || ARGS+=(--multi)
fi
if [ "$ASK_GRGSM" = 1 ] && [ "$ASK_DSP" = 1 ]; then CAMPAGNE=1; MODE=""; fi

# [2026-10-18] Sans mode, sans --only et sans --restart : le DSP, pile
# redemarree, jusqu'au bout de l'echelle (= --dsp --restart --continue), avec
# le vocodeur de la ROM (mobile en io-handler l1phy, voir lib_init). La
# campagne grgsm puis dsp se demande desormais explicitement : --campagne.
if [ "$CAMPAGNE" = 0 ] && [ -z "$MODE" ] && [ -z "$ONLY" ] && [ "$RESTART" = 0 ]; then
    MODE=dsp; RESTART=1; CONTINUE=1
fi
# [2026-12-28] --deux-fois : chaque mode de la campagne est suivi de son double « <mode>-bis »,
# que _campagne.sh joue avec les memes options puis compare au premier (comparer.sh). Sans
# campagne demandee, c'est le mode en cours (dsp par defaut, avec sa ROM) qui est joue deux fois.
if [ "$DEUXFOIS" = 1 ]; then
    if [ "$CAMPAGNE" = 0 ]; then
        CAMPAGNE=1; MODES_CAMPAGNE="${MODE:-dsp}"
        if [ "$MODES_CAMPAGNE" = dsp ]; then
            case "${BANC_ROM:-}" in ti) MODES_CAMPAGNE=dsp-rom-ti ;; libre) MODES_CAMPAGNE=dsp-rom-free ;; esac
        fi
    fi
    _m2=""; for _m in $MODES_CAMPAGNE; do _m2="$_m2 $_m $_m-bis"; done
    MODES_CAMPAGNE="${_m2# }"
fi
if [ "$CAMPAGNE" = 1 ]; then . "$TESTS/modules/_campagne.sh"; campagne_run; exit $?; fi

# [2026-09-30] UN BARREAU NE PEUT PAS PENDRE. mod_run tourne dans un sous-shell
# surveille : au-dela de MOD_TIMEOUT secondes (defaut 240, un module peut le
# changer), tout l'arbre est tue et le verdict est ECHEC « timeout ». Le
# sous-shell rend son verdict (et MSISDN, pose par « attache ») par un fichier.
MOD_TIMEOUT_DEFAUT="${MOD_TIMEOUT_DEFAUT:-240}"
mod_run_borne() {   # $1 = nom du barreau
    local nom="$1" f="$OUT/.verdict-$nom" pid t=0 lim="${MOD_TIMEOUT:-$MOD_TIMEOUT_DEFAUT}"
    rm -f "$f"
    ( mod_run; { declare -p VERD DET MSISDN 2>/dev/null; } > "$f" ) 200>&- &
    pid=$!
    while kill -0 "$pid" 2>/dev/null; do
        if [ "$t" -ge "$lim" ]; then
            say "${R}barreau $nom : ${lim}s ecoulees, arret${Z}"
            tuer_arbre "$pid"; sleep 1; kill -KILL "$pid" 2>/dev/null
            wait "$pid" 2>/dev/null
            VERD[$nom]=ECHEC; DET[$nom]="timeout apres ${lim}s (MOD_TIMEOUT)"
            # Filet : un barreau tue pendant la bascule GPRS laisserait le Calypso
            # au modem, sans mobile pour la suite. On rend la voix.
            if [ "$(cat /run/osmo-banc/calypso-mode 2>/dev/null)" = data ]; then
                say "Calypso reste au modem GPRS : retour au mobile"
                timeout 120 bash "$REPO/scripts/calypso-mode.sh" voix --wait >> "$OUT/data-mode.txt" 2>&1
                DET[$nom]="${DET[$nom]} - mobile rendu par banc-max"
            fi
            return
        fi
        # Le hook pytest publie un instantané par verdict. Le processus parent
        # reste le seul rédacteur du HTML et le relit pendant l'attente du barreau.
        if [[ "$nom" == pytest-* && "$OUT/pytest/${nom#pytest-}/.progress.json" -nt "$OUT/rapport.html" ]]; then
            rapport_live running
        fi
        sleep 1; t=$((t+1))
    done
    wait "$pid" 2>/dev/null
    if [ -s "$f" ]; then
        # declare -p ecrit « declare -A VERD=(...) » : on garde le tableau complet
        eval "$(sed 's/^declare -[-A]* //' "$f")"
    else
        VERD[$nom]=ECHEC; DET[$nom]="le module n'a rendu aucun verdict"
    fi
}

# Les barreaux, dans l'ordre des fichiers. Chaque module declare :
#   MOD_CHAINE=1   il suppose le barreau precedent (saute si la chaine est rompue)
#   mod_run()      pose son verdict par `verdict <nom> OK|ECHEC|SAUTE "detail"`
for m in "$TESTS"/modules/[0-9]*.sh; do
    nom="$(mod_nom "$m")"
    NOMS+=("$nom"); VERD[$nom]="NON-TESTE"; DET[$nom]=""
    # --restart ET --only : le demarrage est toujours joue, sinon la pile n'est
    # jamais relancee (le barreau « demarrage » ne figure pas dans la liste).
    if [ -n "$ONLY" ] && ! barreau_selectionne "$ONLY" "$nom" && ! { [ "$nom" = demarrage ] && [ "$RESTART" = 1 ]; }; then
        VERD[$nom]="SAUTE"; DET[$nom]="hors --only"
    elif barreau_selectionne "$SKIP" "$nom"; then
        VERD[$nom]="SAUTE"; DET[$nom]="--skip"
    fi
done
init_rc=0
lib_init || init_rc=$?
rapport_init
if [ "$init_rc" != 0 ]; then
    rapport_finaliser unavailable
    exit "$init_rc"
fi
if [ -n "${BANC_CAMPAGNE_DIR:-}" ]; then
    # BANC_CAMPAGNE_NOM : le nom du run dans la campagne quand il differe du mode (dsp-rom-ti...)
    ln -sT -- "$OUT" "$BANC_CAMPAGNE_DIR/${BANC_CAMPAGNE_NOM:-$MODE}" || say "lien du rapport de campagne non créé"
fi
say "mode ${B}$MODE${Z}$([ -n "${BANC_ROM:-}" ] && echo "  ROM $BANC_ROM")  VTY mobile $MOB_VTY  conf $MOB_CFG  journal $OUT"
for m in "$TESTS"/modules/[0-9]*.sh; do
    nom="$(mod_nom "$m")"
    [ "${VERD[$nom]}" = SAUTE ] && continue
    MOD_CHAINE=0; MOD_OPTIONNEL=0; MOD_RELANCE_PILE=0; MOD_TIMEOUT=""
    unset -f mod_run mod_titre 2>/dev/null
    . "$m"
    RAPPORT_TITRES[$nom]="$(mod_titre 2>/dev/null)"
    head_ "$nom  ${RAPPORT_TITRES[$nom]}"
    if [ "$MOD_CHAINE" = 1 ] && [ "$CHAINE_OK" = 0 ] && [ "$CONTINUE" = 0 ]; then
        verdict "$nom" SAUTE "barreau precedent en echec"
        rapport_live running
        continue
    fi
    # « PARFOIS CA FOIRE » : le defaut du banc est intermittent (banc-repro.sh
    # existe pour ca). Un barreau enchaine en echec est rejoue jusqu'a --essais
    # fois avant verdict ; le detail garde le numero de l'essai. Et si c'est le
    # mobile ou le camp qui manquent alors qu'on a lance la pile nous-memes,
    # on la relance une fois (--relances) : un QEMU qui n'a pas synchronise ne
    # se rattrape pas en attendant plus.
    essai=1
    RAPPORT_ACTIF="$nom"
    while :; do
        rapport_live running
        mod_run_borne "$nom"
        [ "${VERD[$nom]}" = ECHEC ] || break
        if [ "$MOD_RELANCE_PILE" = 1 ] && [ "$RESTART" = 1 ] && [ "$RELANCES_FAITES" -lt "$RELANCES" ]; then
            RELANCES_FAITES=$((RELANCES_FAITES+1))
            say "-> relance de la pile ($RELANCES_FAITES/$RELANCES)"
            ( unset -f mod_run; . "$TESTS/modules/00-demarrage.sh"; mod_run ) 200>&- | sed 's/^/     /'
            essai=1; continue
        fi
        [ "$MOD_CHAINE" = 1 ] && [ "$essai" -lt "$ESSAIS" ] || break
        essai=$((essai+1)); say "-> nouvel essai $essai/$ESSAIS"; sleep 3
    done
    [ "$essai" -gt 1 ] && DET[$nom]="${DET[$nom]} (essai $essai/$ESSAIS)"
    # Un barreau optionnel (ms2, multi) ne rompt pas la chaine : son absence
    # n'empeche pas les suivants, son echec est un fait a part.
    if [ "${VERD[$nom]}" = ECHEC ] && [ "$MOD_OPTIONNEL" = 0 ]; then CHAINE_OK=0; fi
    RAPPORT_ACTIF=""
    rapport_live running
done

rapport_live collecting
lib_collecte
lib_verdict
if rapport_pytest=$(python3 -B "$TESTS/pytest/banc_reporting.py" report "$OUT"); then
    [ -z "$rapport_pytest" ] || say "rapport pytest : $rapport_pytest"
else
    say "echec de generation du rapport pytest (sorties brutes dans $OUT)"
fi
rapport_finaliser finished
RAPPORT_DEBUT=""
# Lance par la campagne (QMD_WORKER=0) : c'est elle qui deploie, une fois.
qmd_worker_maj "$OUT"
# [2026-12-29] full_<date>.zip : tout le run. Sous une campagne, c'est elle qui le fait, une fois.
[ -n "${BANC_CAMPAGNE_DIR:-}" ] || lib_zip_full "$OUT" "$STAMP"
exit "$ECHECS"
