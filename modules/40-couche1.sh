#!/bin/bash
# couche 1 selon le mode : grgsm = qemu+osmocon(+pont) ; dsp = c54x_exe+qemu+osmocon
mod_titre() { echo "$MODE"; }
mod_run() {
    local ko="" info="" p
    for p in "${L1_REQ[@]}";  do vivant "$p" || ko="$ko '$p'"; done
    for p in "${L1_INFO[@]}"; do vivant "$p" && info="$info $(basename "$p")"; done
    [ -n "$info" ] && info="(+$info)"
    # [2026-12-04] the names, not the patterns (« c54x_exe[^ ]* --arm » -> « c54x_exe --arm »)
    local noms=() q; for q in "${L1_REQ[@]}"; do noms+=("${q//\[^ \]\*/}"); done
    pgrep -fa -- "qemu-system-arm|osmocon|qosmocon|dspcon|c54x_exe|pont|trxcon|fake_trx|grgsm" > "$OUT/couche1-ps.txt" 2>/dev/null
    # fake_trx + trxcon (/tmp/ms2_l2) sont les sidecars BTS#1 / MS#2 que qosmo
    # lance toujours (run_modules 58/67, MOD_REQUIRED) : ils servent ms2/multi,
    # pas le MS de ce run. Le dire, sinon on croit le lien radio hors du DSP.
    local voie="qemu (gr-gsm) + pont.py"
    case "$MODE" in
        dsp)                        voie="dspcon (c54x_exe + ROM) + qosmocon (QEMU)" ;;
        bts)                        voie="firmware trx (Calypso TRX de la BTS#0, instance 1) + Magnetite instance 2 par l'air (pont/air.py)" ;;
        bts-classique|ms-magnetite) voie="Magnetite (firmware TI en flash, rvinterf) + c54x_exe + pont_dsp.py" ;;
    esac
    grep -q "fake_trx\|trxcon" "$OUT/couche1-ps.txt" 2>/dev/null && \
        echo "# note : fake_trx + trxcon (-s /tmp/ms2_l2) = sidecars BTS#1 / MS#2 lances d'office par qosmo (run_modules 58/67) pour les barreaux ms2/multi ; le MS de ce run passe par $voie -> BTS#0" \
        >> "$OUT/couche1-ps.txt"
    [ -z "$ko" ] && verdict couche1 OK "${noms[*]} $info" || verdict couche1 ECHEC "absent :$ko $info"
}
