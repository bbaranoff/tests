#!/bin/bash
# voix : appel vers l'echo 600, ton 1 kHz injecte dans le micro du mobile (gsm_mic), sortie captee (gsm_audio.monitor), FFT
MOD_CHAINE=1
mod_titre() { echo "injection d'un ton 1 kHz, retour par l'echo $DEST, analyse FFT"; }
# LE CHEMIN PROUVE : gsm_mic -> (gsm_in) mobile gapk FR -> TCH montant -> BTS ->
# MGW -> osmo-sip-connector -> Asterisk Echo() -> TCH descendant -> gapk ->
# (gsm_out) gsm_audio.monitor. On injecte un ton pur et on cherche SA
# frequence dans ce qui revient : un niveau seul ne suffirait pas (le bruit
# d'un vocodeur qui decode n'importe quoi a aussi un niveau), la raie a 1 kHz
# ne peut venir que de notre injection. Deux fenetres : silence (avant le ton)
# et ton, pour lire le rapport signal/bruit du trajet.
#
# [2026-12-28] LE MEME TEST PAR LE PORT VOIX DU DSP. Sous osmo-all, sans le pont audio
# (osmo-gapk absent), gsm_mic et gsm_audio n'existent pas : le vocodeur est celui de la ROM,
# et « interface » branche le port voix du DSP (pont/vsp_audio.py : parec -> calypso_pcm_ul,
# calypso_pcm_dl -> pacat) sur la sortie et le micro par defaut. La voix passait, le barreau
# rendait ECHEC « sinks absents » (run du 28/12). Dans ce cas le barreau pose deux puits
# muets A LUI (banc_voix_mic, banc_voix_hp), y DEPLACE les deux flux du pont voix le temps
# de la mesure, puis les rend a leurs peripheriques d'origine et retire ses puits. Le
# chemin mesure : banc_voix_mic -> parec -> port voix -> codeur FR de la ROM -> TCH montant
# -> BTS -> MGW -> Asterisk Echo() -> TCH descendant -> decodeur de la ROM -> port voix ->
# pacat -> banc_voix_hp. Pendant ces quelques secondes le haut-parleur se tait.
# Les noms ne sont PAS gsm_mic / gsm_audio, expres : « interface » prend gsm_audio des
# qu'il existe ; un puits muet oublie sous ce nom rendrait le banc silencieux au
# demarrage suivant. Un banc_voix_* oublie ne change rien pour personne.
VOIX_MODS=""; VOIX_FLUX=""            # modules poses et flux deplaces, a rendre
voix_pa() { LC_ALL=C pactl "$@"; }    # sorties en anglais : on les lit
# « index pid peripherique sourdine volume » de chaque flux : $1 = sink-inputs | source-outputs
# (volume = la valeur brute du premier canal, 65536 = 100 % ; « - » quand pactl n'en donne pas)
voix_flux() {
    voix_pa list "$1" | awk '
        /^(Sink Input|Source Output) #/ { if (i != "") print i, p, d, m, v; i = substr($NF, 2); p = "-"; d = "-"; m = "-"; v = "-" }
        /^[ \t]*(Sink|Source): /        { d = $2 }
        /^[ \t]*Mute: /                 { m = ($2 == "yes") ? 1 : 0 }
        /^[ \t]*Volume: /               { if (match($0, /: +[0-9]+ +\//)) { v = substr($0, RSTART, RLENGTH); gsub(/[^0-9]/, "", v) } }
        /application\.process\.id = /   { p = $NF; gsub(/"/, "", p) }
        END { if (i != "") print i, p, d, m, v }'
}
voix_descend_de() {                   # $1 pid, $2 ancetre
    local p="$1" n=0
    while [ -n "$p" ] && [ "$p" -gt 1 ] 2>/dev/null && [ "$n" -lt 12 ]; do
        [ "$p" = "$2" ] && return 0
        p="$(ps -o ppid= -p "$p" 2>/dev/null | tr -d ' ')"; n=$((n+1))
    done
    return 1
}
voix_port_dsp_rendre() {
    local genre idx org mu vo m quoi
    while read -r genre idx org mu vo; do
        [ -n "$idx" ] || continue
        quoi=sink-input; [ "$genre" = hp ] || quoi=source-output
        voix_pa "move-$quoi" "$idx" "$org" 2>/dev/null
        [ "${vo:--}" = - ] || voix_pa "set-$quoi-volume" "$idx" "$vo" 2>/dev/null
        [ "${mu:--}" = - ] || voix_pa "set-$quoi-mute" "$idx" "$mu" 2>/dev/null
    done <<<"$VOIX_FLUX"
    for m in $VOIX_MODS; do voix_pa unload-module "$m" 2>/dev/null; done
    [ -n "$VOIX_MODS$VOIX_FLUX" ] && say "port voix du DSP rendu a ses peripheriques, puits du barreau retires"
    VOIX_MODS=""; VOIX_FLUX=""
}
# Pose les deux puits et y deplace les flux du pont voix. Rend 1, raison dans VOIX_RAISON.
# [2026-12-29] $1 = pid du mobile quand c'est LUI qui vocode (io-handler gapk) : ce sont alors
# ses deux flux ALSA qui sont deplaces, pas ceux du pont voix (voir voix_mobile_gapk).
voix_port_dsp_prendre() {
    local run="${INTERFACE_RUN:-/tmp/interface}" vp="${1:-}" qui="pont voix du DSP" idx pid org mu vo hp="" mic="" m
    if [ -n "$vp" ]; then qui="gapk du mobile"
    else
        vp="$(cat "$run/voix.pid" 2>/dev/null)"
        if [ -z "$vp" ] || ! kill -0 "$vp" 2>/dev/null; then
            VOIX_RAISON="sinks gsm_mic / gsm_audio absents et pas de pont voix du DSP en marche ($run/voix.pid) : rien a mesurer"; return 1
        fi
    fi
    while read -r idx pid org mu vo; do voix_descend_de "$pid" "$vp" && hp="$idx $org $mu $vo"; done < <(voix_flux sink-inputs)
    while read -r idx pid org mu vo; do voix_descend_de "$pid" "$vp" && mic="$idx $org $mu $vo"; done < <(voix_flux source-outputs)
    if [ -z "$hp" ] || [ -z "$mic" ]; then
        VOIX_RAISON="$qui (pid $vp) : flux $([ -z "$hp" ] && echo 'de lecture ')$([ -z "$mic" ] && echo 'de capture ')introuvable(s) au serveur de son"; return 1
    fi
    trap voix_port_dsp_rendre EXIT; trap 'exit 143' TERM INT
    for m in banc_voix_mic banc_voix_hp; do
        idx="$(voix_pa load-module module-null-sink "sink_name=$m" "sink_properties=device.description=$m" 2>/dev/null)" \
            || { VOIX_RAISON="module-null-sink $m refuse par le serveur de son"; voix_port_dsp_rendre; return 1; }
        VOIX_MODS="$VOIX_MODS $idx"
    done
    VOIX_FLUX="hp $hp"$'\n'"mic $mic"
    if ! voix_pa move-sink-input "${hp%% *}" banc_voix_hp || ! voix_pa move-source-output "${mic%% *}" banc_voix_mic.monitor; then
        VOIX_RAISON="les flux du $qui n'ont pas pu etre deplaces (pactl move-*)"; voix_port_dsp_rendre; return 1
    fi
    # LE VOLUME NE COMPTE PAS. Les puits du barreau naissent a 100 %, mais les deux flux gardent
    # leur reglage en changeant de peripherique : son coupe ou a zero dans le melangeur, et le
    # ton ne reviendrait pas alors que le trajet GSM est bon. Le temps de la mesure ils sont a
    # 100 % sans sourdine ; voix_port_dsp_rendre leur rend le reglage lu ci-dessus.
    voix_pa set-sink-input-mute "${hp%% *}" 0 2>/dev/null;       voix_pa set-sink-input-volume "${hp%% *}" 65536 2>/dev/null
    voix_pa set-source-output-mute "${mic%% *}" 0 2>/dev/null;   voix_pa set-source-output-volume "${mic%% *}" 65536 2>/dev/null
    say "$qui (pid $vp) : flux de lecture ${hp%% *} et de capture ${mic%% *} deplaces sur les puits du barreau, a 100 %"
    return 0
}
# [2026-12-29] QUI VOCODE. Sans DSP (grgsm : osmo-all --no-rom) ou avec CALYPSO_VSP=0, c'est le
# mobile : io-handler gapk, lecture et capture par ALSA -> PulseAudio. Le pont voix du DSP tourne
# quand meme (« interface » le lance), muet : le barreau prenait SES flux et mesurait du silence
# (run grgsm du 29/12, 13:05 : rms 0, raie 0 Hz, alors que l'appel etait ACTIVE). Rend le pid du
# mobile quand sa configuration (-c) dit io-handler gapk ; ses flux n'existent que pendant l'appel.
voix_mobile_gapk() {
    local l pid cfg
    l="$(pgrep -a -x mobile | head -1)"; pid="${l%% *}"
    cfg="$(sed -n 's/.* -c \([^ ]*\).*/\1/p' <<<"$l")"
    [ -n "$pid" ] && [ -r "$cfg" ] && grep -q '^[[:space:]]*io-handler gapk' "$cfg" && echo "$pid"
}
# [2026-12-28] ROOT SANS SESSION. banc-max lance apres « sudo su » n'a ni PULSE_SERVER ni
# XDG_RUNTIME_DIR, alors que le serveur de son (PulseAudio ou pipewire-pulse) tourne dans la
# session de l'utilisateur : pactl ne trouvait rien et le barreau tombait en ECHEC sur un banc
# dont la voix passait (run du 28/12, 14/15). On cherche donc la socket de la session :
# celle de l'utilisateur de sudo d'abord, puis toute socket sous /run/user. La premiere qui
# repond est exportee (avec son cookie s'il est lisible), pour pactl, parecord et paplay.
# Un PULSE_SERVER deja pose n'est jamais remplace : s'il est muet, c'est un echec a dire.
voix_pulse() {
    pactl info >/dev/null 2>&1 && return 0
    [ -z "${PULSE_SERVER:-}" ] || return 1
    local s uid home cookie cand=()
    [ -n "${SUDO_UID:-}" ] && cand+=("/run/user/$SUDO_UID/pulse/native")
    if [ -n "${SUDO_USER:-}" ] && uid="$(id -u "$SUDO_USER" 2>/dev/null)"; then cand+=("/run/user/$uid/pulse/native"); fi
    for s in /run/user/*/pulse/native; do cand+=("$s"); done
    for s in "${cand[@]}"; do
        [ -S "$s" ] || continue
        uid="${s#/run/user/}"; uid="${uid%%/*}"
        home="$(getent passwd "$uid" 2>/dev/null | cut -d: -f6)"
        cookie="${PULSE_COOKIE:-${home:+$home/.config/pulse/cookie}}"
        if [ -n "$cookie" ] && [ -r "$cookie" ] && PULSE_SERVER="unix:$s" PULSE_COOKIE="$cookie" pactl info >/dev/null 2>&1; then
            export PULSE_SERVER="unix:$s" PULSE_COOKIE="$cookie"
        elif PULSE_SERVER="unix:$s" pactl info >/dev/null 2>&1; then
            export PULSE_SERVER="unix:$s"
        else
            continue
        fi
        say "serveur de son de la session uid $uid : PULSE_SERVER=$PULSE_SERVER"
        return 0
    done
    return 1
}
mod_run() {
    local py="" c ton="$OUT/voix-ton-1khz.wav" rec="$OUT/voix-retour.raw" ana="$OUT/voix-analyse.txt"
    # [2026-12-28] Le venv /root/.env peut manquer (banc installe par paquets) : on prend le
    # premier python qui a numpy, comme lib_pytest retombe sur le python systeme. Verifie
    # AVANT de toucher au son : sans lui le barreau deplacait les flux du pont voix pour
    # ne rien mesurer (run du 28/12, 20:28 : « /root/.env/bin/python3 : aucun fichier »).
    for c in "${CALYPSO_PY:-}" /root/.env/bin/python3 /usr/bin/python3 python3; do
        [ -n "$c" ] && command -v "$c" >/dev/null 2>&1 && "$c" -c 'import numpy' 2>/dev/null && { py="$c"; break; }
    done
    [ -n "$py" ] || { verdict voix ECHEC "aucun python avec numpy (venv /root/.env absent ; apt install python3-numpy)"; return; }
    voix_pulse || { verdict voix ECHEC "PulseAudio injoignable (PULSE_SERVER=${PULSE_SERVER:-? ; aucune session sous /run/user : PULSE_SERVER=unix:/run/user/<uid>/pulse/native})"; return; }
    # Les puits du pont audio s'ils existent (gapk sur l'hote, ou port voix branche dessus) ;
    # sinon le port voix du DSP, pris le temps de la mesure (voir l'en-tete).
    local MIC=gsm_mic HP=gsm_audio chemin="" gapk_pid=""
    if ! { pactl list short sinks | grep -qw gsm_mic && pactl list short sources | grep -qw gsm_audio.monitor; }; then
        gapk_pid="$(voix_mobile_gapk)"
        if [ -n "$gapk_pid" ]; then chemin="gapk du mobile (vocodeur de l'hote) : "   # ses flux : une fois l'appel ACTIVE
        else
            voix_port_dsp_prendre || { verdict voix ECHEC "$VOIX_RAISON"; return; }
            chemin="port voix du DSP (vocodeur ROM) : "
        fi
        MIC=banc_voix_mic; HP=banc_voix_hp
    fi
    $py - "$ton" <<'PY'
import sys, wave, numpy as np
sr=8000; t=np.arange(sr*4)/sr
x=(0.6*np.sin(2*np.pi*1000*t)*32767).astype('<i2')
w=wave.open(sys.argv[1],'wb'); w.setnchannels(1); w.setsampwidth(2); w.setframerate(sr); w.writeframes(x.tobytes()); w.close()
PY
    : > "$OUT/voix-appel-vty.txt"
    appeler "$DEST" "$OUT/voix-appel-vty.txt" 3
    local i cc actif=0
    for i in $(seq 1 "$CALL_MAX"); do cc="$(cc_state)"; [ "$cc" = ACTIVE ] && { actif=1; break; }; sleep 1; done
    if [ "$actif" != 1 ]; then raccrocher >/dev/null; verdict voix ECHEC "appel vers $DEST jamais ACTIVE (CC ${cc:-aucune})"; return; fi
    sleep 2                                   # le TCH s'installe, gapk ouvre ses deux sens
    if [ -n "$gapk_pid" ]; then                # [2026-12-29] les flux du mobile existent maintenant
        for i in 1 2 3 4 5; do voix_port_dsp_prendre "$gapk_pid" && break; [ "$i" = 5 ] || sleep 1; done
        [ -n "$VOIX_FLUX" ] || { raccrocher >/dev/null; verdict voix ECHEC "$VOIX_RAISON"; return; }
    fi
    # [2026-09-30] L'EXTENSION 600 JOUE 22 s D'ANNONCE (demo-echotest) AVANT Echo().
    # Mesure sur l'appel de 10:54 : descendant = voix de l'annonce pendant 22 s,
    # ton injecte a +3 s donc jamais renvoye, puis Echo() renvoie fidelement ce
    # qui monte (silence -> silence, capture -> retour 1-2 s plus tard). On attend
    # donc le silence descendant (fin d'annonce) avant la reference et le ton.
    # VOIX_ATTENTE_ANNONCE_S borne l'attente (defaut 30).
    # [2026-12-28] D'ABORD L'ENTENDRE COMMENCER. Par le port voix du DSP le descendant
    # n'arrive qu'apres plusieurs secondes : les deux premieres sondes lisaient 0, le barreau
    # croyait l'annonce finie et injectait le ton pendant qu'elle jouait (run de 20:34 :
    # « rms silence=3293 », raie a 330 Hz, c'etait la voix d'Asterisk). Deux silences de
    # suite ne valent fin d'annonce qu'apres avoir entendu quelque chose ; si rien ne vient
    # en VOIX_ATTENTE_DEBUT_S, on mesure quand meme.
    # LA SONDE PEUT ETRE AVEUGLE (run de 20:47, les deux ROM : « aucun son descendant en
    # 14s », puis 3749 de rms a 246 Hz dans la reference : la fin de l'annonce). Sans
    # --latency-msec le serveur de son livre l'enregistrement par gros blocs ; une sonde de
    # 2 s peut finir avant le premier et lire un fichier vide. Deux parades : les sondes et
    # les enregistrements demandent 50 ms, et l'attente sans rien entendre couvre l'annonce
    # entiere (22 s de demo-echotest + marge = 26 s par defaut) au lieu de 14 s.
    local w silence=0 rmsv entendu=0 debut="${VOIX_ATTENTE_DEBUT_S:-26}"
    for w in $(seq 1 "${VOIX_ATTENTE_ANNONCE_S:-30}"); do
        timeout --foreground 2 parecord --latency-msec=50 --volume=65536 --device="$HP.monitor" --rate=8000 --channels=1 --format=s16le --raw "$OUT/voix-sonde.raw" 2>/dev/null
        rmsv="$($py - "$OUT/voix-sonde.raw" <<'PY2'
import sys, numpy as np
x=np.fromfile(sys.argv[1],dtype='<i2').astype(float)
print(int(np.sqrt(np.mean(x*x))) if len(x) else 0)
PY2
)"
        if [ "${rmsv:-0}" -lt 150 ]; then
            silence=$((silence+1))
            [ "$silence" -ge 2 ] && { [ "$entendu" = 1 ] || [ "$((w*2))" -ge "$debut" ]; } && break
        else silence=0; entendu=1; fi
    done
    if [ "$entendu" = 1 ]; then say "annonce Asterisk terminee apres ~$((w*2))s (rms descendant ${rmsv:-?}) ; injection du ton"
    else say "aucun son descendant en $((w*2))s (pas d'annonce, ou descendant muet) ; injection du ton"; fi
    rm -f "$OUT/voix-sonde.raw"
    # [2026-09-30] 30 s et non 12 : en mode dsp le montant porte le ton ~10 s
    # apres son injection (trames de parole montantes manquantes, ~20 %, le
    # codeur consomme l'audio moins vite que le temps reel et le tampon de
    # capture grossit). L'analyse cherche le ton sur toute la duree et donne la
    # latence ; un retour a 10 s est un fait a noter, pas un echec du trajet.
    local REC_S="${VOIX_REC_S:-15}"   # l'echo revient 1-2 s apres le ton une fois l'annonce passee
    # [2026-10-16] le micro est enregistre EN MEME TEMPS que le retour : la latence est l'ecart entre
    # l'arrivee du ton dans les deux enregistrements (pas de 20 ms), plus « meilleure fenetre - 3 s »
    # qui ajoutait jusqu'a 2 s (6,0 s annoncees pour 4,5 s reelles, run 12:12).
    local mic="$OUT/voix-micro.raw"
    timeout --foreground "$REC_S" parecord --latency-msec=50 --volume=65536 --device="$HP.monitor" --rate=8000 --channels=1 --format=s16le --raw "$rec" &
    local prec=$!
    timeout --foreground "$REC_S" parecord --latency-msec=50 --volume=65536 --device="$MIC.monitor" --rate=8000 --channels=1 --format=s16le --raw "$mic" &
    local pmic=$!
    sleep 3                                   # 3 s de silence : la reference
    timeout --foreground 6 paplay --volume=65536 --device="$MIC" "$ton"  # 4 s de ton dans le micro
    wait $prec $pmic 2>/dev/null
    raccrocher >> "$OUT/voix-appel-vty.txt"; sleep 2   # VTY, ou touche rouge en Magnetite
    local res; res="$($py - "$rec" "$mic" <<'PY'
import sys, os, numpy as np
x=np.fromfile(sys.argv[1],dtype='<i2').astype(float)
sr=8000
def arrivee(v, seuil):
    # premier bloc de 20 ms ou l'amplitude de la composante 1 kHz depasse le seuil
    n=160; w=np.exp(-2j*np.pi*1000*np.arange(n)/sr)
    for k in range(len(v)//n):
        if abs((v[k*n:(k+1)*n]*w).sum())*2/n > seuil: return k*n/sr
    return None
m=np.fromfile(sys.argv[2],dtype='<i2').astype(float) if os.path.exists(sys.argv[2]) else np.zeros(0)
if len(x)<sr*6: print(f"ECHEC enregistrement trop court ({len(x)/sr:.1f}s)"); sys.exit()
sil=x[int(0.5*sr):int(2.5*sr)]
def rms(v): return float(np.sqrt(np.mean(v*v)))+1e-9
def raie(v):
    f=np.fft.rfftfreq(len(v),1/sr); s=np.abs(np.fft.rfft(v*np.hanning(len(v))))
    k=int(np.argmax(s[1:]))+1; tot=np.sum(s[1:]**2)+1e-9
    band=(f>=950)&(f<=1050); return float(f[k]), float(np.sum(s[band]**2)/tot)
# le ton est injecte a t=3 s ; on cherche la fenetre de 2 s, apres t=3 s, ou la raie 1 kHz porte le plus d'energie
best=None
for t0 in np.arange(3.0, len(x)/sr-2.0, 0.5):
    v=x[int(t0*sr):int((t0+2.0)*sr)]; f,p=raie(v)
    if best is None or p>best[2]: best=(t0,f,p,rms(v))
t_ton,f_ton,p_ton,r_ton=best
f_sil,p_sil=raie(sil); r_sil=rms(sil)
snr=20*np.log10(r_ton/r_sil)
ok = r_ton>200 and 950<=f_ton<=1050 and p_ton>0.5
t_ret=arrivee(x, max(300.0, 4*r_sil)); t_mic=arrivee(m, 1000.0) if len(m) else None
if t_ret is not None and t_mic is not None: lat=f"latence {t_ret-t_mic:.2f}s, micro t={t_mic:.2f}s -> retour t={t_ret:.2f}s"
elif t_ret is not None: lat=f"latence ~{t_ret-3.0:.2f}s (micro non enregistre)"
else: lat=f"latence ~{t_ton-3.0:.1f}s (fenetre)"
print(f"{'OK' if ok else 'ECHEC'} retour: ton retrouve a t={t_ton:.1f}s ({lat}), rms silence={r_sil:.0f} rms ton={r_ton:.0f} (+{snr:.1f} dB) ; raie dominante {f_ton:.0f} Hz, {p_ton*100:.0f}% de l'energie dans 950-1050 Hz ; silence: raie {f_sil:.0f} Hz")
PY
)"
    printf '%s\n' "$res" > "$ana"
    case "$res" in OK*) verdict voix OK "$chemin${res#OK }" ;; *) verdict voix ECHEC "$chemin${res#ECHEC }" ;; esac
}
