#!/bin/bash
# asterisk (5060/udp), osmo-sip-connector, socket du proto-SMSC
mod_titre() { echo "asterisk, sip-connector, proto-smsc"; }
mod_run() {
    local ko="" i
    # [2026-12-28] Asterisk met quelques secondes a ouvrir 5060 apres un redemarrage : la campagne
    # de 23:23 a rendu « manque : sip:5060 » sur la premiere passe seulement, puis l'appel a 600 est
    # passe. On attend jusqu'a SERVICES_ATTENTE_S (20 s) avant de juger.
    for i in $(seq 1 "${SERVICES_ATTENTE_S:-20}"); do
        vivant asterisk && ss -ulnp 2>/dev/null | grep -q ':5060 ' && vivant osmo-sip-connector && break
        sleep 1
    done
    vivant asterisk || ko="$ko asterisk"
    ss -ulnp 2>/dev/null | grep -q ':5060 ' || ko="$ko sip:5060"
    vivant osmo-sip-connector || ko="$ko osmo-sip-connector"
    # [2026-12-09] SMSC = module osmo-banc-sms ($SMS_DIR/scripts/smsc-start.sh), qui lance proto-smsc-daemon
    if [ ! -S /tmp/sendmt_socket ]; then
        command -v proto-smsc-daemon >/dev/null && ko="$ko /tmp/sendmt_socket(smsc-start.sh non lance)" \
                                                 || ko="$ko /tmp/sendmt_socket(proto-smsc-daemon absent)"
    fi
    [ -z "$ko" ] && verdict services OK "asterisk 5060, sip-connector, /tmp/sendmt_socket" || verdict services ECHEC "manque :$ko"
}
