#!/bin/bash
# _campagne.sh — plusieurs modes a la suite, jusqu'a l'appel, et un rapport
# qui les met cote a cote. Charge par banc-max.sh --campagne, --full, --all, --2g.
# [2026-10-26] N modes : la liste est MODES_CAMPAGNE (banc-max.sh : « grgsm dsp »
# par defaut, les cinq couches 1 avec --all). Les liens <mode>/ du dossier de
# campagne pointent vers les runs ; rapport.py les lit tous.
campagne_run() {
    local OUT STAMP MODE=campagne RAPPORT_DEBUT="" RAPPORT_ACTIF=""
    local -a NOMS=()
    local -A VERD=() DET=() RAPPORT_TITRES=()
    lib_dossier_run banc-max-campagne || { say "impossible de créer le dossier de campagne"; return 1; }
    local dir="$OUT" stamp="$STAMP"
    local extra=() a mode rc margs
    local modes="${MODES_CAMPAGNE:-grgsm dsp}"
    # --full, --all et les noms de modes sont « deplies » par la campagne elle-meme :
    # on les retire des extras pour ne pas les repasser a chaque mode (sinon le fils
    # re-declencherait la campagne -> recursion infinie, ou verrait deux modes).
    # --4g, --multi, --ms2, --data, --legacy, --stop-after... restent et sont joues dans chaque mode.
    for a in "${ARGS[@]}"; do
        case "$a" in
            --campagne|--full|--all|--2g|--deux-fois|--2x|--grgsm|--dsp|--bts|--bts-classique|--bts-classic|--ms-magnetite|--restart|--continue) ;;
            # [2026-12-28] avec dsp-rom-ti / dsp-rom-free dans les modes, la ROM est fixee mode
            # par mode : une --rom-* de la ligne de commande la contredirait.
            --rom-ti|--rom-free|--rom-libre) case " $modes " in *" dsp-rom-"*) ;; *) extra+=("$a") ;; esac ;;
            *) extra+=("$a") ;;
        esac
    done
    head_ "CAMPAGNE $stamp : $(echo $modes | sed 's/ /, puis /g'), jusqu'a l'appel"
    for mode in $modes; do
        NOMS+=("$mode"); VERD[$mode]=NON-TESTE; DET[$mode]=""
    done
    rapport_init
    # [2026-12-28] LA COULEUR TRAVERSE LA CAMPAGNE. Chaque mode est lu par « tee » : sa sortie
    # n'est plus un terminal et il s'affichait sans couleur. Quand la campagne, elle, ecrit
    # sur un terminal en couleur (G non vide), le fils est force (BANC_COULEUR, BANC_LARGEUR)
    # et les codes sont retires du journal une fois le mode fini : <mode>.log reste lisible.
    local coul=0; [ -n "$G" ] && coul=1
    for mode in $modes; do
        say "${B}── mode $mode ──${Z}"
        RAPPORT_ACTIF="$mode"
        rapport_live running
        # [2026-12-28] dsp-rom-ti / dsp-rom-free : le mode dsp, une fois par ROM. Le nom de
        # campagne (BANC_CAMPAGNE_NOM) garde les deux runs distincts : lien, journal, colonne.
        # [2026-12-28] <mode>-bis (--deux-fois) : le meme mode, rejoue a l'identique.
        case "${mode%-bis}" in
            dsp-rom-ti)   margs=(--dsp --rom-ti) ;;
            dsp-rom-free) margs=(--dsp --rom-free) ;;
            *)            margs=("--${mode%-bis}") ;;
        esac
        BANC_VERROU_PID=$$ QMD_WORKER=0 BANC_CAMPAGNE_DIR="$dir" BANC_CAMPAGNE_NOM="$mode" BANC_COULEUR="$coul" BANC_LARGEUR="$LARGEUR" bash "$TESTS/banc-max.sh" "${margs[@]}" --restart --continue "${extra[@]}" 2>&1 200>&- | tee "$dir/$mode.log"
        rc=${PIPESTATUS[0]}
        [ "$coul" = 1 ] && sed -i 's/\x1b\[[0-9;]*m//g' "$dir/$mode.log"
        [ "$rc" = 130 ] && { say "campagne interrompue pendant le mode $mode"; rapport_finaliser interrupted; return 130; }
        echo "$rc" > "$dir/$mode.rc"
        VERD[$mode]=OK; [ "$rc" = 0 ] || VERD[$mode]=ECHEC
        DET[$mode]="Code de sortie : $rc"
        RAPPORT_ACTIF=""
        rapport_live running
    done
    rapport_live collecting
    # Le rapport : les echelles en colonnes (une par mode), puis les couvertures.
    {
        echo "=== CAMPAGNE $stamp — echelle des elements : $modes ==="
        echo
        printf '  %s%-16s' "$B" barreau; for mode in $modes; do printf ' %-14s' "$mode"; done; echo "$Z"
        # Jointure par NOM de barreau : les runs peuvent ne pas avoir la meme liste
        # (un module ajoute entre deux), le rang ne suffit pas.
        local nom v c fichiers=()
        for mode in $modes; do fichiers+=("$dir/$mode/verdict.txt"); done
        for nom in $(sed -n 's/^ *[0-9]* \([a-z0-9-]*\) .*/\1/p' "${fichiers[@]}" 2>/dev/null | awk '!seen[$0]++'); do
            printf '  %-16s' "$nom"
            for mode in $modes; do
                v="$(sed -n "s/^ *[0-9]* $nom *\([A-Z-]*\).*/\1/p" "$dir/$mode/verdict.txt" 2>/dev/null | head -1)"
                c="$D"; [ "$v" = OK ] && c="$G"; [ "$v" = ECHEC ] && c="$R"
                printf ' %s%-14s%s' "$c" "${v:--}" "$Z"
            done
            echo
        done
        echo
        for mode in $modes; do
            printf '  %-14s %s\n' "$mode" "$(grep -h "ELEMENT MAX" "$dir/$mode/verdict.txt" 2>/dev/null | sed 's/^ *//')"
        done
        echo
        for mode in $modes; do
            echo "=== couverture couche 1 — $mode ==="
            cat "$dir/$mode/couverture.txt" 2>/dev/null || echo "  (pas de rapport de couverture)"
            echo
        done
        echo "journaux : $dir/{$(echo $modes | tr ' ' ',')}/ (liens vers les runs)"
    } > "$dir/.rapport-ecran.txt"
    # l'ecran garde la couleur des verdicts, rapport.txt reste en texte nu (rapport.py le relit)
    cat "$dir/.rapport-ecran.txt"
    sed 's/\x1b\[[0-9;]*m//g' "$dir/.rapport-ecran.txt" > "$dir/rapport.txt"; rm -f "$dir/.rapport-ecran.txt"
    say "rapport : $dir/rapport.txt"
    # Le PDF : meme contenu, mis en page, plus les extraits de preuve.
    # [2026-12-28] rapport.py commence par #!/root/.env/bin/python3 : sans ce venv (banc
    # installe par paquets) il ne se lancait meme pas (« PDF non produit », campagne de
    # 20:47). On le donne au premier python qui a reportlab ; sans aucun, on dit quoi installer.
    local pypdf="" cpy
    for cpy in "${CALYPSO_PY:-}" /root/.env/bin/python3 /usr/bin/python3 python3; do
        [ -n "$cpy" ] && command -v "$cpy" >/dev/null 2>&1 && "$cpy" -c 'import reportlab' 2>/dev/null && { pypdf="$cpy"; break; }
    done
    if [ -z "$pypdf" ]; then say "PDF non produit : aucun python avec reportlab (apt install python3-reportlab)"
    elif "$pypdf" "$TESTS/rapport.py" "$dir" > "$dir/rapport-pdf.log" 2>&1; then say "PDF     : $dir/rapport.pdf"
    else say "PDF non produit (voir $dir/rapport-pdf.log)"; fi
    # [2026-12-28] --deux-fois : le diff de chaque mode avec son double. Deux runs du banc ne
    # sont pas identiques a l'octet (horodatages, trames, ARM a la vitesse de l'hote) : ce
    # sont les verdicts de l'echelle et de la couverture qui doivent se repeter (comparer.sh).
    local diff_ko=0 rcd
    for mode in $modes; do
        case "$mode" in *-bis) ;; *) continue ;; esac
        if [ -s "$dir/${mode%-bis}/verdict.txt" ] && [ -s "$dir/$mode/verdict.txt" ]; then
            bash "$TESTS/comparer.sh" "$dir/${mode%-bis}" "$dir/$mode" "${mode%-bis}" "$mode" > "$dir/comparaison-${mode%-bis}.txt" 2>&1; rcd=$?
        else
            echo "comparaison impossible : un des deux runs (${mode%-bis}, $mode) n'a pas de verdict.txt" > "$dir/comparaison-${mode%-bis}.txt"; rcd=2
        fi
        echo; cat "$dir/comparaison-${mode%-bis}.txt"
        { echo; cat "$dir/comparaison-${mode%-bis}.txt"; } >> "$dir/rapport.txt"
        if [ "$rcd" = 0 ]; then say "${G}${mode%-bis} : deux runs, memes verdicts${Z} ($dir/comparaison-${mode%-bis}.txt)"
        else diff_ko=1; say "${R}${mode%-bis} : les deux runs ne rendent pas les memes verdicts${Z} ($dir/comparaison-${mode%-bis}.txt)"; fi
    done
    rapport_finaliser finished
    RAPPORT_DEBUT=""
    # Le dossier en ligne : la campagne et ses runs (liens resolus, os.walk ne les
    # suit pas), rien des bancs precedents.
    local runs=("$dir"); for mode in $modes; do [ -L "$dir/$mode" ] && runs+=("$(readlink -f "$dir/$mode")"); done
    qmd_worker_maj "${runs[@]}"
    # [2026-12-29] full_<date>.zip : la campagne et ses runs (liens <mode>/ suivis) en un fichier.
    lib_zip_full "$dir" "$stamp"
    # Code de retour : 0 seulement si CHAQUE mode a rendu 0.
    local ok=0
    for mode in $modes; do [ "$(cat "$dir/$mode.rc" 2>/dev/null)" = 0 ] || ok=1; done
    [ "$diff_ko" = 1 ] && ok=1      # --deux-fois : des verdicts qui ne se repetent pas font echouer la campagne
    return $ok
}
