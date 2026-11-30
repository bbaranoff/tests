#!/bin/bash
# pytest : nouveaux tests qui ne sont pas classés dans une famille.
MOD_CHAINE=0; MOD_OPTIONNEL=1
mod_titre() { echo "pytest — tests sans famille (mode $MODE)"; }
mod_run() { pytest_famille autres 'not (banc_infra or banc_couche1 or banc_mobile or banc_reseau)'; }
