"""couche 1 dsp — c54x_exe (mask-ROM TI) : dsp.log de c54x_exe/run.sh, montant.c, pont_dsp.py.
Le B_BFI de la parole (juste depuis qosmo a19dde59, MVKD/MVDK sous RPT) et la marge temps reel
(4.6 ms pour 4.62 ms) passaient en xpassed : ce sont maintenant des tests ordinaires."""
import re

import pytest

import banc

pytestmark = [pytest.mark.banc_couche1, pytest.mark.dsp]


def test_process_couche1():
    assert banc.alive("c54x_exe[^ ]* --arm"), "c54x_exe --arm absent (ni variante C54X_BIN)"
    assert banc.alive("qemu-system-arm"), "qemu-system-arm absent"
    assert banc.alive("osmocon"), "osmocon absent"


def test_api_ram_partagee():
    banc.require_log("qemu")
    assert banc.count("qemu", r"pont DSP : API RAM partagee|DSP bridge: shared API RAM") >= 1, "QEMU n'a pas rejoint le DSP"


# [2026-12-29] « FB/SB task posted by the ARM », « [jalon] » and « SB PLAUSIBLE » are no longer
# logged by c54x_exe: the proof is its periodic line (d_fb_det raised, or a_sch written - no SB
# without an accepted FB), the same patterns as modules/99-couverture.sh since 2026-12-28.
A_SCH_ECRIT = r"a_sch=[0-9a-f ]*[1-9a-f][0-9a-f ]* sync="


def test_fb_detecte():
    banc.require_log("dsp")
    assert banc.count("dsp", r"\[jalon\] fn=\d+ d_fb_det=1|d_fb_det=[1-9]|" + A_SCH_ECRIT) >= 1, "la ROM n'a jamais leve d_fb_det ni ecrit a_sch"


def test_sb_decode():
    banc.require_log("dsp")
    assert banc.count("dsp", r"SB PLAUSIBLE|" + A_SCH_ECRIT) >= 1, "aucun SB (BSIC) decode par la ROM : a_sch jamais ecrit"
    assert banc.count("dsp", r"a_sch *: (jamais ecrit|never written)") == 0, "c54x_exe dit a_sch jamais ecrit"


def test_rach_publie():
    banc.require_log("dsp")
    assert banc.count("dsp", r"\[montant\] RACH ra=") >= 1, "aucun RACH lu dans d_rach"


def test_canal_dedie_suivi():
    banc.require_log("dsp")
    assert banc.count("dsp", r"\[montant\] (canal dedie|dedicated channel) .*SDCCH") >= 1, "le BSP n'a jamais suivi un canal dedie SDCCH"
    assert banc.count("dsp", r"\[montant\] SDCCH UL") >= 1, "aucun bloc SDCCH montant"


def test_chiffrement_a5_dans_le_dsp():
    banc.require_log("dsp")
    assert banc.count("dsp", r"\[a5-arm\]") >= 1, "l'ARM n'a jamais ecrit a_kc / d_a5mode"
    assert banc.count("dsp", r"\[montant\] (chiffrement A5/|ciphering A5/)") >= 1, "Kc jamais publie par montant.c"


def test_bascule_tch_suit_le_firmware():
    banc.require_log("dsp")
    if banc.count("pont", r"ASSIGNMENT COMMAND : TCH") == 0:
        pytest.skip("aucun appel dans ce run : pas de bascule TCH a verifier")
    assert banc.count("dsp", r"\[montant\] TCH ?: (le firmware poste la tache|the firmware posts task)") >= 1, "le BSP n'a pas bascule sur le TCH"


def test_parole_descendante_pas_toute_bfi():
    banc.require_log("dsp")
    ln = banc.last("dsp", r"\[a_dd\]")
    if not ln:
        pytest.skip("pas de sonde [a_dd] : aucun TCH dans ce run")
    m = re.search(r"(?:vues|seen)=(\d+) ko=(\d+) bfi=(\d+)", ln)
    assert m, ln
    vues, ko, bfi = map(int, m.groups())
    assert bfi < vues, f"toutes les trames TCH/F marquees BFI ({bfi}/{vues})"


def test_marge_temps_reel():
    banc.require_log("dsp")
    ln = banc.last("dsp", r"\[chrono\]")
    if not ln:
        pytest.skip("pas de [chrono]")
    vals = [float(x) for x in re.findall(r"(?:A|go|B|apres DONE|after DONE) ([0-9.]+)", ln)]
    assert vals and sum(vals) < 4.62, f"budget DSP depasse : {sum(vals):.2f} ms >= 4.62 ms ({ln.strip()})"


def test_garde_mvkd_muette():
    banc.require_log("qemu")
    assert banc.count("qemu", r"\[garde-3d89\]") == 0, "la garde MVKD/MVDK a joue (README : SACCH en TCH, point ouvert n°2)"


def test_pas_de_los_en_dedie():
    banc.require_log("mobile")
    assert banc.count("mobile", r"LOS during dedicated|Radio link lost signal") == 0, "perte radio en mode dedie (SACCH/TF)"
