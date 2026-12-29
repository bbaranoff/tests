#!/bin/bash
# (re)demarrage detache de la pile dans le mode choisi — seulement avec --restart
mod_titre() { echo "pile $MODE, no attach$([ "$MULTI" = 1 ] && echo ' + multi-operateur (start-multi.sh)')"; }
# LA CHAINE CALYPSO DOIT ETRE MORTE AVANT DE CHANGER DE MODE. Les deux montages
# tiennent les memes ports (5700-5702), les memes sockets (/tmp/osmocom_l2,
# /tmp/calypso_dsp.sock) et le meme nom de mobile : un QEMU ou un c54x_exe
# survivant fait echouer le demarrage suivant sur un etat qu'on croit propre
# (start-native.sh, note du 2026-09-22). On arrete donc les DEUX montages, on
# attend que leurs processus aient disparu, et on tue ce qui reste.
# [2026-10-26] + transceiver (Calypso TRX du mode bts), rvinterf (Magnetite), pont/air.py (instance 2).
CHAINE_RE='qemu-system-arm|osmocon|qosmocon|dspcon|c54x_exe[^ ]* --arm|pont/pont|pont_dsp|pont/air|trxcon|fake_trx|transceiver|rvinterf|(^|/)mobile( |$)'
arret_complet() {
    # Les conteneurs op2/op3 et le hub ne sont touches QUE si --multi est passe :
    # sans lui, ce lanceur ne connait pas le multi-operateur.
    # [2026-10-26] OSMO_NO_TERM=1 : start-multi.sh, des que stdout n'est pas un tty (ici,
    # redirige vers le journal), se relance dans un gnome-terminal — qui meurt sur DBus
    # sans rien faire. --stop, --align et le lancement ne laissaient que ce bruit, op2/op3
    # ne montaient jamais et les barreaux ss7/multi echouaient derriere.
    [ "$MULTI" = 1 ] && ( cd "$REPO" && OSMO_NO_TERM=1 OSMO_NO_ATTACH=1 "$(dem_lch)/start-multi.sh" --stop ) >"$OUT/stop-multi.log" 2>&1
    # [2026-12-09] osmo-all (dspcon + qosmocon + mobile dans tmux, osmocom, interface, pbx)
    command -v osmo-all >/dev/null && osmo-all stop >"$OUT/stop.log" 2>&1
    [ -x "$REPO/start-native.sh" ] && ( cd "$REPO" && CALYPSO_NO_ATTACH=1 ./start-native.sh --stop ) >>"$OUT/stop.log" 2>&1
    [ -x /opt/GSM/c54x_exe/run.sh ] && ( cd /opt/GSM/c54x_exe && MODE=dsp ./run.sh --stop ) >>"$OUT/stop.log" 2>&1
    # [2026-10-26] l'instance 2 (mode bts : Magnetite par l'air) a son propre RUNDIR et ses pid.
    [ -x /opt/GSM/c54x_exe/run.sh ] && [ -d /tmp/c54x-pont2 ] && ( cd /opt/GSM/c54x_exe && INSTANCE=2 MODE=dsp ./run.sh --stop ) >>"$OUT/stop.log" 2>&1
    local i restes
    for i in $(seq 1 20); do
        restes="$(pgrep -fa -- "$CHAINE_RE" | grep -v pgrep | awk '{print $2}' | xargs -n1 basename 2>/dev/null | sort -u | tr '\n' ' ')"
        [ -z "$restes" ] && break
        sleep 1
    done
    if [ -n "$restes" ]; then
        say "restes apres l'arret : $restes-> TERM puis KILL"
        pkill -TERM -f -- "$CHAINE_RE" 2>/dev/null; sleep 3
        pkill -KILL -f -- "$CHAINE_RE" 2>/dev/null; sleep 1
        restes="$(pgrep -fa -- "$CHAINE_RE" | grep -v pgrep | tr '\n' ';')"
        [ -n "$restes" ] && say "ENCORE LA : $restes"
    fi
    printf 'restes apres arret : %s\n' "${restes:-aucun}" >> "$OUT/stop.log"
}
# [2026-12-29] launch/ left the operator repository for the ss7 one (/opt/GSM/ss7/launch,
# SS7_REPO to point elsewhere). The old place in $REPO is still read first.
dem_lch() { local l="$REPO/launch"; [ -x "$l/start-multi.sh" ] || l="${SS7_REPO:-/opt/GSM/ss7}/launch"; printf '%s\n' "$l"; }
mod_run() {
    if [ "$RESTART" != 1 ]; then verdict demarrage SAUTE "pile en cours reutilisee (pas de --restart)"; return; fi
    say "arret complet des deux montages (grgsm et dsp)"
    arret_complet
    sleep 2
    # --multi : le natif prend son identite (point code, OPERATOR_ID) AVANT de
    # demarrer. Sinon start-multi.sh le realignait apres coup, l'arretait et le
    # relancait par le bureau : une pile montee pour rien.
    if [ "$MULTI" = 1 ]; then
        say "start-multi.sh --align : identite du natif avant son demarrage"
        ( cd "$REPO" && OSMO_NO_TERM=1 "$(dem_lch)/start-multi.sh" --align ) >"$OUT/align-multi.log" 2>&1
    fi
    if [ "$MODE" = dsp ] || [ "$MODE" = grgsm ]; then
        # [2026-12-29] grgsm aussi : osmo-all --no-rom pbx.
        # [2026-12-09] la pile DSP se lance par osmo-all (start-native.sh n'existe plus) :
        # interface, osmocom, pbx, puis dspcon, qosmocon et mobile dans la session tmux osmo-all.
        say "osmo-all ${START_OPT[*]}, sans attache"
        ( exec setsid osmo-all "${START_OPT[@]}" ) >"$OUT/start.log" 2>&1 &
    else
    say "start-native.sh ${START_OPT[*]}, detache (CALYPSO_NO_ATTACH=1)"
    # Meme environnement que osmo-banc.service (EnvironmentFile=/etc/default/osmo-banc) :
    # firmware GPRS, profil ROM max, RT_CPUS. Sans lui, --restart repartait sur
    # layer1.highram.elf et « data » sautait. Une variable deja passee a banc-max gagne.
    ( cd "$REPO"
      if [ -r /etc/default/osmo-banc ]; then
          while IFS= read -r l; do
              [[ "$l" =~ ^([A-Za-z_][A-Za-z0-9_]*)= ]] || continue
              [ -n "${!BASH_REMATCH[1]+x}" ] || eval "export $l"
          done < /etc/default/osmo-banc
      fi
      echo "firmware : ${FIRMWARE_ELF:-defaut de run.sh}"
      # [2026-12-04] the TCH replay capture for the « emulateur » step (BC replay): perf.sh turns
      # it off by default (CALYPSO_REJEU_ENREG=0); a test campaign is a diagnosis. EMU_REJEU=0 or
      # CALYPSO_REJEU_ENREG=0 in the environment keep it off.
      [ "${EMU_REJEU:-1}" = 0 ] || export CALYPSO_REJEU_ENREG="${CALYPSO_REJEU_ENREG:-1}"
      CALYPSO_NO_ATTACH=1 exec setsid ./start-native.sh "${START_OPT[@]}" ) >"$OUT/start.log" 2>&1 &
    fi
    # On attend que le coeur ecoute avant de mesurer : sinon « coeur » tomberait
    # sur un demon qui n'a simplement pas encore lu sa conf.
    local i
    for i in $(seq 1 120); do port_ouvert "$MSC_VTY" && port_ouvert 4242 && break; sleep 1; done
    if ! port_ouvert "$MSC_VTY"; then
        verdict demarrage ECHEC "le MSC n'ecoute toujours pas apres 120 s (voir start.log)"; return
    fi
    say "coeur joignable apres ${i}s ; 20 s de plus pour la couche 1"; sleep 20
    if [ "$MULTI" != 1 ]; then
        verdict demarrage OK "arret complet, puis $(case "$MODE" in dsp|grgsm) echo osmo-all ;; *) echo start-native.sh ;; esac) ${START_OPT[*]} : coeur en ${i}s"; return
    fi
    # ── --multi : les conteneurs op2/op3 et le hub inter-STP, SEULEMENT ici ──
    # start-multi.sh raccorde l'op 1 natif (deja debout) et lance le reste par
    # start-docker.sh (OSMO_NO_ATTACH=1 : pas de tmux). Chaque conteneur monte sa
    # propre pile ; on attend le MSC de l'op 2, sinon les barreaux SS7 et
    # inter-op mesureraient notre impatience.
    local hub="${MULTI_HUB_NAME:-osmo-inter-stp}" op2=osmo-operator-2 j
    say "start-multi.sh, detache (OSMO_NO_ATTACH=1)"
    ( cd "$REPO" && OSMO_NO_TERM=1 OSMO_KEEP_NATIF=1 OSMO_NO_ATTACH=1 OSMO_NONINTERACTIVE=1 "$(dem_lch)/start-multi.sh" $([ "$REBUILD" = 1 ] && echo --rebuild) ) > "$OUT/start-multi.log" 2>&1
    for j in $(seq 1 180); do
        docker exec "$op2" bash -c 'echo >/dev/tcp/127.0.0.1/4254' 2>/dev/null && break; sleep 1
    done
    docker ps --format '{{.Names}} {{.Status}}' > "$OUT/multi-docker-ps.txt" 2>/dev/null
    if docker ps --format '{{.Names}}' | grep -qx "$hub" && docker exec "$op2" bash -c 'echo >/dev/tcp/127.0.0.1/4254' 2>/dev/null; then
        say "MSC op2 joignable apres ${j}s ; 30 s pour le raccordement SS7"; sleep 30
        verdict demarrage OK "start-native.sh ${START_OPT[*]} (coeur en ${i}s) + start-multi.sh : hub $hub, op2 en ${j}s"
    else
        verdict demarrage ECHEC "start-multi.sh : hub ou $op2 absent apres 180 s (start-multi.log, multi-docker-ps.txt)"
    fi
}
